import Foundation

final class RelativeDateTimeFormatter {
    enum UnitsStyle { case full }
    var locale: Locale = .autoupdatingCurrent
    var unitsStyle: UnitsStyle = .full

    func localizedString(for date: Date, relativeTo reference: Date) -> String {
        Date.AnchoredRelativeFormatStyle(anchor: date, presentation: .numeric, unitsStyle: .wide, locale: locale)
            .format(reference)
    }

    func localizedString(fromTimeInterval interval: TimeInterval) -> String {
        let reference = Date()
        return localizedString(for: reference.addingTimeInterval(interval), relativeTo: reference)
    }
}
