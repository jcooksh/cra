import SwiftUI

// Metrics measured from Dia 1.54's import window at 2x (window 928×544 pt, left
// column inset 32, art panel from x 451); colours from its asset catalogs
// (BoostBrowser_UnboxingUI / BoostBrowser_Onboarding), dark values checked
// against pixels. See docs/arc-reverse-engineering.md, "Dia import onboarding".
enum ImportMetrics {
    static let inset: CGFloat = 32
    static let columnWidth: CGFloat = 440
    static let height: CGFloat = 544
    static let titleTop: CGFloat = 56
    static let subtitleTop: CGFloat = 104
    static let listTop: CGFloat = 174
    static let listHeight: CGFloat = 280
    static let buttonTop: CGFloat = 470
    static let buttonHeight: CGFloat = 42
    static let artX: CGFloat = 451
    static let card = CGSize(width: 215, height: 80)
    static let gap: CGFloat = 10
}

struct StepHeader: View {
    let title: String
    let subtitle: String
    let c: ImportColors
    var body: some View {
        // Dia sets these in Exposure; New York is the closest face macOS ships.
        Group {
            #if os(Windows)
            Text(title).font(.system(size: 29, weight: .regular))
            #else
            Text(title).font(.system(size: 29, weight: .regular, design: .serif)).tracking(-0.6)
            #endif
        }
            .foregroundStyle(c.title)
            .lineLimit(1)
            .frame(width: ImportMetrics.columnWidth, height: 36, alignment: .leading)
            .offset(y: ImportMetrics.titleTop)
        Text(subtitle)
            .font(.system(size: 15))
            .lineSpacing(2.5)
            .foregroundStyle(c.body)
            .frame(width: 431, height: 46, alignment: .topLeading)
            .offset(y: ImportMetrics.subtitleTop)
    }
}

/// Soft top and bottom edges on the scrolling lists.
struct ScrollFade: View {
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
        }
    }
}

/// Full-width primary button with Dia's return-key glyph.
struct PrimaryButton: View {
    let title: String
    let c: ImportColors
    let enabled: Bool
    var width: CGFloat = ImportMetrics.columnWidth + 2
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button { if enabled { action() } } label: {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13, weight: .semibold))
                #if os(Windows)
                Text("↩").font(.system(size: 12, weight: .medium)).opacity(0.75)
                #else
                Image(systemName: "return").font(.system(size: 12, weight: .medium)).opacity(0.75)
                #endif
            }
            .foregroundStyle(enabled ? c.primaryText : c.primaryTextDisabled)
            .frame(maxWidth: .infinity)
            .frame(height: ImportMetrics.buttonHeight)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(hover && enabled ? c.primaryFillHover : c.primaryFill))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
        .onHover { hover = $0 }
        .accessibilityLabel(title)
        .frame(width: width)
    }
}
