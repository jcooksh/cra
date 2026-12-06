import SwiftUI

/// The band at the top of Settings ▸ Agents, like Max's: agents' faces round "Agents".
struct AgentsBanner: View {
    static let ground = Color(.sRGB, red: 0.38, green: 0.31, blue: 0.86)

    var body: some View {
        ZStack {
            Self.ground
            ForEach(Array([(-300.0, -14.0, 34.0, -12.0), (-238, 30, 22, 8), (-190, -34, 18, -20), (-150, 22, 40, 14),
                           (170, -26, 26, 10), (222, 26, 38, -10), (290, -20, 22, 18), (340, 30, 30, -6)].enumerated()), id: \.offset) { _, f in
                ArtAgentFace(size: f.2).rotationEffect(.degrees(f.3)).offset(x: f.0, y: f.1)
            }
            HStack(spacing: 12) {
                ArtAgentFace(size: 54, rim: .white)
                Text("Agents").font(.system(size: 50, weight: .black, design: .rounded)).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.18), radius: 0, x: 2, y: 2)
            }
            .offset(y: -3)
        }
        .frame(height: 125)
        .clipShape(SettingsScallopedBand())
        .accessibilityHidden(true)
    }
}
