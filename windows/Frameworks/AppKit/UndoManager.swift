import Foundation

/// Window-owned undo history. An operation registers its inverse while running.
@MainActor
public final class UndoManager {
    private struct Action {
        weak var target: AnyObject?
        let invoke: (AnyObject) -> Void
        var name = ""
    }

    private enum Direction { case idle, undoing, redoing }
    private var direction = Direction.idle
    private var undoActions: [Action] = []
    private var redoActions: [Action] = []

    public var isUndoing: Bool { direction == .undoing }
    public var isRedoing: Bool { direction == .redoing }
    public var canUndo: Bool { undoActions.contains { $0.target != nil } }
    public var canRedo: Bool { redoActions.contains { $0.target != nil } }

    public func registerUndo<Target: AnyObject>(withTarget target: Target, handler: @escaping (Target) -> Void) {
        let action = Action(target: target, invoke: { if let target = $0 as? Target { handler(target) } })
        switch direction {
        case .idle:
            redoActions.removeAll()
            undoActions.removeAll { $0.target == nil }
            undoActions.append(action)
        case .undoing:
            redoActions.append(action)
        case .redoing:
            undoActions.append(action)
        }
    }

    public func setActionName(_ name: String) {
        if isUndoing {
            if let last = redoActions.indices.last { redoActions[last].name = name }
        } else if let last = undoActions.indices.last {
            undoActions[last].name = name
        }
    }

    public var undoActionName: String { undoActions.last { $0.target != nil }?.name ?? "" }
    public var redoActionName: String { redoActions.last { $0.target != nil }?.name ?? "" }

    public func removeAllActions(withTarget target: AnyObject) {
        undoActions.removeAll { $0.target == nil || $0.target === target }
        redoActions.removeAll { $0.target == nil || $0.target === target }
    }

    public func undo() {
        guard direction == .idle else { return }
        while let action = undoActions.popLast() {
            guard let target = action.target else { continue }
            direction = .undoing
            defer { direction = .idle }
            action.invoke(target)
            return
        }
    }

    public func redo() {
        guard direction == .idle else { return }
        while let action = redoActions.popLast() {
            guard let target = action.target else { continue }
            direction = .redoing
            defer { direction = .idle }
            action.invoke(target)
            return
        }
    }
}
