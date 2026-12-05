import SwiftUI

/// Settings ▸ Pages ▸ Margin (Ideas #366): a slider over PageMargin.range in whole points, its value beside it.
/// The window follows while it moves. Greyed while Edge to edge is on, which takes the margin away.
struct SettingsMarginSlider: View {
    @Binding var margin: Double
    var enabled = true

    var body: some View {
        SettingsPointsSlider("Margin", value: $margin, range: PageMargin.range, clamp: PageMargin.clamped,
                             enabled: enabled, disabledValue: 0)
    }
}

/// A slider in whole points with its value beside it: Settings ▸ Pages ▸ Margin, Settings ▸ Tabs ▸ Tab height and
/// Text size. What it shows and sets is `clamp`ed, so a stored value outside `range` shows as the nearest one.
struct SettingsPointsSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let clamp: (Double) -> Double
    var enabled = true
    /// What it reads while greyed (Margin: Edge to edge's 0 pt).
    var disabledValue: Double?

    init(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, clamp: @escaping (Double) -> Double,
         enabled: Bool = true, disabledValue: Double? = nil) {
        self.label = label
        self._value = value
        self.range = range
        self.clamp = clamp
        self.enabled = enabled
        self.disabledValue = disabledValue
    }

    var body: some View {
        HStack(spacing: 8) {
            Slider(value: Binding(get: { clamp(value) }, set: { value = clamp($0) }), in: range, step: 1) { Text(label) }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 120)
            Text("\(Int(enabled ? clamp(value) : disabledValue ?? clamp(value))) pt")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 32, alignment: .trailing)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .accessibilityElement(children: .combine)
    }
}
