import SwiftUI

/// The picture bands at the top of Arc's Max and Links panes end in a wavy edge, a scallop every 17 pt.
struct SettingsScallopedBand: Shape {
    var wave: CGFloat = 4
    var period: CGFloat = 17
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let base = rect.maxY - wave
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: base))
        var x = rect.maxX
        while x > rect.minX {
            let next = max(x - period, rect.minX)
            p.addQuadCurve(to: CGPoint(x: next, y: base), control: CGPoint(x: (x + next) / 2, y: base + wave * 2))
            x = next
        }
        p.closeSubpath()
        return p
    }
}
