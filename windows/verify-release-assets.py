#!/usr/bin/env python3
"""Verify the paired Windows handoff before publishing the GitHub release."""

import argparse
import base64
import binascii
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

INSTALLER = "Cra-Windows-x64-Setup.exe"
CHECKSUMS = "SHA256SUMS-Windows.txt"
FEED_LIMIT = 1024 * 1024


def require(condition, message):
    if not condition:
        raise ValueError(message)


def object_from_json(data):
    def unique_keys(pairs):
        result = dict(pairs)
        require(len(result) == len(pairs), "Duplicate JSON field in the Windows release feed")
        return result

    result = json.loads(data, object_pairs_hook=unique_keys)
    require(isinstance(result, dict), "Expected a Windows release JSON object")
    return result


def digest(path, size=None):
    require(path.is_file() and not path.is_symlink(), f"Missing regular release asset {path.name}")
    bytes_on_disk = path.stat().st_size
    require(bytes_on_disk > 0 and (size is None or bytes_on_disk == size), f"Unexpected size for {path.name}")
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def verify_file(path, size, sha256):
    require(type(size) is int and size > 0, f"Missing signed size for {path.name}")
    require(isinstance(sha256, str) and re.fullmatch(r"[0-9a-fA-F]{64}", sha256), f"Missing signed hash for {path.name}")
    actual = digest(path, size)
    require(actual == sha256.lower(), f"Signed SHA-256 does not match {path.name}")
    return actual


def signed_payload(feed, public_key):
    require(feed.is_file() and not feed.is_symlink(), "Missing regular Windows release feed")
    require(0 < feed.stat().st_size <= FEED_LIMIT, "Invalid Windows release feed size")
    envelope = object_from_json(feed.read_bytes())
    payload = base64.b64decode(envelope["payload"], validate=True)
    signature = base64.b64decode(envelope["signature"], validate=True)
    key = base64.b64decode(public_key, validate=True)
    with tempfile.TemporaryDirectory(prefix="cra-release-signature-") as directory:
        files = Path(directory)
        (files / "key.der").write_bytes(key)
        (files / "signature.der").write_bytes(signature)
        (files / "payload.json").write_bytes(payload)
        result = subprocess.run(
            ["openssl", "dgst", "-sha256", "-keyform", "DER", "-verify", "key.der",
             "-signature", "signature.der", "payload.json"],
            cwd=files, capture_output=True, check=False,
        )
    require(result.returncode == 0, "Windows release feed signature verification failed")
    return object_from_json(payload)


def verify(directory, version, commit, package_id, channel, public_key, update_base_url=None, *, exact=True):
    require(re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version), "Expected a numeric release version")
    require(re.fullmatch(r"[0-9a-f]{40}", commit), "Expected the full checked-out commit SHA")
    require(re.fullmatch(r"[A-Za-z0-9.]+", package_id), "Expected the configured Windows package ID")
    require(re.fullmatch(r"[A-Za-z0-9._-]+", channel), "Expected the configured Windows release channel")

    feed = directory / f"Cra-updates-{channel}.json"
    payload = signed_payload(feed, public_key)
    require(payload["channel"] == channel, "Windows release feed is for another channel")
    release = payload["release"]
    require(release["commit"] == commit and release["version"] == version,
            "Windows release was built from another checkout or version")
    if update_base_url is not None:
        require(release.get("updateBaseURL") == update_base_url,
                "Windows release was built with another update base URL")
    installer = release["installer"]
    require(installer["name"] == INSTALLER, "Missing the signed stable installer entry")

    assets = payload["feed"]["Assets"]
    require(isinstance(assets, list) and len(assets) == 1, "Expected one signed full Windows package")
    package = assets[0]
    require(package["Version"] == version and package["Type"] == "Full" and
            package["PackageId"].casefold() == package_id.casefold(), "Windows package metadata does not match the release")
    name = package["FileName"]
    require(isinstance(name, str) and re.fullmatch(r"[A-Za-z0-9._-]{1,234}\.nupkg", name),
            "Unsafe Windows package name")
    names = {INSTALLER, name, feed.name, CHECKSUMS}
    if exact:
        require(set(item.name for item in directory.iterdir()) == names,
                "Unexpected or missing files in the Windows release handoff")

    hashes = {
        INSTALLER: verify_file(directory / INSTALLER, installer["size"], installer["sha256"]),
        name: verify_file(directory / name, package["Size"], package["SHA256"]),
        feed.name: digest(feed),
    }
    checksums = directory / CHECKSUMS
    require(checksums.is_file() and not checksums.is_symlink() and checksums.stat().st_size <= 4096,
            "Invalid Windows release checksum file")
    expected = {f"{hash_value}  {file_name}" for file_name, hash_value in hashes.items()}
    lines = checksums.read_text(encoding="ascii").splitlines()
    require(len(lines) == len(expected) and set(lines) == expected, "Windows release checksums do not match the signed files")
    return names


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--version", required=True)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--package-id", required=True)
    parser.add_argument("--channel", default="win-x64")
    parser.add_argument("--update-base-url")
    args = parser.parse_args()
    try:
        verify(args.directory, args.version, args.commit, args.package_id, args.channel,
               os.environ["CRA_WINDOWS_RELEASE_PUBLIC_KEY"], args.update_base_url)
    except (ValueError, TypeError, AttributeError, KeyError, OSError, binascii.Error) as error:
        parser.exit(1, f"Invalid Windows release handoff: {error}\n")
    print(f"Verified Windows {args.version} from {args.commit}")


if __name__ == "__main__":
    main()
