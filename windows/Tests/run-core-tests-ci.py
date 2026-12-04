"""Run the native Windows Swift Testing executable and retain the raw xUnit report."""

import argparse
import os
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET


MACOS_ONLY = {
    ("CraCoreTests.AppIconCatalogTests", "theBundledIconHasALightADarkAndATintedLook()"):
        "Requires Apple's macOS actool.",
    ("CraCoreTests.DataFolderPathTests", "resolvedAsChromiumResolvesIt()"):
        "Asserts that macOS resolves /tmp to /private/tmp.",
}
SYMLINK_FIXTURES = {
    ("CraCoreTests.DataFolderPathTests", "aLinkedDataFolderIsNamedByWhereItIs()"),
    ("CraCoreTests.LiveFolderPluginTests", "packageRejectsEscapingSymlinksAndCatalogKeepsValidPackages()"),
}
SYMLINK_PERMISSION = re.compile(
    r"^Caught error: Error Domain=NSCocoaErrorDomain Code=512\b.*"
    r"NSUnderlyingError=(?:Win32Error\(code: 1314\)|Error Domain=org\.swift\.Foundation\.WindowsError Code=1314\b)"
)


def case_label(identifier):
    suite, name = identifier
    return f"{suite}/{name}"


def run(executable, report):
    report.parent.mkdir(parents=True, exist_ok=True)
    report.unlink(missing_ok=True)
    arguments = [str(executable.resolve()), "--xunit-output", str(report.resolve())]
    # Swift Testing matches regexes against identifiers that can include a source location.
    for suite, name in MACOS_ONLY:
        arguments += ["--skip", rf"^{re.escape(suite)}[./]{re.escape(name)}"]
    return subprocess.run(arguments, check=False).returncode


def assess(report, status):
    root = ET.parse(report).getroot()
    cases = list(root.iter("testcase"))
    if root.tag not in {"testsuite", "testsuites"} or not cases:
        raise ValueError("Swift Testing did not report any test cases.")
    containers = [root, *root.iter("testsuite")]
    if any(section.find("error") is not None or section.find("failure") is not None for section in containers):
        raise ValueError("Swift Testing reported an error outside an individual test case.")

    passed = skipped = 0
    blocked = []
    failed = []
    for case in cases:
        identifier = (case.attrib["classname"], case.attrib["name"])
        issues = [entry for entry in case if entry.tag in {"error", "failure"}]
        if identifier in SYMLINK_FIXTURES and len(issues) == 1 and SYMLINK_PERMISSION.match(
            issues[0].get("message", "")
        ):
            blocked.append(identifier)
        elif issues:
            failed.append(identifier)
        elif case.find("skipped") is not None:
            skipped += 1
        elif identifier in MACOS_ONLY:
            raise ValueError(f"Swift Testing executed the excluded case {case_label(identifier)}.")
        else:
            passed += 1

    lines = [
        f"Windows Swift Testing reported {len(cases):,} cases. "
        f"{passed:,} passed, {len(failed):,} failed, {skipped:,} skipped, "
        f"and {len(blocked):,} blocked by symlink permissions.",
        "",
        "### Platform exclusions",
        "",
        *(f"- `{case_label(case)}` — {reason}" for case, reason in MACOS_ONLY.items()),
        *(f"- `{case_label(case)}` — Windows denied symlink creation (Win32 1314)." for case in blocked),
    ]
    if failed:
        lines += ["", "### Test failures", "", *(f"- `{case_label(case)}`" for case in failed)]
    summary = "\n".join(lines) + "\n"
    print(summary, end="")
    if summary_path := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(summary_path, "a", encoding="utf-8") as output:
            output.write(summary)

    # Swift Testing uses exit 1 for failed assertions. A different status, or
    # exit 1 without a matching fixture error, cannot be a platform exception.
    if not passed or failed or status != (1 if blocked else 0):
        raise ValueError(f"Original Swift tests failed or left an inconsistent report (exit {status}).")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    try:
        status = run(args.executable, args.report)
        assess(args.report, status)
    except (OSError, ET.ParseError, KeyError, ValueError) as error:
        print(f"{error} Raw Swift Testing report: {args.report}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
