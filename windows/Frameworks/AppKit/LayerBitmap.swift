import Foundation
@_spi(WindowsDrawing) import CoreGraphics

public enum CALayerContentsGravity { case resize, resizeAspect, resizeAspectFill, center }

/// Bitmap geometry adapted from Microsoft's WinObjC LayerCoordinator.
/// Copyright (c) 2015 Microsoft Corporation. MIT license in resources/licenses/WinObjC.txt.
/// https://github.com/microsoft/WinObjC/blob/94f6b5bfdc09d945e30607b56124b6f94a5b9d7b/Frameworks/UIKit/StarboardXaml/LayerCoordinator.cpp
struct LayerBitmap {
    private struct Tile {
        let column: Int
        let row: Int
        let image: CGImage
    }

    let image: CGImage
    private let columns: [Int]
    private let rows: [Int]
    private let tiles: [Tile]

    init?(_ contents: Any?, center: CGRect) {
        guard let image = (contents as? CGImage) ?? (contents as? NSImage)?.windowsBitmap,
              image.width > 0, image.height > 0, image.width <= 16_777_216 / image.height,
              image.windowsBGRA.count == image.width * image.height * 4 else { return nil }
        self.image = image
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let clipped = [center.origin.x, center.origin.y, center.width, center.height].allSatisfy(\.isFinite)
            ? center.intersection(unit) : unit
        guard !clipped.isEmpty, !clipped.isInfinite, clipped != unit else {
            columns = []; rows = []; tiles = []
            return
        }
        let columns = Self.sourceEdges(start: clipped.minX, stop: clipped.maxX, pixels: image.width)
        let rows = Self.sourceEdges(start: clipped.minY, stop: clipped.maxY, pixels: image.height)
        self.columns = columns
        self.rows = rows
        var tiles: [Tile] = []
        for row in 0..<3 {
            for column in 0..<3 {
                let width = columns[column + 1] - columns[column]
                let height = rows[row + 1] - rows[row]
                guard width > 0, height > 0 else { continue }
                var pixels = Data(capacity: width * height * 4)
                for y in rows[row]..<rows[row + 1] {
                    let start = (y * image.width + columns[column]) * 4
                    let index = image.windowsBGRA.startIndex + start
                    pixels.append(contentsOf: image.windowsBGRA[index..<(index + width * 4)])
                }
                tiles.append(Tile(column: column, row: row,
                                  image: CGImage(width: width, height: height, alphaInfo: image.alphaInfo, windowsBGRA: pixels)))
            }
        }
        self.tiles = tiles
    }

    private static func sourceEdges(start: CGFloat, stop: CGFloat, pixels: Int) -> [Int] {
        // The original PaneCardView intentionally stretches a one-point center.
        // A software nine-slice can retain both caps without XAML NineGrid's thirds limit.
        let left = min(pixels - 1, Int((start * CGFloat(pixels)).rounded()))
        let right = max(left + 1, Int((stop * CGFloat(pixels)).rounded()))
        return [0, left, right, pixels]
    }

    func draw(in bounds: CGRect, scale: CGFloat, gravity: CALayerContentsGravity, context: CGContext) {
        guard !bounds.isEmpty, scale.isFinite, scale > 0 else { return }
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
        let destination: CGRect
        if gravity == .resize {
            destination = bounds
        } else {
            let width = bounds.width / size.width
            let height = bounds.height / size.height
            let factor: CGFloat
            switch gravity {
            case .resizeAspect: factor = min(width, height)
            case .resizeAspectFill: factor = max(width, height)
            default: factor = 1
            }
            let placed = CGSize(width: size.width * factor, height: size.height * factor)
            destination = CGRect(x: bounds.midX - placed.width / 2, y: bounds.midY - placed.height / 2,
                                 width: placed.width, height: placed.height)
        }

        guard !tiles.isEmpty else {
            context.drawWindowsBGRA(image.windowsBGRA, width: image.width, height: image.height, in: destination)
            return
        }
        let x = Self.destinationEdges(columns, extent: destination.width, scale: scale)
        let y = Self.destinationEdges(rows, extent: destination.height, scale: scale)
        for tile in tiles {
            let column = tile.column
            let row = tile.row
            let rect = CGRect(x: destination.minX + x[column], y: destination.maxY - y[row + 1],
                              width: x[column + 1] - x[column], height: y[row + 1] - y[row])
            context.drawWindowsBGRA(tile.image.windowsBGRA, width: tile.image.width, height: tile.image.height, in: rect)
        }
    }

    private static func destinationEdges(_ edges: [Int], extent: CGFloat, scale: CGFloat) -> [CGFloat] {
        let left = CGFloat(edges[1]) / scale
        let right = CGFloat(edges[3] - edges[2]) / scale
        let caps = left + right
        let squeeze = caps > extent ? extent / caps : 1
        let start = left * squeeze
        return [0, start, max(start, extent - right * squeeze), extent]
    }
}
