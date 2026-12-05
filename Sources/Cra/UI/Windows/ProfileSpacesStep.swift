import SwiftUI

/// Arc 1.171's "Which Spaces should use this Profile?" (the second step of Create a new Profile),
/// measured from a 2x capture (3 Nov): a 450 × 506 pt card; each space as a 63 × 95 pt card in its
/// theme over a 16 pt circle (green with a tick when chosen) and its name, 76 pt apart.
struct ProfileSpacesStep: View {
    let spaces: [Space]
    @Binding var ticked: Set<UUID>
    let onBack: () -> Void
    let onCreate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProfileAvatar().padding(.top, 38.5)
            Text("Which Spaces should use this Profile?")
                .font(.system(size: 17.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.top, 19)
            DialogExplanation.profileSpaces(color: NewProfileDialog.body)
                .padding(.top, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 13) {
                    ForEach(spaces) { s in
                        SpaceChoice(space: s, on: ticked.contains(s.id)) {
                            if ticked.contains(s.id) { ticked.remove(s.id) } else { ticked.insert(s.id) }
                        }
                    }
                }
                .padding(.horizontal, 38.5)
            }
            .padding(.horizontal, -38.5)
            .frame(height: 155)
            .padding(.top, 14)
            HStack(spacing: 7) {
                Spacer()
                DialogButton(title: "Back", key: "ESC", enabled: true, primary: false, action: onBack)
                    .keyboardShortcut(.cancelAction)
                DialogButton(title: "Create Profile", key: "↩", enabled: true, style: .accent, action: onCreate)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 31)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 38.5)
        .frame(width: 450, height: 506)
        .modifier(DialogSurface())
    }
}

/// One space in the step above: the theme as a little window, the circle, the name.
private struct SpaceChoice: View {
    let space: Space
    let on: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            VStack(spacing: 14.5) {
                let palette = space.theme.palette
                ZStack {
                    Color(white: palette.isDark ? 0.12 : 0.97)
                    #if os(Windows)
                    SpaceBackgroundGradient.fill(palette: palette, size: CGSize(width: 63, height: 95))
                    #else
                    SpaceBackground(palette: palette)
                    #endif
                }
                .frame(width: 63, height: 95)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.3), lineWidth: 1))
                ZStack {
                    if on {
                        Circle().fill(Color(hex: "#007C00"))
                        Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Color(hex: "#062A1E"))
                    } else {
                        Circle().strokeBorder(Color(hex: "#5B616F"), lineWidth: 1.5)
                    }
                }
                .frame(width: 16, height: 16)
                Text(space.title)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(hex: "#C8CAD2"))
                    .lineLimit(1)
                    .frame(width: 76)
            }
            .frame(width: 63)
            #if os(macOS)
            .contentShape(Rectangle())
            #endif
        }
        .buttonStyle(.plain)
        .accessibilityLabel(space.title)
        .accessibilityValue(on ? "1" : "0")
    }
}
