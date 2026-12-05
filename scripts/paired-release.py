#!/usr/bin/env python3
"""Verify, assemble, or publish a paired macOS and Windows release."""

import argparse
import base64
import binascii
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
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
VERSION = r"[0-9]+\.[0-9]+\.[0-9]+"
UPSTREAM = "VictorKildahl/cra"
WINDOWS_PUBLIC_KEY = "CRA_WINDOWS_RELEASE_PUBLIC_KEY"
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


def check_app_info(contents, asset, version, commit, feed_url, sparkle_key):
    info = plistlib.loads(contents)
    require(isinstance(info, dict), f"{asset.name} does not contain a macOS bundle Info.plist")
    require(info.get("CFBundleShortVersionString") == version,
            f"{asset.name} contains a different macOS version")
    require(info.get("CraReleaseSourceCommit") == commit,
            f"{asset.name} contains a macOS app from another checkout or without paired provenance")

    require(info.get("SUFeedURL") == feed_url, f"{asset.name} uses another Sparkle feed URL")
    require(info.get("SUPublicEDKey") == sparkle_key, f"{asset.name} uses another Sparkle signing key")
    build = info.get("CFBundleVersion")
    require(isinstance(build, str) and build.isdecimal(), f"{asset.name} has an invalid macOS build number")
    return build


def check_zip(path, version, commit, feed_url, sparkle_key):
    with zipfile.ZipFile(path) as archive:
        entries = [entry for entry in archive.infolist() if entry.filename == BUNDLE_INFO]
        require(len(entries) == 1 and 0 < entries[0].file_size <= INFO_LIMIT,
                f"{path.name} must contain one macOS bundle Info.plist")
        return check_app_info(archive.read(entries[0]), path, version, commit, feed_url, sparkle_key)


def check_image(path, version, commit, feed_url, sparkle_key):
    with tempfile.TemporaryDirectory(prefix="cra-paired-image-") as directory:
        mount = Path(directory) / "image"
        mount.mkdir()
        subprocess.run(["hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", str(mount), str(path)],
                       check=True, stdout=subprocess.DEVNULL)
        try:
            plist = regular_asset(mount / BUNDLE_INFO)
            require(not (mount / "Cra.app").is_symlink() and plist.stat().st_size <= INFO_LIMIT,
                    f"{path.name} must contain a regular macOS bundle Info.plist")
            return check_app_info(plist.read_bytes(), path, version, commit, feed_url, sparkle_key)
        finally:
            subprocess.run(["hdiutil", "detach", str(mount)], check=True, stdout=subprocess.DEVNULL)


def release_root(repository):
    require(re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+", repository)
            and repository.split("/")[1] not in {".", ".."}, "Expected a GitHub owner/repository")
    return f"https://github.com/{repository}/releases"


def check_appcast(path, archive, version, build, root, *, stable_only):
    items = ElementTree.parse(path).findall("./channel/item")
    require(len(items) == 1 or (len(items) == 2 and not stable_only), f"Invalid items in {path.name}")
    updates = {}
    for item in items:
        item_version = item.findtext(SPARKLE + "shortVersionString", "")
        enclosure = item.find("enclosure")
        require(re.fullmatch(VERSION, item_version) and item_version not in updates
                and enclosure is not None, f"Invalid update item in {path.name}")
        expected = f"{root}/download/v{item_version}/{archive.name}"
        require(enclosure.get("url") == expected, f"{path.name} offers a download from another release")
        signature = enclosure.get(SPARKLE + "edSignature", "")
        length = enclosure.get("length", "")
        require(len(base64.b64decode(signature, validate=True)) == 64 and length.isdecimal(),
                f"Missing Sparkle signature or length in {path.name}")
        updates[item_version] = (signature, length, item.findtext(SPARKLE + "version"))
    if not stable_only or version in updates:
        require(version in updates and updates[version][1:] == (str(archive.stat().st_size), build),
                f"{path.name} does not offer the staged {archive.name} for {version}")
    return updates


def verify_macos(directory, checkout, version, commit, repository, root):
    sparkle_key = os.environ.get("CRA_SPARKLE_PUBLIC_KEY")
    if not sparkle_key and repository == UPSTREAM:
        with (checkout / "resources/Info.plist").open("rb") as stream:
            sparkle_key = plistlib.load(stream)["SUPublicEDKey"]
    require(sparkle_key and len(base64.b64decode(sparkle_key, validate=True)) == 32,
            "Set CRA_SPARKLE_PUBLIC_KEY to the repository's Sparkle public key")
    mac_names = set(MAC_ARCHIVES + MAC_IMAGES + MAC_FEEDS)
    mac_names.update(name for name in MAC_EVIDENCE if (directory / name).exists())
    for name in mac_names:
        regular_asset(directory / name)
    for archive, image, current, stable in zip(MAC_ARCHIVES, MAC_IMAGES, MAC_FEEDS[:2], MAC_FEEDS[2:]):
        path = directory / archive
        feed_url = f"{root}/latest/download/{current}"
        build = check_zip(path, version, commit, feed_url, sparkle_key)
        require(check_image(directory / image, version, commit, feed_url, sparkle_key) == build,
                f"{image} and {archive} contain different macOS builds")
        current_updates = check_appcast(directory / current, path, version, build, root, stable_only=False)
        stable_updates = check_appcast(directory / stable, path, version, build, root, stable_only=True)
        require(all(current_updates.get(key) == value for key, value in stable_updates.items())
                and current_updates.keys() == stable_updates.keys() | {version},
                f"{current} and {stable} disagree about the Stable release")
        result = subprocess.run(["swift", str(checkout / "scripts/verify-sparkle-signature.swift"),
                                 sparkle_key, current_updates[version][0], str(path)], check=False)
        require(result.returncode == 0, f"Sparkle signature verification failed for {archive}")
    return mac_names


def verify_windows(directory, checkout, version, commit, package_id, root, *, exact):
    verify = runpy.run_path(str(checkout / "windows/verify-release-assets.py"))["verify"]
    return verify(directory, version, commit, package_id, "win-x64", os.environ[WINDOWS_PUBLIC_KEY],
                  root + "/latest/download/", exact=exact)


def sha256(path):
    with regular_asset(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def mac_checksums(directory):
    return "".join(f"{sha256(directory / name)}  {name}\n" for name in sorted(MAC_ARCHIVES) + sorted(MAC_IMAGES))


def assemble(args, commit, checkout, root):
    require(not args.output.exists() and not args.output.is_symlink(), "Choose a new paired output directory")
    mac = args.macos.resolve(strict=True)
    windows = args.windows.resolve(strict=True)
    names = MAC_ARCHIVES + MAC_IMAGES + MAC_FEEDS
    names += tuple(name for name in MAC_EVIDENCE if (mac / name).exists())
    assets = args.output.resolve()
    assets.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".cra-paired-", dir=assets.parent) as directory:
        stage = Path(directory) / "dist"
        stage.mkdir()
        for name in names:
            shutil.copy2(regular_asset(mac / name), stage / name)
        verify_macos(stage, checkout, args.version, commit, args.repository, root)

        windows_files = list(windows.iterdir())
        require(len(windows_files) == 4, "Expected a complete four-file Windows release handoff")
        staged_windows = Path(directory) / "windows"
        staged_windows.mkdir()
        for path in windows_files:
            shutil.copy2(regular_asset(path), staged_windows / path.name)
        verify_windows(staged_windows, checkout, args.version, commit, args.package_id, root, exact=True)
        for path in staged_windows.iterdir():
            path.rename(stage / path.name)

        (stage / "SHA256SUMS.txt").write_text(mac_checksums(stage), encoding="ascii")
        require(release_source(checkout) == commit, "The checkout changed during release verification")
        require(not assets.exists() and not assets.is_symlink(), "Paired output appeared during verification")
        stage.rename(assets)
    print(f"Verified paired release {args.version} from {commit} in {assets}")


def verify_remote_tag(checkout, repository, tag, commit):
    reference = f"refs/tags/{tag}"
    response = git(checkout, "ls-remote", "--tags", f"https://github.com/{repository}.git",
                   reference, reference + "^{}")
    references = dict(reversed(line.split()) for line in response.decode("ascii").splitlines())
    require(references.get(reference + "^{}", references.get(reference)) == commit,
            f"{repository}'s {tag} does not identify {commit}")


def github_release(repository, endpoint, *arguments):
    return json.loads(subprocess.check_output(
        ["gh", "api", "--hostname", "github.com", f"repos/{repository}/releases{endpoint}", *arguments]
    ))


def matching_releases(repository, tag):
    pages = github_release(repository, "?per_page=100", "--paginate", "--slurp")
    return [release for page in pages for release in page if release.get("tag_name") == tag]


def verify_uploaded(release, tag, expected, *, draft):
    require(release.get("tag_name") == tag and release.get("draft") is draft
            and release.get("prerelease") is False, f"Unexpected GitHub release state for {tag}")
    assets = release["assets"]
    require(len(assets) == len(expected) and {asset["name"] for asset in assets} == expected.keys(),
            f"Unexpected uploaded asset names for {tag}")
    for asset in assets:
        size, digest = expected[asset["name"]]
        require(asset["state"] == "uploaded" and asset["size"] == size and asset.get("digest") == f"sha256:{digest}",
                f"GitHub release asset failed verification: {asset['name']}")


def publish(args, commit, checkout, root):
    assets = args.artifacts.resolve(strict=True)
    names = verify_macos(assets, checkout, args.version, commit, args.repository, root)
    names |= verify_windows(assets, checkout, args.version, commit, args.package_id, root, exact=False)
    names.add("SHA256SUMS.txt")
    require({path.name for path in assets.iterdir()} == names, "Unexpected files in the paired release directory")
    checksums = regular_asset(assets / "SHA256SUMS.txt")
    require(checksums.stat().st_size <= 4096 and checksums.read_text(encoding="ascii") == mac_checksums(assets),
            "macOS release checksums do not match the archived files")
    notes = regular_asset(args.notes.resolve(strict=True))
    expected = {name: ((assets / name).stat().st_size, sha256(assets / name)) for name in sorted(names)}
    require(release_source(checkout) == commit, "The checkout changed during release verification")
    tag = f"v{args.version}"
    if not args.publish:
        print(f"Verified local release {args.repository} {tag} from {commit}.")
        print(f"Would publish {len(expected)} verified assets as the latest regular release.")
        return

    # GitHub assembles the draft first. No stable updater URL changes until the
    # tag and every uploaded digest are checked against the local pair.
    verify_remote_tag(checkout, args.repository, tag, commit)
    require(not matching_releases(args.repository, tag), f"{args.repository} already has a release for {tag}")
    repo_flag = ["--repo", f"github.com/{args.repository}"]
    subprocess.run(["gh", "release", "create", tag, *(str(assets / name) for name in expected),
                    *repo_flag, "--verify-tag", "--draft", "--title", f"Cra {args.version}",
                    "--notes-file", str(notes)], check=True)
    matches = matching_releases(args.repository, tag)
    require(len(matches) == 1, f"Expected one GitHub release draft for {tag}")
    draft = matches[0]
    verify_uploaded(draft, tag, expected, draft=True)
    release_id = draft["id"]
    require(type(release_id) is int and release_id > 0, "GitHub did not return a valid draft ID")
    verify_remote_tag(checkout, args.repository, tag, commit)
    github_release(args.repository, f"/{release_id}", "--method", "PATCH",
                   "-F", "draft=false", "-f", "make_latest=true", "-f", f"tag_name={tag}")
    verify_uploaded(github_release(args.repository, "/latest"), tag, expected, draft=False)
    print(f"Published the verified paired release {args.repository} {tag} from {commit}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="operation", required=True)
    source = modes.add_parser("source", help="verify and print the clean paired checkout's commit")
    source.add_argument("--checkout", type=Path, default=Path.cwd())
    pair = modes.add_parser("assemble", help="verify both platform outputs and assemble local release assets")
    pair.add_argument("--macos", type=Path, required=True)
    pair.add_argument("--windows", type=Path, required=True)
    pair.add_argument("--output", type=Path, required=True)
    publication = modes.add_parser("publish", help="verify assembled assets and plan or publish their GitHub release")
    publication.add_argument("--artifacts", type=Path, required=True)
    publication.add_argument("--notes", type=Path, required=True)
    publication.add_argument("--publish", action="store_true", help="create and publish a GitHub release")
    for mode in (pair, publication):
        mode.add_argument("--checkout", type=Path, default=Path.cwd())
        mode.add_argument("--repository", required=True, help="GitHub owner/repository used by both updaters")
        mode.add_argument("--version", required=True)
        mode.add_argument("--package-id", required=True)
        mode.add_argument("--commit", required=True, help="full commit SHA resolved from the intended tag")
    args = parser.parse_args()
    try:
        checkout = args.checkout.resolve(strict=True)
        commit = release_source(checkout)
        if args.operation == "source":
            print(commit)
            return
        require(re.fullmatch(VERSION, args.version), "Expected a numeric release version")
        require(commit == args.commit, "The selected checkout does not match the intended release commit")
        root = release_root(args.repository)
        operation = assemble if args.operation == "assemble" else publish
        operation(args, commit, checkout, root)
    except (ValueError, TypeError, AttributeError, KeyError, OSError, binascii.Error, plistlib.InvalidFileException,
            ElementTree.ParseError, subprocess.CalledProcessError, zipfile.BadZipFile) as error:
        parser.exit(1, f"Invalid paired release: {error}\n")



if __name__ == "__main__":
    main()
