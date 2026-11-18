// Draws the DoodleBoard app icon (palette + brush) into an .iconset folder.
import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: s / 1024, y: s / 1024)
    func col(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a) }

    // Background tile (macOS icon grid: 824pt tile inside 1024 canvas)
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: col(0, 0, 0, 0.35))
    c.addPath(tilePath); c.setFillColor(col(255, 255, 255)); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(tilePath); c.clip()
    let grad = CGGradient(colorsSpace: cs, colors: [col(120, 200, 255), col(40, 110, 220)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(grad, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // Canvas sheet
    c.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: col(0, 0, 0, 0.3))
    c.setFillColor(col(252, 252, 250))
    c.fill(CGRect(x: 190, y: 250, width: 560, height: 600).applying(CGAffineTransform(translationX: 0, y: 0)))
    c.restoreGState()

    // Palette (kidney shape with thumb hole)
    c.saveGState()
    c.translateBy(x: 470, y: 420)
    c.rotate(by: -0.25)
    let pal = CGMutablePath()
    pal.addEllipse(in: CGRect(x: -300, y: -210, width: 600, height: 420))
    let hole = CGPath(ellipseIn: CGRect(x: -215, y: -95, width: 95, height: 80), transform: nil)
    let notch = CGPath(ellipseIn: CGRect(x: -330, y: -40, width: 150, height: 130), transform: nil)
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 20, color: col(0, 0, 0, 0.35))
    c.addPath(pal); c.addPath(hole); c.addPath(notch)
    c.setFillColor(col(214, 164, 104))
    c.fillPath(using: .evenOdd)
    c.setShadow(offset: .zero, blur: 0, color: nil)
    // wood rim highlight
    c.addPath(pal); c.addPath(hole); c.addPath(notch)
    c.setLineWidth(10); c.setStrokeColor(col(170, 120, 70)); c.strokePath()
    // paint blobs
    let blobs: [(CGFloat, CGFloat, CGColor)] = [(-60, 120, col(235, 50, 50)), (90, 130, col(255, 200, 30)), (200, 50, col(60, 190, 80)),
                                               (190, -90, col(40, 120, 230)), (60, -140, col(150, 70, 200)), (-80, -140, col(30, 30, 30))]
    for (x, y, color) in blobs {
        c.setFillColor(color)
        c.fillEllipse(in: CGRect(x: x - 52, y: y - 45, width: 104, height: 90))
        c.setFillColor(col(255, 255, 255, 0.45))
        c.fillEllipse(in: CGRect(x: x - 30, y: y + 8, width: 34, height: 22))
    }
    c.restoreGState()

    // Brush (diagonal, upper right to lower left)
    c.saveGState()
    c.translateBy(x: 640, y: 560)
    c.rotate(by: -.pi / 4 + 0.05)
    c.setShadow(offset: CGSize(width: 6, height: -10), blur: 16, color: col(0, 0, 0, 0.4))
    // handle
    let handle = CGPath(roundedRect: CGRect(x: -34, y: 40, width: 68, height: 420), cornerWidth: 34, cornerHeight: 34, transform: nil)
    c.addPath(handle); c.setFillColor(col(200, 40, 50)); c.fillPath()
    c.setShadow(offset: .zero, blur: 0, color: nil)
    // ferrule
    c.setFillColor(col(200, 200, 210)); c.fill(CGRect(x: -38, y: -40, width: 76, height: 90))
    c.setFillColor(col(150, 150, 165)); c.fill(CGRect(x: -38, y: 0, width: 76, height: 10))
    // bristles
    let tip = CGMutablePath()
    tip.move(to: CGPoint(x: -36, y: -40))
    tip.addCurve(to: CGPoint(x: 0, y: -210), control1: CGPoint(x: -44, y: -120), control2: CGPoint(x: -14, y: -170))
    tip.addCurve(to: CGPoint(x: 36, y: -40), control1: CGPoint(x: 14, y: -170), control2: CGPoint(x: 44, y: -120))
    tip.closeSubpath()
    c.addPath(tip); c.setFillColor(col(40, 120, 230)); c.fillPath()
    c.restoreGState()

    let img = c.makeImage()!
    let rep = NSBitmapImageRep(cgImage: img)
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64), ("icon_128x128", 128),
                   ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1024)] {
    try! draw(px).write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}
print("icon written to \(outDir)")
