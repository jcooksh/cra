import Foundation
import WebView2Core
import WinAppSDK
import WindowsFoundation
import WinUI

/// A window's WebView2 permission requests, owned and completed on its WinUI dispatcher.
final class CraPermissionAdapter {
    private final class Request {
        let tabID: UUID
        let args: CoreWebView2PermissionRequestedEventArgs
        let deferral: WindowsFoundation.Deferral
        let question: String
        var dialog: ContentDialog?
        var presentation: AnyIAsyncOperation<ContentDialogResult>?

        init(tabID: UUID, args: CoreWebView2PermissionRequestedEventArgs,
             deferral: WindowsFoundation.Deferral, question: String) {
            self.tabID = tabID
            self.args = args
            self.deferral = deferral
            self.question = question
        }
    }

    private weak var root: Grid?
    private let dispatcher: WinAppSDK.DispatcherQueue
    private let isForeground: (UUID) -> Bool
    private var pending: Request?
    private var waiting: [Request] = []

    init(root: Grid, dispatcher: WinAppSDK.DispatcherQueue,
         isForeground: @escaping (UUID) -> Bool) {
        self.root = root
        self.dispatcher = dispatcher
        self.isForeground = isForeground
    }

    func attach(to core: CoreWebView2, tabID: UUID) {
        core.permissionRequested.addHandler { [weak self] _, args in
            guard let args else { return }
            args.savesInProfile = false
            args.state = .deny
            self?.receive(args, tabID: tabID)
        }
        core.navigationStarting.addHandler { [weak self] _, _ in
            self?.cancel(tabID: tabID)
        }
    }

    func cancel(tabID: UUID) {
        cancel { $0 == tabID }
    }

    func cancelInactiveRequest() {
        cancel { PermissionAsk.stepsAside(tabShown: isForeground($0)) }
    }

    func cancelAll() {
        cancel { _ in true }
    }

    private func cancel(where matches: (UUID) -> Bool) {
        let cancelled = waiting.filter { matches($0.tabID) }
        waiting.removeAll { matches($0.tabID) }
        for request in cancelled { try? request.deferral.complete() }
        guard let request = pending, matches(request.tabID) else { return }
        finish(request, allow: false)
        try? request.dialog?.hide()
    }

    private func receive(_ args: CoreWebView2PermissionRequestedEventArgs, tabID: UUID) {
        guard isForeground(tabID), waiting.count < 8,
              let question = Self.question(for: args.permissionKind, origin: args.uri),
              let deferral = try? args.getDeferral() else { return }

        waiting.append(Request(tabID: tabID, args: args, deferral: deferral, question: question))
        showNext()
    }

    private func showNext() {
        guard pending == nil else { return }
        while !waiting.isEmpty {
            let request = waiting.removeFirst()
            if isForeground(request.tabID) {
                pending = request
                // Leave the WebView2 event before opening the dialog.
                if (try? dispatcher.tryEnqueue({ [weak self, weak request] in
                    if let request { self?.show(request) }
                })) == true { return }
                pending = nil
            }
            try? request.deferral.complete()
        }
    }

    private func show(_ request: Request) {
        guard pending === request else { return }
        guard isForeground(request.tabID), let xamlRoot = root?.xamlRoot else {
            finish(request, allow: false)
            return
        }

        let dialog = ContentDialog()
        dialog.xamlRoot = xamlRoot
        dialog.title = "Site permission"
        dialog.content = request.question
        dialog.primaryButtonText = "Allow this time"
        dialog.closeButtonText = "Block"
        dialog.defaultButton = .close
        dialog.closed.addHandler { [weak self, weak request] _, args in
            if let request { self?.finish(request, allow: args?.result == .primary) }
        }
        request.dialog = dialog
        request.presentation = try? dialog.showAsync()
        if request.presentation == nil {
            finish(request, allow: false)
        }
    }

    private func finish(_ request: Request, allow: Bool) {
        guard pending === request else { return }
        pending = nil
        if allow && isForeground(request.tabID) {
            request.args.state = .allow
        }
        try? request.deferral.complete()
        showNext()
    }

    private static func question(for kind: CoreWebView2PermissionKind, origin: String) -> String? {
        guard let url = URLComponents(string: origin), let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil,
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host))
        else { return nil }

        let kinds: UInt
        switch kind {
        case .camera: kinds = 1
        case .microphone: kinds = 2
        case .geolocation: kinds = 4
        case .notifications: kinds = 8
        case .clipboardRead: kinds = 1 << 5
        case .windowManagement: kinds = 1 << 6
        case .localFonts: kinds = 1 << 11
        case .midiSystemExclusiveMessages: kinds = 1 << 13
        case .multipleAutomaticDownloads: kinds = 1 << 14
        case .otherSensors: kinds = 1 << 22
        case .persistentStorage: kinds = 1 << 23
        case .fileReadWrite: kinds = 1 << 27
        case .autoplay: return "Allow \(PermissionPrompt.host(origin)) to play media automatically?"
        default: return nil
        }
        return PermissionPrompt.question(origin: origin, kinds: kinds)
    }
}
