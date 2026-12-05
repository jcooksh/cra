#!/usr/bin/env python3
"""engine/chromium/apply-patches.py, on a made-up Chromium checkout: apply.sh must run again on an engine tree it
already patched. It used to ask each patch whether it was in (`git apply --reverse --check`), and a patch whose
lines a later patch edits next to answered no, so apply.sh stopped on the tree it had made (30 Nov 2026,
extension-profiles.patch). Run by scripts/test.sh."""
import hashlib
import json
import pathlib
import runpy
import subprocess
import sys
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parent.parent / "engine" / "chromium" / "apply-patches.py"

SERVICE = "".join(f"line {i}\n" for i in range(1, 21))


def diff(path: str, old: str, new: str) -> str:
    """A -p1 patch of one file, made by diff -u (new file when old is empty)."""
    with tempfile.TemporaryDirectory() as d:
        a, b = pathlib.Path(d, "a"), pathlib.Path(d, "b")
        a.write_text(old)
        b.write_text(new)
        out = subprocess.run(["diff", "-u", str(a), str(b)], capture_output=True, text=True).stdout
    body = out.split("\n", 2)[2]
    if not old:
        body = body.replace("@@ -1,0 ", "@@ -0,0 ", 1)
        return f"diff --git a/{path} b/{path}\nnew file mode 100644\n--- /dev/null\n+++ b/{path}\n{body}"
    return f"diff --git a/{path} b/{path}\n--- a/{path}\n+++ b/{path}\n{body}"


class ApplyPatches(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        root = pathlib.Path(self.dir.name)
        self.src, self.patches = root / "src", root / "patches"
        self.src.mkdir()
        self.patches.mkdir()
        self.write("chrome/service.cc", SERVICE)
        git = ["git", "-C", str(self.src)]
        subprocess.run(git + ["init", "-q"], check=True)
        subprocess.run(git + ["add", "-A"], check=True)
        subprocess.run(git + ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "chrome"], check=True)

    def tearDown(self):
        self.dir.cleanup()

    def write(self, path, text):
        p = self.src / path
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text)

    def series(self, patches):
        for name, text in patches.items():
            (self.patches / name).parent.mkdir(parents=True, exist_ok=True)
            (self.patches / name).write_text(text)
        (self.patches / "series").write_text("# made up\n" + "\n".join(patches) + "\n")

    def apply(self, *extra):
        return subprocess.run([sys.executable, "-I", str(SCRIPT), str(self.src), "--patches", str(self.patches),
                               "--no-hooks", *extra], capture_output=True, text=True)

    def neighbours(self):
        """Two patches of one file, the second editing the line next to the first's."""
        first = SERVICE.replace("line 10\n", "line 10 profiles\n")
        second = first.replace("line 11\n", "line 11 filter\n")
        self.series({"profiles.patch": diff("chrome/service.cc", SERVICE, first),
                     "filter.patch": diff("chrome/service.cc", first, second),
                     "ungoogled/new.patch": diff("chrome/new.cc", "", "made by a patch\n")})
        return second

    def test_runs_again_on_a_tree_it_patched(self):
        want = self.neighbours()
        r = self.apply()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual((self.src / "chrome/service.cc").read_text(), want)
        self.assertEqual((self.src / "chrome/new.cc").read_text(), "made by a patch\n")
        # What apply.sh asked before: the first patch says it isn't in, though it is.
        check = subprocess.run(["git", "-C", str(self.src), "apply", "--reverse", "--check",
                                str(self.patches / "profiles.patch")], capture_output=True)
        self.assertNotEqual(check.returncode, 0)
        mtimes = {p: (self.src / p).stat().st_mtime_ns for p in ("chrome/service.cc", "chrome/new.cc")}
        again = self.apply()
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertEqual(again.stdout, "")
        self.assertEqual({p: (self.src / p).stat().st_mtime_ns for p in mtimes}, mtimes)

    def test_a_file_changed_by_hand_is_set_back(self):
        want = self.neighbours()
        self.apply()
        self.write("chrome/service.cc", want.replace("line 3\n", "line 3 by hand\n"))
        r = self.apply("--dry-run")
        self.assertIn("would patch chrome/service.cc", r.stdout)
        self.assertIn("line 3 by hand", (self.src / "chrome/service.cc").read_text())
        r = self.apply()
        self.assertIn("patched chrome/service.cc", r.stdout)
        self.assertEqual((self.src / "chrome/service.cc").read_text(), want)

    def windows_script(self):
        root = pathlib.Path(self.dir.name)
        script = root / "engine" / "chromium" / SCRIPT.name
        script.parent.mkdir(parents=True)
        script.write_bytes(SCRIPT.read_bytes())
        (root / "windows").mkdir()
        return script, root / "windows" / "chromium-revision.txt"

    def test_windows_checks_revision_and_applies_only_its_series(self):
        script, pin = self.windows_script()
        browser_main = "chrome/browser/chrome_browser_main.cc"
        self.write(browser_main, '''#include "chrome/browser/chrome_browser_main.h"
  main_parts->AddParts(
      std::make_unique<ChromeBrowserMainExtraPartsThreadNotifier>(
          std::move(threads_ready_closure)));
''')
        git = ["git", "-C", str(self.src)]
        subprocess.run(git + ["add", browser_main], check=True)
        subprocess.run(git + ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "browser"], check=True)
        windows_sources = runpy.run_path(str(SCRIPT))["WINDOWS_SOURCES"]
        for source in windows_sources.values():
            target = script.parent / source
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes((SCRIPT.parent / source).read_bytes())
        want = SERVICE.replace("line 10\n", "line 10 hosted page\n")
        self.series({"windows.patch": diff("chrome/service.cc", SERVICE, want),
                     "shared.patch": diff("chrome/shared.cc", "", "fixed\n")})
        (self.patches / "series").write_text("not-a-Windows-patch.patch\n")
        (self.patches / "series-windows").write_text("windows.patch\n")
        (self.patches / "series-security").write_text("shared.patch\n")
        command = [sys.executable, "-I", str(script), str(self.src), "--windows", "--patches", str(self.patches)]
        pin.write_text("0" * 40)
        wrong = subprocess.run(command, capture_output=True, text=True)
        self.assertNotEqual(wrong.returncode, 0)
        self.assertIn("Windows series requires Chromium", wrong.stderr)
        self.assertEqual((self.src / "chrome/service.cc").read_text(), SERVICE)

        pin.write_bytes(subprocess.check_output(["git", "-C", str(self.src), "rev-parse", "HEAD"]))
        applied = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(applied.returncode, 0, applied.stderr)
        self.assertEqual((self.src / "chrome/service.cc").read_text(), want)
        self.assertEqual((self.src / "chrome/shared.cc").read_text(), "fixed\n")
        browser_source = (self.src / browser_main).read_text()
        self.assertIn("cra::g_extra_parts_factory()", browser_source)
        for destination, source in windows_sources.items():
            self.assertEqual((self.src / destination).read_bytes(), (SCRIPT.parent / source).read_bytes())
        again = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertEqual(again.stdout, "")

        # Model an earlier Windows patch hook that recorded its CRLF output as written.
        service = self.src / "chrome/service.cc"
        previous_bytes = want.replace("\n", "\r\n").encode()
        service.write_bytes(previous_bytes)
        receipt = self.src / ".git" / "cra-windows-overlay.json"
        entries = json.loads(receipt.read_text())
        entries["chrome/service.cc"] = hashlib.sha256(previous_bytes).hexdigest()
        receipt.write_text(json.dumps(entries))

        next_version = want.replace("hosted page", "new hosted page")
        (self.patches / "windows.patch").write_text(diff("chrome/service.cc", SERVICE, next_version))
        changed = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(changed.returncode, 0, changed.stderr)
        self.assertEqual((self.src / "chrome/service.cc").read_text(), next_version)

        (self.patches / "series-windows").write_text("")
        self.write("chrome/service.cc", next_version + "hand edit\n")
        conflict = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(conflict.returncode, 1)
        self.assertIn("would replace local changes", conflict.stderr)
        self.assertEqual((self.src / "chrome/service.cc").read_text(), next_version + "hand edit\n")

        self.write("chrome/service.cc", next_version)
        restored = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(restored.returncode, 0, restored.stderr)
        self.assertEqual((self.src / "chrome/service.cc").read_text(), SERVICE)

    def test_windows_preserves_local_changes_before_writing_any_patch(self):
        script, pin = self.windows_script()
        pin.write_bytes(subprocess.check_output(["git", "-C", str(self.src), "rev-parse", "HEAD"]))
        self.series({"windows.patch": diff("chrome/a.cc", "", "new header\n")
                     + diff("chrome/service.cc", SERVICE, SERVICE + "hosted page\n")})
        (self.patches / "series-windows").write_text("windows.patch\n")
        self.write("chrome/service.cc", SERVICE + "local edit\n")
        command = [sys.executable, "-I", str(script), str(self.src), "--windows", "--no-hooks", "--patches", str(self.patches)]
        conflict = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(conflict.returncode, 1)
        self.assertIn("would replace local changes", conflict.stderr)
        self.assertEqual((self.src / "chrome/service.cc").read_text(), SERVICE + "local edit\n")
        self.assertFalse((self.src / "chrome/a.cc").exists())

    def test_a_patch_that_does_not_apply_stops_it_and_writes_nothing(self):
        self.series({"good.patch": diff("chrome/service.cc", SERVICE, SERVICE.replace("line 2\n", "line 2 ok\n")),
                     "stale.patch": diff("chrome/service.cc", SERVICE.replace("line 15\n", "line 15 old\n"),
                                         SERVICE.replace("line 15\n", "line 15 new\n"))})
        r = self.apply()
        self.assertEqual(r.returncode, 1)
        self.assertIn("stale.patch doesn't apply", r.stderr)
        self.assertEqual((self.src / "chrome/service.cc").read_text(), SERVICE)


if __name__ == "__main__":
    unittest.main(verbosity=1)
