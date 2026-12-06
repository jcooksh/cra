import SwiftUI

extension SettingsArt {
    /// The open favorite's rim in its logo's colours.
    static var favoriteLogoOutline: some View {
        let t = ArtTint.lemon
        let logo = AngularGradient(colors: [red, yellow, green, blue, red], center: .center)
        return ArtCanvas(tint: t) {
            HStack(spacing: 4) {
                ArtFavorite(logo: blue, width: 20, height: 16)
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.white)
                    .frame(width: 20, height: 16)
                    .overlay(Circle().fill(logo).frame(width: 7, height: 7))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(logo, lineWidth: 1.6).padding(-2))
                ArtFavorite(logo: purple, width: 20, height: 16)
            }
            .padding(5)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(t.theme))
            .artLift()
            .at(9, 14)
        }
    }
}
