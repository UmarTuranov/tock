// Draws the app icon: a week dial with five marks, the fifth one (Friday) lit.
// Usage: swiftc scripts/make-icon.swift -o build/make-icon && build/make-icon <folder.iconset>
import AppKit

func gray(_ w: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: w, green: w, blue: w, alpha: a) }
let amber = CGColor(srgbRed: 1.0, green: 0.69, blue: 0.26, alpha: 1)

func draw(_ g: CGContext, pixels: CGFloat) {
    // All measures are on Apple's 1024 icon grid.
    g.scaleBy(x: pixels / 1024, y: pixels / 1024)
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)

    g.saveGState()
    // Shadow offsets ignore the transform, so they are scaled by hand.
    g.setShadow(offset: CGSize(width: 0, height: -12 * pixels / 1024), blur: 28 * pixels / 1024, color: gray(0, 0.35))
    g.addPath(shape); g.setFillColor(gray(0.12)); g.fillPath()
    g.restoreGState()

    g.saveGState()
    g.addPath(shape); g.clip()
    let fill = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                          colors: [gray(0.19), gray(0.085)] as CFArray, locations: [0, 1])!
    g.drawLinearGradient(fill, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // The notch the island grows from.
    let notch = CGRect(x: 342, y: 836, width: 340, height: 160)
    g.addPath(CGPath(roundedRect: notch, cornerWidth: 44, cornerHeight: 44, transform: nil))
    g.setFillColor(gray(0)); g.fillPath()
    g.restoreGState()

    g.addPath(CGPath(roundedRect: tile.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 184.5, cornerHeight: 184.5, transform: nil))
    g.setStrokeColor(gray(1, 0.10)); g.setLineWidth(3); g.strokePath()

    let center = CGPoint(x: 512, y: 468)
    // Clockwise from 12 o'clock, in degrees.
    func angle(_ clockwise: CGFloat) -> CGFloat { (90 - clockwise) * .pi / 180 }
    g.setLineCap(.round)
    g.setLineWidth(76)
    // Half of the visible gap plus the round cap, so caps never touch.
    let trim: CGFloat = 13.5
    for day in 0..<5 {
        let from = CGFloat(day) * 72 + trim, to = CGFloat(day + 1) * 72 - trim
        g.addArc(center: center, radius: 250, startAngle: angle(from), endAngle: angle(to), clockwise: true)
        g.setStrokeColor(day == 4 ? amber : gray(1, 0.32))
        g.strokePath()
    }

    // The hand points at Friday.
    let a = angle(4 * 72 + 36)
    g.setStrokeColor(gray(0.95)); g.setLineWidth(42)
    g.move(to: center)
    g.addLine(to: CGPoint(x: center.x + cos(a) * 160, y: center.y + sin(a) * 160))
    g.strokePath()
    g.setFillColor(amber); g.fillEllipse(in: CGRect(x: center.x - 44, y: center.y - 44, width: 88, height: 88))
    g.setFillColor(gray(0.12)); g.fillEllipse(in: CGRect(x: center.x - 16, y: center.y - 16, width: 32, height: 32))
}

@main
enum MakeIcon {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = points * scale
                let g = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                draw(g, pixels: CGFloat(pixels))
                let png = NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .png, properties: [:])!
                let suffix = scale == 2 ? "@2x" : ""
                try png.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
            }
        }
    }
}
