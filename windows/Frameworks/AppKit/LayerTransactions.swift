import Foundation

public final class CATransaction {
    private static let key = "Cra.AppKit.layerTransaction"

    private final class Batch {
        var starts: [() -> Void] = []
        var finishes: [() -> Void] = []
    }

    private final class Scope {
        let parent: Scope?
        let batch: Batch
        var duration: CFTimeInterval
        var timing: CAMediaTimingFunction?
        var disablesActions: Bool
        var completion: Completion?

        init(_ parent: Scope?) {
            self.parent = parent
            batch = parent?.batch ?? Batch()
            duration = parent?.duration ?? 0.25
            timing = parent?.timing
            disablesActions = parent?.disablesActions ?? false
        }
    }

    private final class Completion {
        let group = DispatchGroup()
        let action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }

        func completeWhenReady() {
            if Thread.isMainThread, group.wait(timeout: .now()) == .success { action() }
            else { group.notify(queue: .main, execute: action) }
        }
    }

    private static var current: Scope? {
        get { Thread.current.threadDictionary[key] as? Scope }
        set {
            if let newValue { Thread.current.threadDictionary[key] = newValue }
            else { Thread.current.threadDictionary.removeObject(forKey: key) }
        }
    }

    public static func begin() { current = Scope(current) }

    public static func commit() {
        guard let scope = current else { return }
        current = scope.parent
        if let completion = scope.completion {
            scope.batch.finishes.append { completion.completeWhenReady() }
        }
        guard scope.parent == nil else { return }
        for start in scope.batch.starts { start() }
        for finish in scope.batch.finishes { finish() }
    }

    public static func setAnimationDuration(_ value: CFTimeInterval) {
        current?.duration = value.isFinite ? max(0, value) : 0
    }

    public static func setAnimationTimingFunction(_ value: CAMediaTimingFunction?) {
        current?.timing = value
    }

    public static func disableActions() -> Bool { current?.disablesActions ?? false }

    public static func setDisableActions(_ value: Bool) { current?.disablesActions = value }

    public static func setCompletionBlock(_ block: (() -> Void)?) {
        guard let scope = current else { return }
        let previous = scope.completion
        scope.completion = block.map(Completion.init)
        if let previous {
            if Thread.isMainThread { previous.action() }
            else { DispatchQueue.main.async(execute: previous.action) }
        }
    }

    public static func flush() {
        // Explicit transactions retain their changes until their matching commit.
        guard current == nil, Thread.isMainThread else { return }
        MainActor.assumeIsolated {
            for window in NSApplication.shared.windows where window.isVisible {
                window.platformHost?.displayPendingPaint()
            }
        }
    }

    static func startExplicitAnimation(_ start: @escaping () -> Void) -> (() -> Void)? {
        guard let scope = current else {
            start()
            return nil
        }
        let groups = completionGroups(for: scope)
        for group in groups { group.enter() }
        scope.batch.starts.append(start)
        return { for group in groups { group.leave() } }
    }

    private static func completionGroups(for scope: Scope) -> [DispatchGroup] {
        var groups: [DispatchGroup] = []
        var enclosing: Scope? = scope
        while let transaction = enclosing {
            if let group = transaction.completion?.group { groups.append(group) }
            enclosing = transaction.parent
        }
        return groups
    }

    static func animate<Value>(from: Value, to: Value, interpolate: @escaping (Value, Value, CGFloat) -> Value,
                               viewContext: NSAnimationContext? = nil,
                               redraw: @escaping () -> Void) -> LayerTransition<Value>? {
        guard let scope = current, Thread.isMainThread, viewContext != nil || !scope.disablesActions else { return nil }
        let duration = viewContext?.duration ?? scope.duration
        guard duration.isFinite, duration > 0 else { return nil }
        let timing = viewContext?.timingFunction ?? scope.timing ?? CAMediaTimingFunction(name: .default)
        let delay = viewContext?.animationDelay ?? 0
        let repeats = viewContext?.repeatsAnimation ?? false
        let autoreverses = viewContext?.autoreversesAnimation ?? false
        let transition = LayerTransition(value: from, groups: completionGroups(for: scope))
        scope.batch.starts.append { [weak transition] in
            guard let transition else { return }
            MainActor.assumeIsolated {
                transition.timer = WindowAnimation(duration: duration, timing: timing, delay: delay,
                                                   repeats: repeats, autoreverses: autoreverses) { [weak transition] progress, finished in
                    guard let transition else { return }
                    transition.value = finished ? to : interpolate(from, to, progress)
                    if finished { transition.finish() }
                    redraw()
                }
            }
        }
        return transition
    }
}

final class LayerTransition<Value> {
    var value: Value
    var timer: WindowAnimation?
    private(set) var isFinished = false
    private var groups: [DispatchGroup]

    init(value: Value, groups: [DispatchGroup]) {
        self.value = value
        self.groups = groups
        for group in groups { group.enter() }
    }

    func finish() {
        isFinished = true
        timer = nil
        for group in groups { group.leave() }
        groups.removeAll()
    }

    deinit { finish() }
}
