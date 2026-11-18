import AppKit

enum Icons {
    static func symbol(_ name: String, size: CGFloat = 16, weight: NSFont.Weight = .regular) -> NSImage {
        let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            ?? NSImage(systemSymbolName: "questionmark", accessibilityDescription: nil)!
        img.isTemplate = true
        return img
    }

    /// Outline icon for a shape kind.
    static func shape(_ k: ShapeKind, size: CGFloat = 18) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { r in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.setStrokeColor(NSColor.black.cgColor)
            c.setLineWidth(1.2)
            c.setLineJoin(.round)
            let box = r.insetBy(dx: 2, dy: 2)
            switch k {
            case .line:
                c.move(to: CGPoint(x: box.minX, y: box.maxY)); c.addLine(to: CGPoint(x: box.maxX, y: box.minY))
            case .curve:
                c.move(to: CGPoint(x: box.minX, y: box.maxY))
                c.addCurve(to: CGPoint(x: box.maxX, y: box.minY), control1: CGPoint(x: box.minX + 2, y: box.minY - 4), control2: CGPoint(x: box.maxX - 2, y: box.maxY + 4))
            case .polygon:
                c.addLines(between: [CGPoint(x: box.minX + 3, y: box.minY), CGPoint(x: box.maxX, y: box.minY + 4), CGPoint(x: box.maxX - 3, y: box.maxY),
                                     CGPoint(x: box.minX, y: box.maxY - 2), CGPoint(x: box.minX + 1, y: box.midY)])
                c.closePath()
            default:
                c.addPath(ShapePaths.path(k, in: box))
            }
            c.strokePath()
            return true
        }
        img.isTemplate = true
        return img
    }

    /// Preview of a brush drawn with the real brush engine.
    static func brushPreview(_ k: BrushKind) -> NSImage {
        let w = 64, h = 22
        let b = Bitmap(width: w, height: h, fill: packPixel(255, 255, 255, 0))
        // Draw on white so the engine composites correctly, then key white out for a template-like look.
        let white = packPixel(255, 255, 255)
        for i in 0..<b.count { b.pixels[i] = white }
        let size: CGFloat = k == .airbrush ? 12 : 5
        let s = BrushStroke(bitmap: b, kind: k, size: size, color: packPixel(0, 0, 0), at: CGPoint(x: 5, y: 15))
        for i in 1...54 {
            let x = 5 + CGFloat(i)
            let y = 11 + sin(CGFloat(i) / 54 * .pi * 2) * 5
            s.move(to: CGPoint(x: x, y: y))
            if k == .airbrush && i % 3 == 0 { s.spray() }
        }
        s.composite(into: b)
        let img = NSImage(cgImage: b.snapshot(), size: NSSize(width: w, height: h))
        return img
    }

    static func sizePreview(_ px: Int, width: CGFloat = 60) -> NSImage {
        let h = CGFloat(max(px, 1) + 6)
        let img = NSImage(size: NSSize(width: width, height: h), flipped: true) { r in
            NSColor.black.setFill()
            NSRect(x: 2, y: (r.height - CGFloat(px)) / 2, width: r.width - 4, height: CGFloat(px)).fill()
            return true
        }
        img.isTemplate = true
        return img
    }
}

enum Cursors {
    private static var cache: [String: NSCursor] = [:]

    static func make(_ symbol: String, hotspot: CGPoint, size: CGFloat = 18) -> NSCursor {
        if let c = cache[symbol] { return c }
        let sym = Icons.symbol(symbol, size: size - 4, weight: .medium)
        let dim = size + 4
        let img = NSImage(size: NSSize(width: dim, height: dim), flipped: false) { r in
            let symR = NSRect(x: (dim - sym.size.width) / 2, y: (dim - sym.size.height) / 2, width: sym.size.width, height: sym.size.height)
            func tinted(_ color: NSColor) -> NSImage {
                let t = NSImage(size: sym.size, flipped: false) { rr in
                    sym.draw(in: rr); color.set(); rr.fill(using: .sourceAtop); return true
                }
                return t
            }
            let white = tinted(.white), black = tinted(.black)
            for dx in [-1.2, 0, 1.2] { for dy in [-1.2, 0, 1.2] { white.draw(in: symR.offsetBy(dx: dx, dy: dy)) } }
            black.draw(in: symR)
            _ = r
            return true
        }
        let c = NSCursor(image: img, hotSpot: NSPoint(x: hotspot.x * dim, y: hotspot.y * dim))
        cache[symbol] = c
        return c
    }

    static func forTool(_ t: Tool) -> NSCursor {
        switch t {
        case .pencil: return make("pencil", hotspot: CGPoint(x: 0.2, y: 0.8))
        case .brush: return make("paintbrush.pointed", hotspot: CGPoint(x: 0.2, y: 0.8))
        case .fill: return make("drop.fill", hotspot: CGPoint(x: 0.5, y: 0.82))
        case .picker: return make("eyedropper", hotspot: CGPoint(x: 0.2, y: 0.8))
        case .magnifier: return make("magnifyingglass", hotspot: CGPoint(x: 0.42, y: 0.42))
        case .text: return .iBeam
        default: return .crosshair
        }
    }

    static func resize(_ handle: Int) -> NSCursor {
        switch handle {
        case 1, 5: return .resizeUpDown
        case 3, 7: return .resizeLeftRight
        case 0, 4: return NSCursor.frameResize(position: .topLeft, directions: .all)
        default: return NSCursor.frameResize(position: .topRight, directions: .all)
        }
    }
}
