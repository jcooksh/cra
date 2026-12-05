import AppKit
import SwiftUI

/// One tile on the progress step (Dia's CategoryItemView).
struct ImportCategory: Identifiable {
    enum State { case waiting, working, done, failed }
    let id: String
    let title: String
    let symbol: String
    var detail: String
    var state: State = .waiting
    /// The tile's count of what came over; its skipped items open from the tile.
    var report: ImportReport?
}

/// A progress tile; one with skipped items opens their list when clicked.
struct CategoryTile: View {
    let category: ImportCategory
    let c: ImportColors
    var height: CGFloat = 64
    var reportPasteboard: NSPasteboard = .general
    @State private var hover = false
    @State private var showsSkipped = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let report = category.report.flatMap { $0.skipped.isEmpty ? nil : $0 }
        HStack(spacing: 12) {
            Image(systemName: category.symbol).font(.system(size: 15)).foregroundStyle(c.body).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(category.title).font(.system(size: 14, weight: .medium)).foregroundStyle(c.title)
                if let report {
                    ViewThatFits(in: .horizontal) {
                        Text("\(category.detail) ›")
                        Text("\(report.shortSummary) ›")
                    }
                    .font(.system(size: 12)).foregroundStyle(c.caption).lineLimit(1).underline(hover)
                } else {
                    Text(category.detail).font(.system(size: 12)).foregroundStyle(c.caption).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Group {
                switch category.state {
                case .waiting: Circle().strokeBorder(c.radioRing, lineWidth: 1.5).frame(width: 18, height: 18)
                case .working: ProgressView().controlSize(.small)
                case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(c.ink.opacity(0.9))
                case .failed: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 15)).foregroundStyle(.orange)
                }
            }
            .frame(width: 22, height: 22)
            .transition(.scale.combined(with: .opacity))
        }
        .padding(.horizontal, 14)
        .frame(width: ImportMetrics.card.width, height: height)
        .background(shape.fill(hover && report != nil ? c.cardHover : .clear))
        .overlay(shape.strokeBorder(c.tileBorder, lineWidth: 1))
        .animation(.easeOut(duration: 0.2), value: category.state)
        .contentShape(shape)
        .onHover { hover = $0 }
        .onTapGesture { if report != nil { showsSkipped = true } }
        .modifier(OpensSkipped(on: report != nil) { showsSkipped = true })
        .popover(isPresented: $showsSkipped, arrowEdge: .bottom) {
            if let report { SkippedList(report: report, c: c, pasteboard: reportPasteboard) }
        }
    }
}

/// VoiceOver reads a tile with skipped items as one button that opens them; other tiles stay as they were.
private struct OpensSkipped: ViewModifier {
    let on: Bool
    let open: () -> Void
    func body(content: Content) -> some View {
        if on {
            content.accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { open() }
        } else {
            content
        }
    }
}
