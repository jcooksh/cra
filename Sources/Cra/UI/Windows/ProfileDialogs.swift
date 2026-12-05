import SwiftUI

/// Arc 1.171's Spaces ▸ Change Profile (3 Nov): "Change <space>’s Profile" on a 450 × 338 pt
/// card, the space's icon on a blue tile with a profile badge, and a blue pill that picks Default,
/// another profile or New Profile. Change Profile with New Profile goes on to Create a new Profile.
struct ChangeProfileDialog: View {
    let space: Space
    let profiles: [BrowserProfile]
    /// The Default profile's name (#666).
    var defaultName = ProfileNames.defaultName
    let others: [Space]
    let onChange: (UUID?) -> Void
    let onCreate: (String, Set<UUID>) -> Void
    let onCancel: () -> Void
    @State private var choice: SpaceProfileChoice
    @State private var creating = false
    @State private var pill = CGRect.zero

    init(space: Space, profiles: [BrowserProfile], defaultName: String = ProfileNames.defaultName, spaces: [Space], onChange: @escaping (UUID?) -> Void,
         onCreate: @escaping (String, Set<UUID>) -> Void, onCancel: @escaping () -> Void) {
        self.space = space
        self.profiles = profiles
        self.defaultName = defaultName
        self.others = spaces
        self.onChange = onChange
        self.onCreate = onCreate
        self.onCancel = onCancel
        _choice = State(initialValue: .existing(space.profileID))
    }

    var body: some View {
        if creating {
            NewProfileDialog(spaces: others, ticked: [space.id], onCreate: onCreate, onCancel: onCancel)
        } else {
            picker
        }
    }

    private var choiceName: String {
        switch choice {
        case .new: return "New Profile"
        case .existing(let id): return id == nil ? defaultName : profiles.first { $0.id == id }?.name ?? defaultName
        }
    }

    private func showMenu() {
        // The dialog's own window, which needn't be key (Cra may be in the background).
        guard let content = NSApp.windows.last(where: { $0 is DialogPanel && $0.isVisible })?.contentView else { return }
        let m = NSMenu()
        m.autoenablesItems = false
        MenuItems.add(m, defaultName) { choice = .existing(nil) }
        for p in profiles { MenuItems.add(m, p.name) { choice = .existing(p.id) } }
        m.addItem(.separator())
        MenuItems.add(m, "New Profile") { choice = .new }
        // SwiftUI's global frame is top-left based in the window; the content view is not flipped.
        let y = content.isFlipped ? pill.maxY + 4 : content.bounds.height - pill.maxY - 4
        // Next turn of the run loop, so the button's press returns before the menu tracks.
        DispatchQueue.main.async { m.popUp(positioning: nil, at: NSPoint(x: pill.minX, y: y), in: content) }
    }

    private func confirm() {
        switch choice {
        case .new: creating = true
        case .existing(let id): if id == space.profileID { onCancel() } else { onChange(id) }
        }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 0) {
            SpaceProfileIcon(space: space).padding(.top, 38)
            (Text("Change ") + Text("\(space.title)’s").bold() + Text(" Profile"))
                .font(.system(size: 17.5))
                .foregroundStyle(.white)
                .padding(.top, 17)
            Text("Each Profile has different browser data, so you might get logged out of some websites, see different Favorites up top, or need to re-install extensions.")
                .font(.system(size: 14))
                .lineSpacing(0.7)
                .foregroundStyle(NewProfileDialog.body)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 375.5, alignment: .leading)
                .padding(.top, 12)
            HStack(spacing: 6) {
                (Text("\(space.title)’s").bold() + Text(" Profile"))
                    .font(.system(size: 14))
                    .foregroundStyle(Color(hex: "#DBDCDF"))
                // An NSMenu under the pill, like Arc's (Default, the other profiles, New Profile).
                Button(action: showMenu) {
                    // Arc's lavender circle with the chevron cut in the pill's blue, 14 pt.
                    HStack(spacing: 5) {
                        ZStack {
                            Circle().fill(Color(hex: "#BEC0F3"))
                            Image(systemName: "chevron.down").font(.system(size: 7, weight: .heavy)).foregroundStyle(Color(hex: "#2E36E7"))
                                .offset(y: 0.5)
                        }
                        .frame(width: 14, height: 14)
                        Text(choiceName).font(.system(size: 14)).foregroundStyle(Color(hex: "#BEC0F3"))
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 27)
                    .background(Color(hex: "#2E36E7"), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .background(GeometryReader { g in Color.clear.onAppear { pill = g.frame(in: .global) }
                        .onChange(of: g.frame(in: .global)) { _, f in pill = f } })
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(choiceName)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { showMenu() }
            }
            .padding(.top, 8)
            HStack(spacing: 7) {
                Spacer()
                DialogButton(title: "Cancel", key: "ESC", enabled: true, primary: false, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                DialogButton(title: "Change Profile", key: "↩", enabled: true, style: .accent, action: confirm)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 27.5)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 38.5)
        .frame(width: 450, height: 338)
        .modifier(DialogSurface())
    }
}

/// The space's emoji (or Icon-tab glyph) on Arc's 62 pt blue tile, with the profile smiley badge.
private struct SpaceProfileIcon: View {
    let space: Space

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: "#4049DC"))
                if let data = space.iconImage, let image = SpaceIconImage.image(data, points: 34) {
                    Image(nsImage: image)
                } else if let symbol = space.symbol {
                    SpaceSymbolImage(name: symbol, size: 26, weight: .medium).foregroundStyle(.white)
                } else {
                    Text(space.emoji.isEmpty ? "🌱" : space.emoji).font(.system(size: 30))
                }
            }
            .frame(width: 62, height: 62)
            .frame(width: 68, height: 68, alignment: .topLeading)
            ZStack {
                Circle().fill(Color(hex: "#30305D"))
                Circle().strokeBorder(Color(hex: "#6262A3"), lineWidth: 1.5)
                VStack(spacing: 2.5) {
                    HStack(spacing: 3.5) {
                        Capsule().fill(Color(hex: "#C4C4DC")).frame(width: 2, height: 5)
                        Capsule().fill(Color(hex: "#C4C4DC")).frame(width: 2, height: 5)
                    }
                    SmileArc().stroke(Color(hex: "#C4C4DC"), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 10, height: 2.5)
                }
            }
            .frame(width: 23, height: 23)
            .overlay(Circle().strokeBorder(NewProfileDialog.card, lineWidth: 2))
        }
        .frame(width: 68, height: 68)
    }
}
