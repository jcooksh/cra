#!/usr/bin/env python3
"""Assemble and verify a local macOS and Windows release."""

import argparse
import hashlib
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit
from xml.etree import ElementTree
import zipfile

MAC_ARCHIVES = ("Cra.zip", "Cra-Intel.zip")
MAC_IMAGES = ("Cra.dmg", "Cra-Intel.dmg")
MAC_FEEDS = ("appcast.xml", "appcast-intel.xml", "appcast-stable.xml", "appcast-stable-intel.xml")
MAC_EVIDENCE = ("web-features-arm64.txt", "web-features-x86_64.txt", "snapshots-arm64.txt", "snapshots-x86_64.txt")
SWIFT_ROOTS = ("Sources", "Packages/CraCore/Sources", "windows/Frameworks", "windows/Launcher",
               "windows/CryptoCompatibility/Sources", "windows/Translator")
BUNDLE_INFO = "Cra.app/Contents/Info.plist"
INFO_LIMIT = 1024 * 1024
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def git(checkout, *arguments):
    return subprocess.check_output(["git", "-C", str(checkout), *arguments])


def source_commit(checkout):
    return git(checkout, "rev-parse", "--verify", "HEAD^{commit}").decode("ascii").strip()


def release_source(checkout):
    require(not git(checkout, "status", "--porcelain", "-z", "--untracked-files=normal"),
            "A paired release requires an unmodified checkout with no untracked files")
    # Git's ordinary status also omits files hidden by an ignore or global exclude.
    # First-party Swift compilation discovers files recursively in these roots.
    ignored_inputs = git(checkout, "ls-files", "--others", "-z", "--", *SWIFT_ROOTS).split(b"\0")
    require(not any(path.lower().endswith(b".swift") for path in ignored_inputs),
            "A paired release cannot include ignored, untracked Swift sources")
    return source_commit(checkout)


def regular_asset(path):
    require(path.is_file() and not path.is_symlink() and path.stat().st_size > 0,
            f"Missing regular release asset {path.name}")
    return path


def check_app_info(contents, asset, version, commit):
    info = plistlib.loads(contents)
    require(isinstance(info, dict), f"{asset.name} does not contain a macOS bundle Info.plist")
    require(info.get("CFBundleShortVersionString") == version,
            f"{asset.name} contains a different macOS version")
    require(info.get("CraReleaseSourceCommit") == commit,
            f"{asset.name} contains a macOS app from another checkout or without paired provenance")


def check_zip(path, version, commit):
    with zipfile.ZipFile(path) as archive:
        entries = [entry for entry in archive.infolist() if entry.filename == BUNDLE_INFO]
        require(len(entries) == 1 and 0 < entries[0].file_size <= INFO_LIMIT,
                f"{path.name} must contain one macOS bundle Info.plist")
        check_app_info(archive.read(entries[0]), path, version, commit)


def check_image(path, version, commit):
    with tempfile.TemporaryDirectory(prefix="cra-paired-image-") as directory:
        mount = Path(directory) / "image"
        mount.mkdir()
        subprocess.run(["hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", str(mount), str(path)],
                       check=True, stdout=subprocess.DEVNULL)
        try:
            plist = regular_asset(mount / BUNDLE_INFO)
            require(not (mount / "Cra.app").is_symlink() and plist.stat().st_size <= INFO_LIMIT,
                    f"{path.name} must contain a regular macOS bundle Info.plist")
            check_app_info(plist.read_bytes(), path, version, commit)
        finally:
            subprocess.run(["hdiutil", "detach", str(mount)], check=True, stdout=subprocess.DEVNULL)


def check_appcast(path, archive, version):
    feed = ElementTree.parse(path)
    for item in feed.findall("./channel/item"):
        enclosure = item.find("enclosure")
        if item.findtext(SPARKLE + "shortVersionString") != version or enclosure is None:
            continue
        url = urlsplit(enclosure.get("url", ""))
        if url.path.rsplit("/", 1)[-1] == archive.name and enclosure.get("length") == str(archive.stat().st_size):
            return
    raise ValueError(f"{path.name} does not offer the staged {archive.name} for {version}")


def assemble(args):
    require(re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", args.version), "Expected a numeric release version")
    commit = release_source(args.checkout)
    if args.commit is not None:
        require(commit == args.commit, "The selected checkout does not match the intended release commit")
    require(not args.output.exists() and not args.output.is_symlink(), "Choose a new paired output directory")
    mac = args.macos.resolve(strict=True)
    windows = args.windows.resolve(strict=True)
    app_assets = MAC_ARCHIVES + MAC_IMAGES + MAC_FEEDS
    expected_mac = [regular_asset(mac / name) for name in app_assets]
    expected_mac += [regular_asset(mac / name) for name in MAC_EVIDENCE if (mac / name).exists()]
    assets = args.output.resolve()
    assets.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".cra-paired-", dir=assets.parent) as directory:
        stage = Path(directory) / "dist"
        stage.mkdir()
        for path in expected_mac:
            shutil.copy2(path, stage / path.name)
        for name in MAC_ARCHIVES:
            check_zip(stage / name, args.version, commit)
        for name in MAC_IMAGES:
            check_image(stage / name, args.version, commit)
        for name, feed in zip(MAC_ARCHIVES, MAC_FEEDS[:2]):
            check_appcast(stage / feed, stage / name, args.version)

        # Apply the same Windows signature and checksum verifier as the workflow
        # to the staged bytes that will be distributed.
        staged_windows = Path(directory) / "windows"
        staged_windows.mkdir()
        windows_files = list(windows.iterdir())
        require(len(windows_files) == 4, "Expected a complete four-file Windows release handoff")
        for path in windows_files:
            shutil.copy2(regular_asset(path), staged_windows / path.name)
        subprocess.run([sys.executable, str(args.checkout.resolve() / "windows/verify-release-assets.py"),
                        str(staged_windows), "--version", args.version, "--commit", commit,
                        "--package-id", args.package_id], check=True)
        for path in staged_windows.iterdir():
            path.rename(stage / path.name)

        checksums = []
        for name in sorted(MAC_ARCHIVES) + sorted(MAC_IMAGES):
            with (stage / name).open("rb") as stream:
                checksums.append(f"{hashlib.file_digest(stream, 'sha256').hexdigest()}  {name}\n")
        (stage / "SHA256SUMS.txt").write_text("".join(checksums), encoding="ascii")
        require(source_commit(args.checkout) == commit, "The checkout changed during release verification")
        require(not assets.exists() and not assets.is_symlink(), "Paired output appeared during verification")
        stage.rename(assets)
    print(f"Verified paired release {args.version} from {commit} in {assets}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="operation", required=True)
    source = modes.add_parser("source", help="verify and print the clean paired checkout's commit")
    source.add_argument("--checkout", type=Path, default=Path.cwd())
    pair = modes.add_parser("assemble", help="verify both platform outputs and assemble local release assets")
    pair.add_argument("--checkout", type=Path, default=Path.cwd())
    pair.add_argument("--macos", type=Path, required=True)
    pair.add_argument("--windows", type=Path, required=True)
    pair.add_argument("--output", type=Path, required=True)
    pair.add_argument("--version", required=True)
    pair.add_argument("--package-id", required=True)
    pair.add_argument("--commit", help="expected full SHA, such as the commit resolved from the intended tag")
    args = parser.parse_args()
    try:
        if args.operation == "source":
            print(release_source(args.checkout))
        else:
            assemble(args)
    except (ValueError, KeyError, OSError, plistlib.InvalidFileException, ElementTree.ParseError,
            subprocess.CalledProcessError, zipfile.BadZipFile) as error:
        parser.exit(1, f"Invalid paired release: {error}\n")


if __name__ == "__main__":
    main()
