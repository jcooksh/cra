#!/usr/bin/env python3
"""Check the actual compiler input trees against an immutable upstream commit."""

import hashlib
import os
from pathlib import Path
import re
import stat
import subprocess
import sys


SOURCE_ROOTS = ("Sources/Cra", "Packages/CraCore")


def git(repo: Path, *args: str) -> bytes:
    return subprocess.run(
        ["git", "-C", str(repo), *args], check=True, stdout=subprocess.PIPE,
    ).stdout


def upstream_entries(repo: Path, commit: str) -> dict[str, tuple[str, str]]:
    data = git(repo, "ls-tree", "--full-tree", "-rz", commit, "--", *SOURCE_ROOTS)
    entries = {}
    for record in data.split(b"\0")[:-1]:
        attributes, name = record.split(b"\t", 1)
        mode, kind, blob = attributes.decode("ascii").split()
        if kind != "blob":
            raise ValueError(f"Unexpected upstream entry {os.fsdecode(name)} ({kind}).")
        entries[name.decode("utf-8")] = (mode, blob)
    if any(not any(path.startswith(root + "/") for path in entries) for root in SOURCE_ROOTS):
        raise ValueError(f"Expected both source trees in upstream commit {commit}.")
    return entries


def working_entries(repo: Path):
    def visit(directory: Path):
        for entry in directory.iterdir():
            attributes = entry.lstat()
            mode = attributes.st_mode
            reparse_point = getattr(attributes, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
            if stat.S_ISDIR(mode) and not reparse_point:
                yield from visit(entry)
            else:
                yield entry, mode, reparse_point

    for root in SOURCE_ROOTS:
        directory = repo / root
        if directory.is_dir() and directory.resolve() == directory:
            yield from visit(directory)


def compare(repo: Path, expected: dict[str, tuple[str, str]]) -> list[str]:
    remaining = expected.copy()
    changes = []
    for entry, mode, reparse_point in working_entries(repo):
        name = entry.relative_to(repo).as_posix()
        upstream = remaining.pop(name, None)
        if upstream is None:
            changes.append(f"A\t{name}")
            continue
        expected_mode, expected_blob = upstream
        if stat.S_ISLNK(mode) and expected_mode == "120000":
            content = os.fsencode(os.readlink(entry))
        elif stat.S_ISREG(mode) and not reparse_point and expected_mode in ("100644", "100755"):
            if os.name != "nt" and bool(mode & stat.S_IXUSR) != (expected_mode == "100755"):
                changes.append(f"M\t{name} (executable bit)")
                continue
            content = entry.read_bytes()
        else:
            changes.append(f"T\t{name}")
            continue
        header = f"blob {len(content)}\0".encode("ascii")
        if hashlib.sha1(header + content, usedforsecurity=False).hexdigest() != expected_blob:
            changes.append(f"M\t{name}")
    changes.extend(f"D\t{name}" for name in remaining)
    return sorted(changes, key=lambda change: change.split("\t", 1)[1])


def main() -> int:
    repo = Path(__file__).resolve().parents[1]
    try:
        commit = (repo / "windows/upstream-source-commit.txt").read_text(encoding="ascii").strip()
        if re.fullmatch(r"[0-9a-f]{40}", commit) is None:
            raise ValueError("The source pin must be a full upstream Git commit hash.")
        git(repo, "cat-file", "-e", commit + "^{commit}")
        expected = upstream_entries(repo, commit)
        changes = compare(repo, expected)
    except (OSError, subprocess.CalledProcessError, ValueError) as error:
        print(f"Cannot verify pinned upstream sources: {error}", file=sys.stderr)
        return 2
    if changes:
        print(f"Source drift from {commit} ({len(changes)} paths):", file=sys.stderr)
        print("\n".join(changes), file=sys.stderr)
        return 1
    print(f"Verified {len(expected)} source files against upstream {commit}.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
