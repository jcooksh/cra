import AppKit
import SwiftUI

/// A site offered on the pinned tabs step (Dia's PinnedTabButton).
struct PinCandidate: Identifiable, Hashable {
    var id: String { host }
    let host: String
    let name: String
    let url: String
}

/// The onboarding page for choosing which recommended sites to pin.
struct PinnedTabsPage: View {
    let candidates: [PinCandidate]
    let icons: [String: NSImage]
    let selected: Set<String>
    let c: ImportColors
    let toggle: (String) -> Void
    let onContinue: () -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        ZStack(alignment: .topLeading) {
            #if os(Windows)
            // Give the offset controls a full-page layout and hit-test area.
            c.background.frame(width: ImportMetrics.columnWidth + 2, height: ImportMetrics.height)
                .allowsHitTesting(false)
            #endif
            StepHeader(title: "Keep your favorites handy",
                       subtitle: "Pin the apps you use most so they're always a click away in Cra.", c: c)
            fadedGrid
                .offset(y: ImportMetrics.listTop - 8)
            PrimaryButton(title: selected.isEmpty ? "Skip" : "Pin \(selected.count)", c: c, enabled: true, action: onContinue)
                .offset(x: -1, y: ImportMetrics.buttonTop)
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(candidates) { candidate in
                    PinCard(candidate: candidate, icon: icons[candidate.host], on: selected.contains(candidate.host), c: c) {
                        toggle(candidate.host)
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .scrollIndicators(.never)
        .frame(width: ImportMetrics.columnWidth, height: ImportMetrics.listHeight + 8)
    }

    private var fadedGrid: some View {
        #if os(Windows)
        // Fade the list into its solid page background.
        grid.overlay {
            VStack(spacing: 0) {
                LinearGradient(colors: [c.background, .clear], startPoint: .top, endPoint: .bottom).frame(height: 8)
                Spacer(minLength: 0)
                LinearGradient(colors: [.clear, c.background], startPoint: .top, endPoint: .bottom).frame(height: 16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        }
        #else
        grid.mask(ScrollFade())
        #endif
    }
}

private struct PinCard: View {
    let candidate: PinCandidate
    let icon: NSImage?
    let on: Bool
    let c: ImportColors
    let toggle: () -> Void
    @State private var hover = false
    var body: some View {
        Button {
            #if os(macOS)
            withAnimation(.easeOut(duration: 0.12)) { toggle() }
            #else
            toggle()
            #endif
        } label: {
            card
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(candidate.name)
        .accessibilityValue(on ? "Selected" : "Not selected")
    }

    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(spacing: 7) {
            ZStack {
                if let icon {
                    Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: 26, height: 26)
                } else {
                    Image(systemName: "globe").font(.system(size: 20)).foregroundStyle(c.body)
                }
            }
            .frame(height: 28)
            Text(candidate.name).font(.system(size: 11, weight: .medium)).foregroundStyle(c.title).lineLimit(1)
        }
        .frame(maxWidth: .infinity).frame(height: 76)
        .background(shape.fill(on ? c.rowFillHover : (hover ? c.rowFillHover.opacity(0.6) : c.rowFill)))
        .overlay(shape.strokeBorder(on ? c.cardBorderSelected : c.rowBorder, lineWidth: on ? 1.5 : 0.5))
        .overlay(alignment: .topTrailing) {
            if on {
                #if os(Windows)
                Circle().fill(c.ink.opacity(0.9)).frame(width: 14, height: 14)
                    .overlay(Image(systemName: "checkmark").font(.system(size: 9)).foregroundStyle(c.background))
                    .padding(5)
                #else
                Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(c.ink.opacity(0.9)).padding(5)
                #endif
            }
        }
        .contentShape(shape)
    }
}
