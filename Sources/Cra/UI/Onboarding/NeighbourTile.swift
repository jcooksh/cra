import AppKit
import SwiftUI

struct NeighbourTile: View {
    let icon: NSImage?
    let dark: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        ZStack {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high)
                    .frame(width: 106 * 1024 / 824, height: 106 * 1024 / 824)
                    .opacity(0.85)
            } else {
                shape.fill(LinearGradient(colors: [.white.opacity(dark ? 0.22 : 0.6), .white.opacity(dark ? 0.1 : 0.3)], startPoint: .top, endPoint: .bottom))
                shape.strokeBorder(.white.opacity(dark ? 0.25 : 0.7), lineWidth: 1)
            }
        }
        .frame(width: 106, height: 106)
    }
}
