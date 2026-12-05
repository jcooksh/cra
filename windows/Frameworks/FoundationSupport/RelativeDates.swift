import Foundation

public final class RelativeDateTimeFormatter {
    public enum UnitsStyle { case full, short }
    public enum DateTimeStyle { case numeric, named }
    public var dateTimeStyle: DateTimeStyle = .numeric
    public var locale: Locale = .autoupdatingCurrent
    public var unitsStyle: UnitsStyle = .full

    public init() {}

    public func localizedString(for date: Date, relativeTo reference: Date) -> String {
        Date.AnchoredRelativeFormatStyle(anchor: date, presentation: dateTimeStyle == .named ? .named : .numeric,
                                         unitsStyle: unitsStyle == .short ? .abbreviated : .wide, locale: locale)
            .format(reference)
    }

    public func localizedString(fromTimeInterval interval: TimeInterval) -> String {
        let reference = Date()
        return localizedString(for: reference.addingTimeInterval(interval), relativeTo: reference)
    }
}
