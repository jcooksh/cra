import AppKit
import SwiftUI

struct UpdaterProgress: View {
    let value: Double?
    let label: String

    var body: some View {
        VStack(spacing: 6) {
            if let value {
                ProgressView(value: value).controlSize(.small)
            } else {
                ProgressView().progressViewStyle(.linear).controlSize(.small)
            }
            Text(label).font(.system(size: 11).monospacedDigit()).foregroundStyle(Color(nsColor: .updaterSecondary))
        }
        .frame(width: 170)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }
}

extension NSColor {
    /// The version and status lines use 50% ink in both appearances.
    static let updaterSecondary = NSColor(name: nil) { appearance in
        NSColor(white: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 1 : 0, alpha: 0.5)
    }
}
