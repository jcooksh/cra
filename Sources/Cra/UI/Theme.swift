import AppKit
import Observation
import SwiftUI

struct NoiseOverlay: View {
    let amount: Double
    let isDark: Bool
    var body: some View {
        Image(nsImage: NoiseTexture.image)
            .resizable(resizingMode: .tile)
            .opacity(amount * (isDark ? 0.1 : 0.09))
            .blendMode(isDark ? .screen : .multiply)
            .allowsHitTesting(false)
    }
}

struct SpaceBackground: View {
    let palette: SpacePalette

    var body: some View {
        gradient
    }

    private var gradient: some View {
        ZStack {
            // Arc's axis (#669): 45° from the top left, the last colour 0.76 of the way to the far corner.
            GeometryReader { g in SpaceBackgroundGradient.fill(palette: palette, size: g.size) }
            NoiseOverlay(amount: palette.noise, isDark: palette.isDark)
        }
        .ignoresSafeArea()
    }


}

/// The main window's background in AppKit: the paged space gradient (Core Animation) under the
/// theme's noise. It follows the window's focused space itself; a space switch used to rebuild a
/// SwiftUI background whenever the theme changed.
@MainActor
final class SpaceBackgroundView: NSView {
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let gradient: PagedGradientView
    private let noise = ThemeNoiseView()

    init(store: SidebarStore, ui: SidebarUIState) {
        self.store = store
        self.ui = ui
        gradient = PagedGradientView(store: store, ui: ui)
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(gradient)
        addSubview(noise)
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func observe() {
        let palette = withObservationTracking { store.focusedSpace(window: ui.windowID).theme.palette } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        noise.apply(palette)
    }

    override func layout() {
        super.layout()
        gradient.frame = bounds
        noise.frame = bounds
    }

}

extension ThemeNoiseView {
    func apply(_ palette: SpacePalette) { apply(noise: palette.noise, isDark: palette.isDark) }
}

/// SpaceBackground(palette:) in AppKit, for a view that shows one palette (the floating sidebar).
final class PaletteBackgroundView: NSView {
    var palette: SpacePalette { didSet { apply() } }
    private let gradient = CAGradientLayer()
    private let noise = ThemeNoiseView()

    init(palette: SpacePalette) {
        self.palette = palette
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(gradient)
        addSubview(noise)
        apply()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func apply() {
        let colors = SpaceBackgroundGradient.samples(palette)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = colors.map(\.cgColor)
        gradient.locations = colors.indices.map { NSNumber(value: Double($0) / Double(max(1, colors.count - 1))) }
        CATransaction.commit()
        noise.apply(palette)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        let axis = SpaceBackgroundGradient.layerAxis(bounds.size)
        gradient.startPoint = axis.start
        gradient.endPoint = axis.end
        CATransaction.commit()
        noise.frame = bounds
    }
}

/// The window tint while paging between spaces: the two neighbouring spaces' gradients mixed
/// colour by colour at the fractional page position (Dia blends its space tint with the paging
/// progress). A gradient layer set straight from the swipe, and sprung by Core Animation when it
/// settles: in SwiftUI it re-rendered and re-laid out the window's background on every frame.
@MainActor
final class PagedGradientView: NSView {
    private let store: SidebarStore
    private let ui: SidebarUIState
    private let gradient = CAGradientLayer()
    private var placed: (index: Int, ids: [UUID], swipe: CGFloat)?
    private var pendingVelocity = 0.0
    private static let samples = SpaceBackgroundGradient.sampleCount
    private static let settleKey = "settle"

    init(store: SidebarStore, ui: SidebarUIState) {
        self.store = store
        self.ui = ui
        super.init(frame: .zero)
        wantsLayer = true
        gradient.locations = (0..<Self.samples).map { NSNumber(value: Double($0) / Double(Self.samples - 1)) }
        layer?.addSublayer(gradient)
        ui.observeSpaceSwipe { [weak self] in self?.swipeChanged() }
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func observe() {
        withObservationTracking {
            _ = store.pagedSpaces(window: ui.windowID).map(\.theme)
            _ = store.focusedSpaceID(window: ui.windowID)
            _ = CraTuning.shared.gradientAlphaScale
            _ = SidebarGlassSetting.shared.isOn
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.placed = nil
                self?.observe()
            }
        }
        needsLayout = true
    }

    private func swipeChanged() {
        if ui.spaceSwipe == 0 { pendingVelocity = ui.spaceSettleVelocity }
        // Under the fingers the tint follows at once. A release has already switched the space, so its
        // settle starts now too, on the render server, before that switch's work holds the main thread (#1069).
        update()
        if ui.spaceSwipe == 0 { needsLayout = true }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        // Arc's axis across the whole window (#669).
        let axis = SpaceBackgroundGradient.layerAxis(bounds.size)
        gradient.startPoint = axis.start
        gradient.endPoint = axis.end
        CATransaction.commit()
        update()
    }

    private func update() {
        let spaces = store.pagedSpaces(window: ui.windowID)
        guard !spaces.isEmpty else { return }
        let ids = spaces.map(\.id)
        let index = ids.firstIndex(of: store.focusedSpaceID(window: ui.windowID)) ?? 0
        let palettes = spaces.map(\.theme.palette)
        let swipe = ui.spaceSwipe
        let target = Self.colors(palettes, at: Double(index) + Double(swipe))
        let moved = placed.map { $0.index != index || $0.swipe != 0 } ?? false
        let sameSpaces = placed?.ids == ids
        placed = (index, ids, swipe)
        if swipe == 0, moved, sameSpaces, let from = gradient.presentation()?.colors ?? gradient.colors {
            // The strip's spring, Arc's (LibrarySwipe.response, #613): on Dia's 0.4 s the tint trailed the sidebar.
            let spring = CASpringAnimation(perceptualDuration: LibrarySwipe.response, bounce: 0)
            spring.keyPath = "colors"
            spring.fromValue = from
            spring.toValue = target
            spring.initialVelocity = pendingVelocity
            spring.duration = spring.settlingDuration
            pendingVelocity = 0
            setColors(target)
            gradient.add(spring, forKey: Self.settleKey)
        } else {
            if swipe != 0 { gradient.removeAnimation(forKey: Self.settleKey) }
            setColors(target)
        }
    }

    /// `cra://debug?spaceGradient=<label>`: the layer's axis and colours, which run at Arc's 45° from
    /// the top left, the last colour 0.76 of the way to the far corner (#669).
    var debugReadout: String {
        let w = bounds.width, h = bounds.height
        let s = gradient.startPoint, e = gradient.endPoint
        // Where the layer puts the far corner and the top right / bottom left, as `SpaceGradient.position` does.
        func at(_ x: Double, _ y: Double) -> Double {
            let ex = e.x - s.x, ey = (1 - e.y) - (1 - s.y), n = ex * ex + ey * ey
            return n > 0 ? max(0, min(1, (x / w * ex + y / h * ey) / n)) : 0
        }
        return String(format: "size %dx%d start %.3f,%.3f end %.3f,%.3f topRight %.3f bottomLeft %.3f colours %d",
                      Int(w), Int(h), s.x, s.y, e.x, e.y, at(w, 0), at(0, h), gradient.colors?.count ?? 0)
    }

    private func setColors(_ colors: [CGColor]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = colors
        CATransaction.commit()
    }

    static func colors(_ palettes: [SpacePalette], at position: Double) -> [CGColor] {
        let last = max(0, palettes.count - 1)
        let p = min(max(position, 0), Double(last))
        let lo = Int(p.rounded(.down)), hi = min(last, lo + 1)
        let f = p - Double(lo)
        let a = SpaceBackgroundGradient.samples(palettes[lo]), b = SpaceBackgroundGradient.samples(palettes[hi])
        return zip(a, b).map { mix($0, $1, f).cgColor }
    }

    private static func mix(_ x: NSColor, _ y: NSColor, _ f: Double) -> NSColor {
        let x = x.usingColorSpace(.sRGB) ?? x, y = y.usingColorSpace(.sRGB) ?? y
        let g = CGFloat(f)
        return NSColor(srgbRed: x.redComponent + (y.redComponent - x.redComponent) * g,
                       green: x.greenComponent + (y.greenComponent - x.greenComponent) * g,
                       blue: x.blueComponent + (y.blueComponent - x.blueComponent) * g,
                       alpha: x.alphaComponent + (y.alphaComponent - x.alphaComponent) * g)
    }
}

/// Layout constants measured from Arc 1.168 at 2x (see docs).
enum CraMetrics {
    static let sidebarDefaultWidth: CGFloat = 328
    /// Arc's 40 pt row, 1 pt apart, with a 10 pt corner; Settings ▸ Tabs ▸ Tab height
    /// (Discussions #637, TabSize) closes them up.
    static var rowHeight: CGFloat { SidebarDensitySetting.current.rowHeight }
    static var rowSpacing: CGFloat { SidebarDensitySetting.current.rowSpacing }
    static var rowCorner: CGFloat { SidebarDensitySetting.current.rowCorner }
    /// A tab, folder, split or New Tab row's title: Arc's 14 pt, Settings ▸ Tabs ▸ Text size makes it smaller.
    static var titleSize: CGFloat { SidebarDensitySetting.current.textSize }
    static let favicon: CGFloat = 16
    /// A nested row's step in (Arc 1.171, measured at 1x: favicon 26 → 42, text 45 → 61; GitHub #139).
    static let indent: CGFloat = 16
    /// Arc 1.171 at 1x (GitHub #139): a row's fill starts 8 pt in from the sidebar's edge and its
    /// favicon 10 pt into the fill (18 pt in), the same on the right (fill ends 8 pt short).
    static let rowInset: CGFloat = 8
    static let rowLeading: CGFloat = 10
    static let contentInset: CGFloat = 10
    static let contentCornerRadius: CGFloat = 6
    static let toolbarHeight: CGFloat = 32
    /// Arc's developer-mode bar is taller (Arc 1.170 at 2x: 80 px against 64).
    static let developerToolbarHeight: CGFloat = 40
    /// Traffic lights, sidebar toggle and nav buttons share this centre line.
    static let titleRowCenter: CGFloat = 24
    static let titleAreaHeight: CGFloat = 44
    static let commandBarWidth: CGFloat = 766
    static let findBarSize = FindBarMetrics.size
    /// Gap between the find bar and the page's top and trailing edges.
    static let findBarInset: CGFloat = 10
}
