"""Project the original SoftwareUpdater declarations into the Windows upgrade test."""
from pathlib import Path
import sys

repo = Path(sys.argv[1])
out = Path(sys.argv[2]); out.mkdir(exist_ok=True)
source = (repo / 'Sources/Cra/Services/SoftwareUpdater.swift').read_text(encoding="utf-8")
# These three presentation and debug helpers are independent of the update flow.
# Check exact boundaries before omitting them from the component build.
for start, end in (
    ('    /// Settings ▸ Advanced, next to Check for Updates:', '    /// This launch came from an automatic restart'),
    ('    func openDownloadPage() {', '    private func showWindow() {'),
    ('    /// `cra://debug?updaterRelaunch=<button>`:', '    func windowDidClose() {'),
):
    first = source.index(start)
    last = source.index(end, first)
    source = source[:first] + source[last:]
expected = '    @objc func checkForUpdates(_ sender: Any?) {'
assert source.count(expected) == 1
source = source.replace(expected, expected.replace('@objc ', ''))
(out / 'SoftwareUpdater.swift').write_text('import Foundation\nimport FoundationNetworking\nimport CoreGraphics\n' + source, encoding='utf-8')
for service in ('Scheduler', 'UpdatePrewarmer'):
    path = repo / f'Sources/Cra/Services/{service}.swift'
    (out / path.name).write_text(path.read_text(encoding="utf-8"), encoding="utf-8")
for core in ('InstalledBundle', 'UpdateChannel', 'UpdateNotice', 'UpdatedCardRows', 'SiteLinks', 'UpdatePrewarm', 'SpellCheck'):
    path = repo / f'Packages/CraCore/Sources/CraCore/{core}.swift'
    extra = 'import FoundationXML\n' if core == 'UpdateChannel' else ''
    (out / path.name).write_text(extra + path.read_text(encoding="utf-8"), encoding="utf-8")
# Compile the real state models and their source dependencies into the
# component. The production app instead gets the entire CraCore module.
models = (Path(__file__).parent / "core-state-sources.txt").read_text(encoding="utf-8").splitlines()
for name in models:
    path = repo / "Packages/CraCore/Sources/CraCore" / name
    (out / path.name).write_text("import FoundationNetworking\nimport CoreFoundation\n" + path.read_text(encoding="utf-8"), encoding="utf-8")
app = (repo / 'Sources/Cra/App/AppDelegate.swift').read_text(encoding="utf-8")
first = app.index('    func prepareForUpdateRelaunch() {')
last = app.index('    /// Arc 1.172', first)
(out / 'AppDelegateUpdate.swift').write_text('import AppKit\n\nextension AppDelegate {\n' + app[first:last] + '}\n', encoding='utf-8')
