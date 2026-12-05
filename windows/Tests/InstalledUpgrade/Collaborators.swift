import AppKit
import CraCEF
import Foundation

// The component uses the original updater and AppDelegate update methods.
// It supplies an isolated browser host in place of Cra's full tabs and sidebar.
@MainActor
final class AppDelegate {
    let store: FixtureStore
    let main = FixtureMainWindow()
    let composition = FixtureComposition()
    let mainWindows: [FixtureMainWindow] = []
    let littleWindows: [NSWindow] = []
    var isRelaunching = false
    var isUpdateRelaunching = false

    init(save: @escaping () -> Void) { self.store = FixtureStore(save: save) }
    func relaunch() { preconditionFailure("The fixture only accepts Velopack's actual relaunch") }
    func confirmQuitCancellingDownloads() -> Bool { preconditionFailure("The fixture does not start unrelated downloads") }
}

@MainActor final class FixtureComposition { let clock: Scheduler = LiveScheduler.shared }
@MainActor final class FixtureStore {
    var settings = AppSettings()
    let save: () -> Void
    init(save: @escaping () -> Void) { self.save = save }
    func saveAll() { save() }
    func createTab(url: String, select: Bool) { preconditionFailure("The updater fixture does not open sidebar links") }
}

@MainActor final class FixtureMainWindow {
    var isImportVisible: Bool { false }
    func saveFrameNow() { preconditionFailure("The fixture does not own fully composed Cra windows") }
    func showWindow(_ sender: Any?) { preconditionFailure("The updater fixture does not open sidebar links") }
}

public struct AppSettings { var askedToStar = false }
@MainActor final class DownloadHistory {
    static let shared = DownloadHistory()
    var hasRunningDownloads: Bool { false }
}
@MainActor final class PictureInPictureChrome {
    static let shared = PictureInPictureChrome()
    var isPlaying: Bool { false }
}
@MainActor final class UpdaterWindowController: NSWindowController {
    init(updater: SoftwareUpdater) { super.init(window: nil) }
    override func showWindow(_ sender: Any?) { preconditionFailure("The fixture exercises the automatic updater") }
}
