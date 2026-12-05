// Compile with WindowsHistorySwipeBinding.swift and -D CRA_TEST_WINDOWS_HISTORY_SWIPE.
@MainActor
private enum NativeRegistration {
    static var callback: WindowsHistorySwipeBinding.NativeCallback?
    static var cookie: UnsafeMutableRawPointer?
    static var unsetCalls = 0
    static var rejectInstall = false
    static var rejectClear = false

    static let setHandler: WindowsHistorySwipeBinding.NativeSetter = { _, cookie, callback in
        if callback == nil {
            unsetCalls += 1
            if rejectClear { return 0 }
        } else if rejectInstall {
            return 0
        }
        Self.cookie = cookie
        Self.callback = callback
        return 1
    }
}

@MainActor
private final class PageView {
    var canClose = true
    var closes = 0
}

@MainActor
private func bind(_ page: UnsafeMutableRawPointer, to view: PageView) -> WindowsHistorySwipeBinding? {
    WindowsHistorySwipeBinding(webContents: page, setHandler: NativeRegistration.setHandler, pageView: view) {
        guard let view = $0 as? PageView, view.canClose else { return nil }
        return { view.closes += 1 }
    }
}

MainActor.assumeIsolated {
    let page = UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1)
    defer { page.deallocate() }
    let view = PageView()

    NativeRegistration.rejectInstall = true
    precondition(bind(page, to: view) == nil)
    NativeRegistration.rejectInstall = false
    let first = bind(page, to: view)!
    precondition(WindowsHistorySwipeBinding.binding(where: { $0 === view }) === first)
    let staleCallback = NativeRegistration.callback!
    let staleCookie = NativeRegistration.cookie
    precondition(staleCallback(staleCookie, 0) == 1 && view.closes == 0)
    precondition(staleCallback(staleCookie, 1) == 1 && view.closes == 1)
    precondition(bind(page, to: view) == nil)
    view.canClose = false
    precondition(staleCallback(staleCookie, 1) == 0 && view.closes == 1)

    NativeRegistration.rejectClear = true
    precondition(!first.unbind() && NativeRegistration.unsetCalls == 1)
    view.canClose = true
    precondition(staleCallback(staleCookie, 0) == 1)
    NativeRegistration.rejectClear = false
    precondition(first.unbind() && NativeRegistration.unsetCalls == 2)
    precondition(first.unbind() && NativeRegistration.unsetCalls == 2)
    precondition(staleCallback(staleCookie, 1) == 0)
    precondition(WindowsHistorySwipeBinding.binding(where: { $0 === view }) == nil)

    var liveView: PageView? = PageView()
    let next = bind(page, to: liveView!)!
    let nextCookie = NativeRegistration.cookie
    precondition(nextCookie != staleCookie)
    precondition(staleCallback(staleCookie, 1) == 0)
    precondition(staleCallback(nextCookie, 0) == 1)
    liveView = nil
    precondition(staleCallback(nextCookie, 0) == 0)
    next.pageDidDestroy()
    precondition(next.unbind() && NativeRegistration.unsetCalls == 2)
    precondition(staleCallback(nextCookie, 1) == 0)

    var dropped = bind(page, to: view)
    let droppedCookie = NativeRegistration.cookie
    precondition(dropped != nil && staleCallback(droppedCookie, 0) == 1)
    dropped = nil
    precondition(staleCallback(droppedCookie, 1) == 0)
    precondition(NativeRegistration.unsetCalls == 2)
    print("PASS history swipe registration, callback and teardown")
}
