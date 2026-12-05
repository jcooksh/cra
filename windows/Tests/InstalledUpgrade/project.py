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
app = (repo / 'Sources/Cra/App/AppDelegate.swift').read_text(encoding="utf-8")
first = app.index('    func prepareForUpdateRelaunch() {')
last = app.index('    /// Arc 1.172', first)
(out / 'AppDelegateUpdate.swift').write_text('import AppKit\n\nextension AppDelegate {\n' + app[first:last] + '}\n', encoding='utf-8')

main = (repo / 'windows/Tests/HostedChromium/main.swift').read_text(encoding='utf-8')
start = main.index('    guard let rootPath =')
end = main.index('    test.start()', start)
main = main[:start] + '''    guard let rootPath = env["CRA_HOSTED_COMPONENT_ROOT"], let profile = env["CRA_DATA_DIR"],
          let expectedVersion = env["CRA_HOSTED_COMPONENT_VERSION"] else { exit(2) }
    let root = URL(fileURLWithPath: rootPath, isDirectory: true).standardizedFileURL
    guard URL(fileURLWithPath: profile, isDirectory: true).standardizedFileURL == root.appendingPathComponent("profile", isDirectory: true),
          let upgrade = InstalledUpgrade(shared: root, urls: launchURLs, arguments: arguments) else { exit(2) }
    let test = HostedChromiumTest(root: upgrade.root, first: upgrade.url, version: expectedVersion, upgrade: upgrade)
''' + main[end:]


def replace(original: str, replacement: str) -> None:
    global main
    if main.count(original) != 1:
        raise RuntimeError('Hosted Chromium fixture changed: ' + original.splitlines()[0])
    main = main.replace(original, replacement)


replace('case first, screenshot, second, returning, sandbox, quitting',
        'case first, screenshot, second, returning, sandbox, updating, quitting')
replace('    let version: String\n', '    let version: String\n    let upgrade: InstalledUpgrade\n')
replace('init(root: URL, first: URL, version: String) {',
        'init(root: URL, first: URL, version: String, upgrade: InstalledUpgrade) {\n        self.upgrade = upgrade')
replace('Date().addingTimeInterval(60)', 'Date().addingTimeInterval(240)')
replace('        write(String(GetCurrentProcessId()), to: "browser.pid")', '''        upgrade.initialize(quit: { [weak self] in self?.finishUpgrade() }, fail: { [weak self] in self?.fail($0) })
        write(String(GetCurrentProcessId()), to: "browser.pid")''')
replace('        note("PASS framework integration finished")', '''        if !upgrade.complete(note: note) {
            note("FAIL The verified update did not queue through the original Windows lifecycle")
            exit(6)
        }
        note("PASS framework integration finished")''')
replace('''                phase = .quitting
                quit()
            }
        case .screenshot, .quitting: break''', '''                phase = .updating
                upgrade.activate(note: note, quit: finishUpgrade, fail: fail)
            }
        case .screenshot, .updating, .quitting: break''')
replace('    private func quit() {', '''    private func finishUpgrade() {
        phase = .quitting
        quit()
    }

    private func quit() {''')
(out / 'main.swift').write_text(main, encoding='utf-8')
