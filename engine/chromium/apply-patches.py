#!/usr/bin/env python3
"""apply-patches.py <chromium src> [--patches <dir>] [--no-hooks]: Cra's changes to Chrome's own code, from
engine/chromium/patches/series and the startup hooks below, into a Chromium checkout. Run by apply.sh.

Every file the series or a hook changes is rebuilt from Chrome's own copy (the checkout's HEAD): the patches go on in
the series' order in a scratch folder, then the hooks, and only a file that comes out different is written to the
checkout. So a second run writes nothing and rebuilds nothing, and a patch whose lines a later patch changes doesn't
stop it. apply.sh used to ask each patch whether it was already in (`git apply --reverse --check`); a patch whose
context a later one edits answers no, and apply.sh then stopped on an engine tree it had made itself (30 Nov 2026:
extension-profiles.patch, whose lines cra-demand-content-filter.patch edits next to).

The macOS entry point restores any hand edits in files it owns. The explicit --windows entry point
selects its native startup hooks and Windows series, and refuses to replace hand edits."""
import argparse
import pathlib
import re
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent


def series(patches: pathlib.Path, filename: str) -> list[pathlib.Path]:
    names = [line.strip() for line in (patches / filename).read_text().splitlines()]
    security = patches / "series-security"
    if security.is_file():
        names += [line.strip() for line in security.read_text().splitlines()]
    return [patches / n for n in names if n and not n.startswith("#")]


def touched(patch: pathlib.Path) -> set[str]:
    """The paths a patch reads or writes (-p1), /dev/null left out."""
    paths = set()
    for line in patch.read_text(errors="replace").splitlines():
        m = re.match(r"^(?:\+\+\+ b|--- a)/(\S+)", line)
        if m:
            paths.add(m.group(1))
    return paths


# The hooks: (path, old, new, done). Each edit goes in once; `done` says it's in.
NOTIFIER = '''  main_parts->AddParts(
      std::make_unique<ChromeBrowserMainExtraPartsThreadNotifier>(
          std::move(threads_ready_closure)));'''
MAC = "chrome/browser/chrome_browser_main_mac.mm"
# The bridge's Objective-C classes (CraCEF.h), which Cra's app links against: data, after every function.
CLASSES = ["CraApplication", "CraBrowser", "CraCEFRuntime", "CraDownloadInfo", "CraSSLStatus"]
OBJC = "".join(f"_OBJC_CLASS_$_{c}\n_OBJC_METACLASS_$_{c}\n" for c in CLASSES)
BROWSER_HOOKS = [
    ("chrome/browser/chrome_browser_main.cc", NOTIFIER, NOTIFIER + '''
  if (cra::g_extra_parts_factory) {
    main_parts->AddParts(cra::g_extra_parts_factory());
  }''', "cra::g_extra_parts_factory"),
    ("chrome/browser/chrome_browser_main.cc", '#include "chrome/browser/chrome_browser_main.h"\n',
     '#include "chrome/browser/chrome_browser_main.h"\n\n#include "chrome/browser/cra_engine_hooks.h"\n',
     '#include "chrome/browser/cra_engine_hooks.h"'),
]
MAC_HOOKS = [
    (MAC, '#include "chrome/browser/chrome_browser_main_mac.h"\n',
     '#include "chrome/browser/chrome_browser_main_mac.h"\n\n#include "chrome/browser/cra_engine_hooks.h"\n',
     '#include "chrome/browser/cra_engine_hooks.h"'),
    (MAC, '''  // Create the app delegate by requesting the shared AppController.
  CHECK_EQ(nil, NSApp.delegate);''', '''  // Cra's app keeps its own delegate and main menu.
  if (cra::g_embedder_owns_app) {
    return content::RESULT_CODE_NORMAL_EXIT;
  }

  // Create the app delegate by requesting the shared AppController.
  CHECK_EQ(nil, NSApp.delegate);''', "cra::g_embedder_owns_app) {\n    return"),
    (MAC, '''void ChromeBrowserMainPartsMac::DidEndMainMessageLoop() {
  [AppController.sharedController didEndMainMessageLoop];''', '''void ChromeBrowserMainPartsMac::DidEndMainMessageLoop() {
  if (cra::g_embedder_owns_app) {
    return;
  }
  [AppController.sharedController didEndMainMessageLoop];''',
     "if (cra::g_embedder_owns_app) {\n    return;\n  }\n  [AppController"),
    ("chrome/app/framework.exports", "_ChromeMain\n", "_ChromeMain\n_CraEngineMain\n", "_CraEngineMain"),
    # framework.order wants _ChromeMain last among the functions.
    ("chrome/app/framework.order", "\n_ChromeMain\n", "\n_CraEngineMain\n_ChromeMain\n", "_CraEngineMain"),
    ("chrome/app/framework.exports", "_CraEngineMain\n", "_CraEngineMain\n" + OBJC, "_OBJC_CLASS_$_CraBrowser"),
    ("chrome/app/framework.order", "\n_ChromeMain\n", "\n_ChromeMain\n" + OBJC, "_OBJC_CLASS_$_CraBrowser"),
]
BUILD_GN = "chrome/BUILD.gn"


WINDOWS_SOURCES = {
    "chrome/browser/cra_engine_hooks.h": "hooks/cra_engine_hooks.h",
    "cra/engine_lifecycle.cc": "cra/engine_lifecycle.cc",
    "cra/engine_lifecycle.h": "cra/engine_lifecycle.h",
    "cra/hosted_browser.cc": "cra/hosted_browser.cc",
    "cra/hosted_browser.h": "cra/hosted_browser.h",
    "cra/page_history.cc": "cra/page_history.cc",
    "cra/page_history.h": "cra/page_history.h",
    "cra/windows/browser_entry_win.cc": "cra/windows/browser_entry_win.cc",
    "cra/windows/browser_entry_win.h": "cra/windows/browser_entry_win.h",
    "cra/windows/engine_startup_win.cc": "cra/windows/engine_startup_win.cc",
    "cra/windows/engine_startup_win.h": "cra/windows/engine_startup_win.h",
    "cra/windows/history_swipe_win.cc": "cra/windows/history_swipe_win.cc",
    "cra/windows/history_swipe_win.h": "cra/windows/history_swipe_win.h",
    "cra/windows/hosted_page_history.cc": "cra/windows/hosted_page_history.cc",
    "cra/windows/hosted_page_history.h": "cra/windows/hosted_page_history.h",
    "cra/windows/hosted_web_contents.cc": "cra/windows/hosted_web_contents.cc",
    "cra/windows/hosted_web_contents.h": "cra/windows/hosted_web_contents.h",
    "cra/windows/page_viewport_win.cc": "cra/windows/page_viewport_win.cc",
    "cra/windows/page_viewport_win.h": "cra/windows/page_viewport_win.h",
    "cra/windows/profile_lock_win.h": "cra/windows/profile_lock_win.h",
}


def hook(work: pathlib.Path, hooks: list) -> None:
    for path, old, new, done in hooks:
        p = work / path
        s = p.read_text()
        if done in s:
            continue
        if s.count(old) != 1:
            sys.exit(f"apply.sh: {path} doesn't have the expected text once; update the hook")
        p.write_text(s.replace(old, new))


def add_mac_dependency(work: pathlib.Path) -> None:
    # chrome_dll depends on //cra:core.
    p = work / BUILD_GN
    s = p.read_text()
    if '"//cra:core"' not in s:
        i = s.index('target(_dll_target_type, "chrome_dll")')
        anchor = '      "//chrome/common/profiler",\n'
        j = s.index(anchor, i)
        p.write_text(s[:j + len(anchor)] + '      "//cra:core",\n' + s[j + len(anchor):])


def pristine(src: pathlib.Path, path: str) -> bytes | None:
    """Chrome's own copy of a file (the checkout's HEAD), or None for a file a patch adds."""
    r = subprocess.run(["git", "-C", str(src), "show", f"HEAD:{path}"], capture_output=True)
    return r.stdout if r.returncode == 0 else None


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("--patches", default=str(HERE / "patches"))
    ap.add_argument("--no-hooks", action="store_true", help="the series only (Tests/test_apply_patches.py)")
    ap.add_argument("--windows", action="store_true", help="apply the Windows series to the pinned checkout, without macOS hooks")
    ap.add_argument("--dry-run", action="store_true", help="say which files would change, write nothing")
    args = ap.parse_args()
    src = pathlib.Path(args.src).resolve()
    if args.windows:
        revision = (HERE.parents[1] / "windows" / "chromium-revision.txt").read_text().strip()
        if not re.fullmatch(r"[0-9a-f]{40}", revision):
            ap.error("invalid Windows Chromium revision pin")
        head = subprocess.run(["git", "-C", str(src), "rev-parse", "--verify", "HEAD"],
                              capture_output=True, text=True)
        if head.returncode or head.stdout.strip() != revision:
            ap.error(f"the Windows series requires Chromium {revision}; found {head.stdout.strip() or 'no checkout'}")
    patch_root = pathlib.Path(args.patches).resolve()
    patches = series(patch_root, "series-windows" if args.windows else "series")
    hooks = [] if args.no_hooks else BROWSER_HOOKS + ([] if args.windows else MAC_HOOKS)
    windows_sources = WINDOWS_SOURCES if args.windows and not args.no_hooks else {}
    add_mac = not (args.no_hooks or args.windows)

    paths = {path for patch in patches for path in touched(patch)}
    paths.update(h[0] for h in hooks)
    paths.update(windows_sources)
    if add_mac:
        paths.add(BUILD_GN)

    with tempfile.TemporaryDirectory() as tmp:
        work = pathlib.Path(tmp)
        unpatched = {path: pristine(src, path) for path in paths}
        for path, data in unpatched.items():
            if data is not None:
                (work / path).parent.mkdir(parents=True, exist_ok=True)
                (work / path).write_bytes(data)
        for patch in patches:
            # Outside any git repository, git apply patches the folder it runs in.
            r = subprocess.run(["git", "apply", str(patch)], cwd=work, capture_output=True, text=True)
            if r.returncode != 0:
                sys.stderr.write(r.stderr)
                name = patch.relative_to(patch_root)
                print(f"apply.sh: {name} doesn't apply to Chrome's files (after the patches before it in the series)",
                      file=sys.stderr)
                return 1
        hook(work, hooks)
        if add_mac:
            add_mac_dependency(work)
        for path, source in windows_sources.items():
            target = work / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes((HERE / source).read_bytes())

        changes = []
        for path in sorted(paths):
            made, target = work / path, src / path
            want = made.read_bytes() if made.exists() else None
            have = target.read_bytes() if target.exists() else None
            if want == have:
                continue
            if args.windows:
                # A Windows checkout may have CRLF even though the Git blobs use LF.
                original = unpatched[path]
                if have is not None:
                    have = have.replace(b"\r\n", b"\n")
                if have not in (original, want):
                    print(f"Windows Chromium patching would replace local changes in {path}", file=sys.stderr)
                    return 1
            changes.append((path, target, want))

        for path, target, want in changes:
            if args.dry_run:
                print(f"would {'remove' if want is None else 'patch'} {path}")
            elif want is None:
                target.unlink()
                print(f"removed {path}")
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(want)
                print(f"patched {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
