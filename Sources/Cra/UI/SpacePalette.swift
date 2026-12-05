import AppKit
import Observation
import SwiftUI

/// Colors derived from a space theme, the way Arc derives a
/// semanticColorPalette from the window theme.
struct SpacePalette {
    let isDark: Bool
    let gradientColors: [Color]
    let textPrimary: Color
    let textSecondary: Color
    let textTertiary: Color
    let hoverFill: Color
    let selectedFill: Color
    let separator: Color
    /// The sidebar URL pill and a favorite tile at rest; both take `pillHoverFill` under the pointer.
    let pillFill: Color
    /// Arc 1.172.1 (live, 9 Nov 2026, GitHub #293): the URL pill and the favorite tiles share one hover,
    /// a shade darker on light themes and lighter on dark ones. Cra's pill went near-white instead.
    let pillHoverFill: Color
    let toolbarFill: Color
    let folderTint: Color
    /// Light themes: Arc's folder glyph (FolderTones), an opaque front in tintedLight, the outline in
    /// shadedDark and the back panel in midTone. Dark themes keep Cra's own: white at 14 % (fill) and
    /// 85 % (outline) over the sidebar, flattened onto the sidebar's colour so an open folder is opaque.
    let folderFill: Color
    let folderBack: Color
    /// A renamed split's pane count (Arc: the palette's cutoutColor). Arc 1.171 live, 3 Nov: the theme
    /// colour at ~60% on a dark theme; a light theme takes tintedLight, as the folder front does.
    let countBadgeFill: Color
    let noise: Double
    /// Opacity of the gradient over the blurred desktop at the top and bottom
    /// stops (1 when not vibrant). Arc's light themes get more opaque downwards.
    let gradientAlpha: Double
    let gradientAlphaBottom: Double
    let vibrant: Bool
    /// One flat colour over Arc's solid-theme material (ShellView.solidBackdrop).
    let solid: Bool
    /// Whether that material is Arc's light one: the space's Light or Dark, or macOS' on Auto (#455).
    var lightMaterial = false
    /// A gradient whose colours read dark, over Arc's darker material for those (#643).
    var darkGradient = false
    /// Settings ▸ Tabs ▸ "Translucent sidebar" (Ideas #366): the colours over SidebarGlass's material.
    var glass = false
    /// One colour over Arc's material, and whether macOS itself shows Dark: with the window inactive, Arc lays both
    /// on a dark grey on macOS Dark (SidebarBackdrop.solidInactiveDark, #876).
    var oneColour = false
    var macOSDark = false
    /// The sidebar's colour at the bottom of the tab list, opaque, as it shows over its material: what a
    /// now-playing card in the theme's colour is laid over (NowPlayingTint.theme, Ideas #366).
    var playerGround: Color = .clear

    /// Arc's one-colour opacity (SpaceTheme.solidAlpha, where the measurements are).
    static func solidAlpha(intensity: Double) -> Double { SpaceTheme.solidAlpha(intensity: intensity) }

    /// Outline and fill for a folder glyph; nil (Auto) is the theme's pair.
    func folderColors(_ style: FolderIconStyle?) -> (tint: Color, fill: Color, back: Color) {
        switch style {
        case nil: return (folderTint, folderFill, folderBack)
        case .white?: return (.white.opacity(0.92), .white.opacity(0.22), .white.opacity(0.22))
        case .black?: return (.black.opacity(0.8), .black.opacity(0.12), .black.opacity(0.12))
        }
    }
}

extension SpaceTheme {
    static func blend(_ a: String, _ b: String, _ t: Double) -> Color {
        let x = HexColor.components(a) ?? (0.5, 0.5, 0.5), y = HexColor.components(b) ?? (0.5, 0.5, 0.5)
        let k = max(0, min(1, t))
        return Color(.sRGB, red: x.r + (y.r - x.r) * k, green: x.g + (y.g - x.g) * k, blue: x.b + (y.b - x.b) * k, opacity: 1)
    }

    private static func mix(_ hex: String, towardWhite: Bool, amount: Double) -> Color {
        let c = HexColor.components(hex) ?? (0.5, 0.5, 0.5)
        let target = towardWhite ? 1.0 : 0.0
        let a = max(0, min(1, amount))
        return Color(.sRGB, red: c.r + (target - c.r) * a, green: c.g + (target - c.g) * a, blue: c.b + (target - c.b) * a, opacity: 1)
    }

    /// Arc's toolbar band: the first theme colour pushed to a dark, fully
    /// saturated shade on light themes (Victor: #72601D) and a muted,
    /// slightly darker one on dark themes (JYSK: #0E0B16).
    /// Light: 46% brightness, saturation +0.10 (Victor #F8D558 → #725F1D, Arc #72601D).
    /// Dark: 60% saturation, 80% brightness (JYSK #010220 → #0A0B19, Arc #0E0B16).
    /// Arc's light-theme ink: the first theme colour pushed to ~13% brightness
    /// (Victor #F8D558 → ≈#201A0C; Arc's row titles sample 32/26/0).
    static func inkColor(_ hex: String) -> Color {
        let c = HexColor.components(hex) ?? (0.5, 0.5, 0.5)
        var (h, s, v) = hsb(c.r, c.g, c.b)
        s = min(1, s + 0.10); v *= 0.135
        let o = rgb(h: h, s: s, v: v)
        return Color(.sRGB, red: o.0, green: o.1, blue: o.2, opacity: 1)
    }

    static func toolbarColor(_ hex: String, dark: Bool) -> Color {
        let c = HexColor.components(hex) ?? (0.5, 0.5, 0.5)
        var (h, s, v) = hsb(c.r, c.g, c.b)
        if dark { s *= 0.6; v *= 0.8 } else { s = min(1, s + 0.10); v *= 0.46 }
        let o = rgb(h: h, s: s, v: v)
        return Color(.sRGB, red: o.0, green: o.1, blue: o.2, opacity: 1)
    }

    /// The theme as macOS shows it now: an Auto theme's light or dark half. Read under
    /// observation tracking, a switch of macOS' appearance redraws whatever showed the old half.
    var shown: SpaceTheme { resolved(systemDark: SystemAppearance.shared.isDark) }

    var palette: SpacePalette {
        let systemDark = SystemAppearance.shared.isDark
        let forcedDark = SystemAppearance.shared.forcedDark
        let glass = SidebarGlassSetting.shared.isOn
        let theme = resolved(systemDark: systemDark)
        let lightMaterial = usesLightMaterial(systemDark: systemDark, forcedDark: forcedDark)
        // Under the glass the space's Light or Dark (Auto: macOS) picks dark or pale glass and the text follows it,
        // as Arc's appearance picks its material (SidebarGlass.isDark, #1144); elsewhere the colours pick the text.
        let glassDark = glass ? SidebarGlass.isDark(self, systemDark: systemDark, forcedDark: forcedDark) : nil
        var p = theme.fixedPalette(lightMaterial: lightMaterial, glass: glass, dark: glassDark)
        p.lightMaterial = glassDark.map { !$0 } ?? lightMaterial
        p.darkGradient = !glass && theme.drawnOverDarkGradientMaterial
        p.glass = glass
        p.oneColour = !glass && theme.solid
        p.macOSDark = SystemAppearance.shared.macOSDark
        return p
    }

    /// The palette of a resolved theme (its appearance is light or dark, or judged by colour).
    /// `glass`: Settings ▸ Tabs ▸ "Translucent sidebar" (Ideas #366), every theme thin over SidebarGlass.
    /// `dark`: the glass's side when it decides the text (SidebarGlass.isDark), else the colours' own.
    private func fixedPalette(lightMaterial: Bool, glass: Bool = false, dark glassDark: Bool? = nil) -> SpacePalette {
        let dark = glassDark ?? isDark
        let base = colors.isEmpty ? ["#DDDDDD"] : colors
        // Over Arc's material (one colour, or a gradient made in the editor, #643): the colours at
        // Arc's one-colour opacity. Vibrant (an imported Arc theme): its stops at `intensity` over the blur.
        // Opaque: intensity 1 = the raw colors; lower pulls toward white/black.
        let overMaterial = drawnOverMaterial || glass
        let pull = vibrant || solid || glass ? 0 : (1 - intensity) * (dark ? 0.35 : 0.6)
        var stops = base.map { SpaceTheme.mix($0, towardWhite: !dark, amount: pull) }
        if stops.count == 1 { stops.append(SpaceTheme.mix(base[0], towardWhite: !dark, amount: pull + 0.15)) }

        let folder = FolderTones(themeColor: self.accent ?? base[0], dark: dark)
        let alphaTop = glass ? SidebarGlass.alpha(intensity: intensity) : overMaterial ? SpacePalette.solidAlpha(intensity: intensity)
            : vibrant ? (dark ? max(0.35, min(0.9, intensity * 2.2)) : min(0.95, intensity * 1.70)) : 1
        let alphaBottom = glass ? SidebarGlass.alpha(intensity: intensity) : overMaterial ? SpacePalette.solidAlpha(intensity: intensity)
            : vibrant ? (dark ? max(0.35, min(0.9, intensity * 2.2)) : min(0.95, intensity * 2.35)) : 1
        // Dark themes: Arc's palette tones (shadedDark front, midTone back) read wrong next to Cra's
        // dark sidebar (Victor, 4 Nov), so the folder keeps the earlier white-over-sidebar look, made
        // opaque. Under a translucent theme the sidebar is the top colour over the dark material
        // (underWindowBackground with ShellView's lift), about 20 % white; a solid one on Light is over
        // Arc's light material instead, about 75 % white over a typical desktop (#455).
        let material = glass ? SidebarGlass.ground(dark: dark) : overMaterial && lightMaterial ? 0.75 : 0.2
        let ground = alphaTop < 1 ? Color(white: material).blendedToward(stops[0], alphaTop) : stops[0]
        let darkFill = ground.blendedToward(.white, 0.14)
        let bottom = stops[stops.count - 1]
        let playerGround = alphaBottom < 1 ? Color(white: material).blendedToward(bottom, alphaBottom) : bottom
        var palette = SpacePalette(
            isDark: dark,
            gradientColors: stops,
            textPrimary: dark ? .white.opacity(0.92) : SpaceTheme.inkColor(self.accent ?? base[0]),
            textSecondary: dark ? .white.opacity(0.6) : .black.opacity(0.5),
            textTertiary: dark ? .white.opacity(0.38) : .black.opacity(0.38),
            // Arc 1.170 live: a hovered row darkens ~4.5% (220/210/171 → 210/200/163), it does not lighten.
            hoverFill: dark ? .white.opacity(0.07) : .black.opacity(0.045),
            selectedFill: dark ? .white.opacity(0.13) : .white.opacity(0.74),
            separator: dark ? .white.opacity(0.12) : .black.opacity(0.09),
            pillFill: Color(SidebarTones.pill(dark: dark)),
            pillHoverFill: Color(SidebarTones.pillHover(dark: dark)),
            // Arc: the toolbar is the first theme color at ~46% (dark) / lightened a touch (dark themes).
            toolbarFill: SpaceTheme.toolbarColor(self.accent ?? base[0], dark: dark),
            folderTint: dark ? ground.blendedToward(.white, 0.85) : Color(folder.outline),
            folderFill: dark ? darkFill : Color(folder.front),
            folderBack: dark ? darkFill : Color(folder.back),
            countBadgeFill: dark ? Color(hex: self.accent ?? base[0]).opacity(0.6) : Color(folder.front),
            noise: noise,
            // Calibrated against Arc's rendering of a 0.25-intensity vibrant theme.
            // Fitted to Arc's Victor theme (intensity 0.25) over white and black
            // backdrops: light vibrant themes run 0.45 → 0.59 over a HUD blur
            // (which passes ~55% of the backdrop and adds ~30/255 grey).
            // Re-fitted 25 Oct against Arc 1.170 over solid white/black backdrops (same
            // screen, same window frame): Arc's sidebar = c + k·backdrop with k 0.32 → 0.23
            // and c 123/116/83 → 159/129/95 (Victor theme). The dark HUD material (own tint
            // 27, passes 52 %) could not reach both, so light vibrant themes now blur through
            // an untinted CABackdropLayer with a 0.19 dim and a 0.16→0.18 lift (ShellView);
            // opacity 0.43 top / 0.59 bottom then matches Arc within ±5 over white and black.
            gradientAlpha: alphaTop,
            gradientAlphaBottom: alphaBottom,
            vibrant: vibrant || solid || glass,
            solid: overMaterial
        )
        palette.playerGround = playerGround
        return palette
    }
}

/// Settings ▸ Tabs ▸ "Translucent sidebar" (Ideas #366), which every palette reads: the windows'
/// refresh copies it from the store, and views drawn from a palette redraw when it changes.
@Observable
final class SidebarGlassSetting: @unchecked Sendable {
    static let shared = SidebarGlassSetting()
    /// Written on the main thread only.
    var isOn = false
}

/// Settings ▸ Tabs ▸ Tab height and Text size (Discussions #637, TabSize): the windows' refresh copies them from
/// the store, and the tab lists make their rows again when they change.
enum SidebarDensitySetting {
    /// Written on the main thread only.
    nonisolated(unsafe) static var current: TabSize = .arc
}

/// The app's light or dark appearance, which an Auto space theme follows (Arc: appearanceBased):
/// macOS', unless View ▸ Appearance sets NSApp.appearance to Light or Dark, as Arc's does (#362).
@Observable
final class SystemAppearance: @unchecked Sendable {
    static let shared = SystemAppearance()
    /// Written on the main thread only.
    private(set) var isDark = false
    /// View ▸ Appearance set to Dark (true) or Light (false), nil on Automatic: every space's sidebar
    /// takes it, as Arc's one appearance setting does (#700).
    private(set) var forcedDark: Bool?

    /// The system color mode, even when View ▸ Appearance forces the app’s mode.
    /// The inactive sidebar material follows the system (#876).
    var macOSDark: Bool {
        #if os(Windows)
        return windowsSystemDark
        #else
        return forcedDark == nil ? isDark : UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        #endif
    }

    /// View ▸ Appearance changed (WebsiteAppearance.forcesDark).
    @MainActor func setForced(_ dark: Bool?) { if dark != forcedDark { forcedDark = dark } }
    #if os(Windows)
    private var windowsSystemDark = false
    @ObservationIgnored private var observation: NSObjectProtocol?
    #else
    @ObservationIgnored private var observation: NSKeyValueObservation?
    #endif

    @MainActor func start() {
        #if os(Windows)
        if observation == nil {
            observation = NotificationCenter.default.addObserver(forName: NSApplication.appearanceDidChangeNotification,
                                                                  object: NSApp, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
        }
        NSApp.refreshSystemAppearance()
        update()
        #else
        update()
        observation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.update() }
        }
        #endif
    }

    @MainActor private func update() {
        #if os(Windows)
        let nativeDark = NSApp.systemAppearance.name == .darkAqua
        if nativeDark != windowsSystemDark { windowsSystemDark = nativeDark }
        #endif
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if dark != isDark { isDark = dark }
    }
}

extension Color {
    /// A sidebar tone: white or black at its opacity.
    init(_ tone: SidebarTones.Tone) { self = (tone.white ? Color.white : Color.black).opacity(tone.alpha) }

    /// Mix toward another color in sRGB (amount 0...1).
    func blendedToward(_ other: Color, _ amount: Double) -> Color {
        guard amount > 0 else { return self }
        let a = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        let b = NSColor(other).usingColorSpace(.sRGB) ?? .gray
        let t = max(0, min(1, amount))
        return Color(.sRGB, red: Double(a.redComponent + (b.redComponent - a.redComponent) * t),
                     green: Double(a.greenComponent + (b.greenComponent - a.greenComponent) * t),
                     blue: Double(a.blueComponent + (b.blueComponent - a.blueComponent) * t), opacity: 1)
    }
}
