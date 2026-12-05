import AppKit
import Foundation
import UniformTypeIdentifiers
import WinSDK

@MainActor
private final class RoundTripDesktop: NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 500, height: 350),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let preview = NSImageView(frame: NSRect(x: 120, y: 100, width: 192, height: 128))

    private let fileIcon = NSImageView(frame: NSRect(x: 25, y: 110, width: 64, height: 64))

    func applicationDidFinishLaunching(_ notification: Notification) {
        let result = ImageRoundTripChecks.exercise()
        window.title = "Cra Core Graphics image round-trip"
        window.backgroundColor = .white
        preview.image = result.displayed
        preview.imageScaling = .scaleAxesIndependently
        window.contentView?.addSubview(preview)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var shellLookup = false
        do {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            shellLookup = try prepareIcons(in: scratch)
        } catch { print(error) }
        window.contentView?.addSubview(fileIcon)
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) {
            var lines = result.checks
            let samples = self.visiblePixels(in: self.preview)
            let visible = samples.count == 4 && ImageRoundTripChecks.isNear(samples[0], [255, 0, 0]) &&
                ImageRoundTripChecks.isNear(samples[1], [128, 128, 127]) &&
                ImageRoundTripChecks.isNear(samples[2], [188, 255, 188]) &&
                samples[3] == [255, 255, 255]
            lines.append((visible ? "PASS " : "FAIL ") + "the native image view displays the opaque, composited, and clear regions \(samples)")
            let iconColors = self.visiblePixels(in: self.fileIcon)
            let rendered = iconColors.count == 4 && iconColors.allSatisfy { $0[0] > 220 && $0[1] < 35 && $0[2] < 35 }
            lines.append((shellLookup && rendered ? "PASS " : "FAIL ") + "Explorer supplies the custom file icon, folder icon and missing-file type icon (\(shellLookup), \(iconColors))")
            try? FileManager.default.removeItem(at: scratch)
            let passed = result.passed && visible && shellLookup && rendered
            if passed { lines.append("PASS framework integration finished") }
            let text = lines.joined(separator: "\n") + "\n"
            print(text)
            if let i = CommandLine.arguments.firstIndex(of: "--result"), i + 1 < CommandLine.arguments.count {
                try? text.write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8)
            }
            self.window.close()
            exit(passed ? 0 : 1)
        }
    }

    private func prepareIcons(in scratch: URL) throws -> Bool {
        guard let context = CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        guard let image = context.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
        // One 48px PNG entry in a Windows ICO directory.
        var ico = Data([0, 0, 1, 0, 1, 0, 48, 48, 0, 0, 1, 0, 32, 0])
        withUnsafeBytes(of: UInt32(png.count).littleEndian) { ico.append(contentsOf: $0) }
        ico.append(contentsOf: [22, 0, 0, 0])
        ico.append(png)
        let url = scratch.appendingPathComponent("Cra Ω.ico")
        try ico.write(to: url)
        let workspace = NSWorkspace.shared
        fileIcon.image = workspace.icon(forFile: url.path)
        fileIcon.imageScaling = .scaleAxesIndependently
        func bytes(_ icon: NSImage) -> Data? {
            guard let image = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        }
        let html = bytes(workspace.icon(for: .html))
        return html != nil && bytes(workspace.icon(forFile: scratch.appendingPathComponent("missing.html").path)) == html &&
               bytes(workspace.icon(forFile: scratch.path)) != html && fileIcon.image?.size == CGSize(width: 32, height: 32)
    }

    private func visiblePixels(in view: NSImageView) -> [[Int]] {
        guard let host = window.nativeWindowHandle?.assumingMemoryBound(to: HWND__.self),
              host == GetForegroundWindow(), let dc = GetDC(host) else { return [] }
        defer { _ = ReleaseDC(host, dc) }
        let frame = view.convert(view.bounds, to: nil)
        let scale = window.backingScaleFactor
        func pixel(_ x: CGFloat, _ y: CGFloat) -> [Int] {
            let column = Int32(((frame.minX + frame.width * x) * scale).rounded())
            let row = Int32(((window.frame.height - frame.maxY + frame.height * y) * scale).rounded())
            let value = GetPixel(dc, column, row)
            return [Int(value & 255), Int((value >> 8) & 255), Int((value >> 16) & 255)]
        }
        return [pixel(0.23, 0.25), pixel(0.29, 0.72), pixel(0.76, 0.25), pixel(0.76, 0.75)]
    }
}

MainActor.assumeIsolated {
    let test = RoundTripDesktop()
    NSApplication.shared.delegate = test
    withExtendedLifetime(test) { NSApplication.shared.run() }
}
