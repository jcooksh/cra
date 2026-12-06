import Foundation

public protocol TimelineSchedule {
    var refreshInterval: TimeInterval? { get }
}

public struct PeriodicTimelineSchedule: TimelineSchedule {
    public let startDate: Date
    public let interval: TimeInterval

    public var refreshInterval: TimeInterval? {
        interval.isFinite && interval > 0 ? interval : nil
    }

    public init(from startDate: Date, by interval: TimeInterval) {
        self.startDate = startDate
        self.interval = interval
    }
}

public struct EveryMinuteTimelineSchedule: TimelineSchedule {
    public init() {}
    public var refreshInterval: TimeInterval? { 60 }
}

public extension TimelineSchedule where Self == PeriodicTimelineSchedule {
    static func periodic(from startDate: Date, by interval: TimeInterval) -> PeriodicTimelineSchedule {
        PeriodicTimelineSchedule(from: startDate, by: interval)
    }
}

public extension TimelineSchedule where Self == EveryMinuteTimelineSchedule {
    static var everyMinute: EveryMinuteTimelineSchedule { EveryMinuteTimelineSchedule() }
}

public struct TimelineViewDefaultContext {
    public enum Cadence: Equatable, Comparable, Sendable {
        case live, seconds, minutes
    }

    public let date: Date
    public let cadence: Cadence

    public init(date: Date, cadence: Cadence = .seconds) {
        self.date = date
        self.cadence = cadence
    }
}

public struct TimelineView<Schedule: TimelineSchedule, Content: View>: View {
    private let schedule: Schedule
    private let content: (TimelineViewDefaultContext) -> Content
    @State private var currentDate = Date()

    public init(_ schedule: Schedule, @ViewBuilder content: @escaping (TimelineViewDefaultContext) -> Content) {
        self.schedule = schedule
        self.content = content
    }

    public var body: some View {
        content(TimelineViewDefaultContext(date: currentDate, cadence: .seconds))
            .task {
                guard let interval = schedule.refreshInterval else { return }
                let nanoseconds = UInt64(max(0.05, interval) * 1_000_000_000)
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: nanoseconds)
                    if !Task.isCancelled {
                        currentDate = Date()
                    }
                }
            }
    }
}

public struct TaskView<Content: View, ID: Equatable>: View {
    private final class Runner {
        var task: Task<Void, Never>?

        func restart(priority: TaskPriority, action: @escaping @MainActor () async -> Void) {
            task?.cancel()
            task = Task(priority: priority) { await action() }
        }

        func cancel() {
            task?.cancel()
            task = nil
        }

        deinit { task?.cancel() }
    }

    let content: Content
    let id: ID
    let priority: TaskPriority
    let action: @MainActor () async -> Void
    @State private var runner = Runner()

    public var body: some View {
        content
            .onAppear { runner.restart(priority: priority, action: action) }
            .onChange(of: id) { _, _ in runner.restart(priority: priority, action: action) }
            .onDisappear { runner.cancel() }
    }
}

public extension View {
    func task(priority: TaskPriority = .userInitiated,
              _ action: @escaping @MainActor () async -> Void) -> TaskView<Self, Int> {
        TaskView(content: self, id: 0, priority: priority, action: action)
    }

    func task<T: Equatable>(id value: T, priority: TaskPriority = .userInitiated,
                            _ action: @escaping @MainActor () async -> Void) -> TaskView<Self, T> {
        TaskView(content: self, id: value, priority: priority, action: action)
    }
}
