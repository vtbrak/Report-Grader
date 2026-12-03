// Draws the app icon and writes every size into the asset catalog.
// Run from the project folder:  swift Tools/make-app-icon.swift
import AppKit

let outputFolder = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "LabGrader/Assets.xcassets/AppIcon.appiconset")

func drawIcon(size: CGFloat) -> NSImage {
    NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
        let s = size / 1024
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

        // Rounded-square base with the standard macOS margin and a soft shadow.
        let base = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
        let basePath = CGPath(roundedRect: base, cornerWidth: 185 * s, cornerHeight: 185 * s, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 28 * s,
                      color: NSColor.black.withAlphaComponent(0.30).cgColor)
        ctx.addPath(basePath)
        ctx.setFillColor(NSColor(red: 0.13, green: 0.36, blue: 0.62, alpha: 1).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(basePath)
        ctx.clip()
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor(red: 0.20, green: 0.55, blue: 0.86, alpha: 1).cgColor,
            NSColor(red: 0.09, green: 0.27, blue: 0.55, alpha: 1).cgColor,
        ] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: base.maxY), end: CGPoint(x: 0, y: base.minY), options: [])
        ctx.restoreGState()

        // The report page, tilted slightly.
        ctx.saveGState()
        ctx.translateBy(x: 470 * s, y: 505 * s)
        ctx.rotate(by: -0.06)
        let page = CGRect(x: -215 * s, y: -300 * s, width: 430 * s, height: 580 * s)
        ctx.setShadow(offset: CGSize(width: 0, height: -8 * s), blur: 24 * s,
                      color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.addPath(CGPath(roundedRect: page, cornerWidth: 26 * s, cornerHeight: 26 * s, transform: nil))
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        // Lines of text, one of them highlighted.
        let lineColor = NSColor(white: 0.78, alpha: 1).cgColor
        let lineWidths: [CGFloat] = [330, 300, 340, 250, 320, 290, 180]
        for (i, width) in lineWidths.enumerated() {
            let y = page.maxY - (95 + CGFloat(i) * 62) * s
            if i == 3 {
                ctx.setFillColor(NSColor(red: 1.0, green: 0.84, blue: 0.25, alpha: 1).cgColor)
                ctx.fill(CGRect(x: page.minX + 38 * s, y: y - 16 * s, width: 300 * s, height: 46 * s))
            }
            ctx.setFillColor(lineColor)
            ctx.addPath(CGPath(roundedRect: CGRect(x: page.minX + 48 * s, y: y, width: width * s, height: 14 * s),
                               cornerWidth: 7 * s, cornerHeight: 7 * s, transform: nil))
            ctx.fillPath()
        }
        ctx.restoreGState()

        // A comment bubble beside the highlighted line, joined by a short line.
        ctx.saveGState()
        ctx.setStrokeColor(NSColor(red: 1.0, green: 0.84, blue: 0.25, alpha: 1).cgColor)
        ctx.setLineWidth(10 * s)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 590 * s, y: 516 * s))
        ctx.addLine(to: CGPoint(x: 668 * s, y: 516 * s))
        ctx.strokePath()

        let bubble = CGRect(x: 640 * s, y: 416 * s, width: 250 * s, height: 200 * s)
        ctx.setShadow(offset: CGSize(width: 0, height: -6 * s), blur: 18 * s,
                      color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.addPath(CGPath(roundedRect: bubble, cornerWidth: 44 * s, cornerHeight: 44 * s, transform: nil))
        ctx.setFillColor(NSColor(red: 1.0, green: 0.80, blue: 0.18, alpha: 1).cgColor)
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        // Check mark in the bubble.
        ctx.setStrokeColor(NSColor(red: 0.10, green: 0.25, blue: 0.48, alpha: 1).cgColor)
        ctx.setLineWidth(28 * s)
        ctx.setLineJoin(.round)
        ctx.move(to: CGPoint(x: 705 * s, y: 518 * s))
        ctx.addLine(to: CGPoint(x: 752 * s, y: 471 * s))
        ctx.addLine(to: CGPoint(x: 830 * s, y: 561 * s))
        ctx.strokePath()
        ctx.restoreGState()
        return true
    }
}

func writePNG(_ image: NSImage, pixels: Int, to url: URL) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try writePNG(drawIcon(size: CGFloat(pixels)), pixels: pixels, to: outputFolder.appending(path: name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: outputFolder.appending(path: "Contents.json"))
print("Wrote \(images.count) icon sizes to \(outputFolder.path)")
