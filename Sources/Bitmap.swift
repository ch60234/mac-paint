import AppKit

/// An RGBA8 pixel buffer with a CGContext whose user space has a top-left origin.
final class Bitmap {
    private(set) var width: Int
    private(set) var height: Int
    private(set) var pixels: UnsafeMutablePointer<UInt32>
    private(set) var ctx: CGContext

    var size: CGSize { CGSize(width: width, height: height) }
    var bounds: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }
    var count: Int { width * height }

    init(width: Int, height: Int, fill: UInt32) {
        self.width = max(1, width); self.height = max(1, height)
        pixels = .allocate(capacity: self.width * self.height)
        pixels.initialize(repeating: fill, count: self.width * self.height)
        ctx = Bitmap.makeContext(pixels, self.width, self.height)
    }

    /// Creates a bitmap from an image; `background` nil keeps alpha (transparent background).
    convenience init(image: CGImage, background: UInt32? = packPixel(255, 255, 255)) {
        self.init(width: image.width, height: image.height, fill: background ?? 0)
        ctx.saveGState()
        if background == nil { ctx.setBlendMode(.copy) }
        drawImage(image, in: bounds)
        ctx.restoreGState()
    }

    deinit { pixels.deallocate() }

    private static func makeContext(_ p: UnsafeMutablePointer<UInt32>, _ w: Int, _ h: Int) -> CGContext {
        let c = CGContext(data: p, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: sRGBSpace,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
        c.translateBy(x: 0, y: CGFloat(h))
        c.scaleBy(x: 1, y: -1)
        c.interpolationQuality = .high
        return c
    }

    /// Independent copy of the pixels as an image (safe for undo snapshots).
    func snapshot() -> CGImage {
        let data = Data(bytes: pixels, count: count * 4) as CFData
        return Bitmap.image(from: CGDataProvider(data: data)!, width, height)
    }

    /// Zero-copy image over the live buffer. Only valid until the next mutation; use for immediate drawing.
    func liveImage() -> CGImage {
        let provider = CGDataProvider(dataInfo: nil, data: pixels, size: count * 4) { _, _, _ in }!
        return Bitmap.image(from: provider, width, height)
    }

    private static func image(from provider: CGDataProvider, _ w: Int, _ h: Int) -> CGImage {
        CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: sRGBSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    /// Replace contents (and size) with an image.
    func replace(with image: CGImage) {
        if image.width != width || image.height != height {
            pixels.deallocate()
            width = image.width; height = image.height
            pixels = .allocate(capacity: width * height)
            pixels.initialize(repeating: 0, count: count)
            ctx = Bitmap.makeContext(pixels, width, height)
        }
        ctx.saveGState()
        ctx.setBlendMode(.copy)
        drawImage(image, in: bounds)
        ctx.restoreGState()
    }

    func copyPixels(from other: UnsafePointer<UInt32>) { pixels.update(from: other, count: count) }

    /// Draws an image upright into a top-left-origin rect.
    func drawImage(_ img: CGImage, in r: CGRect) {
        Bitmap.drawUpright(img, in: r, ctx: ctx)
    }

    static func drawUpright(_ img: CGImage, in r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: r.minY + r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: r)
        ctx.restoreGState()
    }

    // MARK: Pixel access

    @inline(__always) func contains(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height }
    @inline(__always) func get(_ x: Int, _ y: Int) -> UInt32 { pixels[y * width + x] }
    @inline(__always) func set(_ x: Int, _ y: Int, _ v: UInt32) { if contains(x, y) { pixels[y * width + x] = v } }

    func fillSquare(cx: Int, cy: Int, size: Int, color: UInt32) {
        let o = (size - 1) / 2
        for y in (cy - o)..<(cy - o + size) where y >= 0 && y < height {
            for x in (cx - o)..<(cx - o + size) where x >= 0 && x < width { pixels[y * width + x] = color }
        }
    }

    func replaceInSquare(cx: Int, cy: Int, size: Int, from: UInt32, to: UInt32) {
        let o = (size - 1) / 2
        for y in (cy - o)..<(cy - o + size) where y >= 0 && y < height {
            for x in (cx - o)..<(cx - o + size) where x >= 0 && x < width && pixels[y * width + x] == from {
                pixels[y * width + x] = to
            }
        }
    }

    /// Bresenham line of squares.
    func plotLine(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ body: (Int, Int) -> Void) {
        var x = x0, y = y0
        let dx = abs(x1 - x0), dy = -abs(y1 - y0)
        let sx = x0 < x1 ? 1 : -1, sy = y0 < y1 ? 1 : -1
        var err = dx + dy
        while true {
            body(x, y)
            if x == x1 && y == y1 { break }
            let e2 = 2 * err
            if e2 >= dy { err += dy; x += sx }
            if e2 <= dx { err += dx; y += sy }
        }
    }

    /// Scanline flood fill with zero tolerance. Returns false when nothing changed.
    @discardableResult
    func floodFill(x: Int, y: Int, color: UInt32) -> Bool {
        guard contains(x, y) else { return false }
        let w = width, h = height, p = pixels
        let target = p[y * w + x]
        if target == color { return false }
        var stack = [(x, y)]
        while let (sx, sy) = stack.popLast() {
            var x1 = sx
            let row = sy * w
            if p[row + x1] != target { continue }
            while x1 > 0 && p[row + x1 - 1] == target { x1 -= 1 }
            var above = false, below = false
            while x1 < w && p[row + x1] == target {
                p[row + x1] = color
                if sy > 0 {
                    let t = p[row - w + x1] == target
                    if t && !above { stack.append((x1, sy - 1)); above = true } else if !t { above = false }
                }
                if sy < h - 1 {
                    let t = p[row + w + x1] == target
                    if t && !below { stack.append((x1, sy + 1)); below = true } else if !t { below = false }
                }
                x1 += 1
            }
        }
        return true
    }

    // MARK: Transforms (return new bitmaps)

    func rotated90(clockwise: Bool) -> Bitmap {
        let out = Bitmap(width: height, height: width, fill: 0)
        let w = width, h = height, nw = out.width
        for y in 0..<h {
            for x in 0..<w {
                let v = pixels[y * w + x]
                if clockwise { out.pixels[x * nw + (h - 1 - y)] = v } else { out.pixels[(w - 1 - x) * nw + y] = v }
            }
        }
        return out
    }

    func rotated180() -> Bitmap {
        let out = Bitmap(width: width, height: height, fill: 0)
        let n = count
        for i in 0..<n { out.pixels[n - 1 - i] = pixels[i] }
        return out
    }

    func flipped(horizontal: Bool) -> Bitmap {
        let out = Bitmap(width: width, height: height, fill: 0)
        let w = width, h = height
        for y in 0..<h {
            for x in 0..<w {
                let v = pixels[y * w + x]
                if horizontal { out.pixels[y * w + (w - 1 - x)] = v } else { out.pixels[(h - 1 - y) * w + x] = v }
            }
        }
        return out
    }

    /// Resize by (sx, sy) then skew by angles (degrees). Background fill for exposed areas.
    func resizedSkewed(sx: CGFloat, sy: CGFloat, skewX: CGFloat, skewY: CGFloat, fill: UInt32) -> Bitmap {
        let tx = tan(skewX * .pi / 180), ty = tan(skewY * .pi / 180)
        // top-left coords: scale, then x' = x + tx*y, then y' = y + ty*x'
        var t = CGAffineTransform(scaleX: sx, y: sy)
        t = t.concatenating(CGAffineTransform(a: 1, b: 0, c: tx, d: 1, tx: 0, ty: 0))
        t = t.concatenating(CGAffineTransform(a: 1, b: ty, c: 0, d: 1, tx: 0, ty: 0))
        let box = bounds.applying(t)
        let nw = max(1, Int(box.width.rounded())), nh = max(1, Int(box.height.rounded()))
        let out = Bitmap(width: nw, height: nh, fill: fill)
        let c = out.ctx
        c.saveGState()
        c.translateBy(x: -box.minX, y: -box.minY)
        c.concatenate(t)
        c.interpolationQuality = (skewX == 0 && skewY == 0 && sx >= 1 && sy >= 1 && sx == sx.rounded() && sy == sy.rounded()) ? .none : .high
        if fill == 0 { c.setBlendMode(.copy) }
        out.drawImage(snapshot(), in: bounds)
        c.restoreGState()
        return out
    }

    /// Pixels equal to `key` become fully transparent.
    func keyOut(_ key: UInt32) {
        for i in 0..<count where pixels[i] == key { pixels[i] = 0 }
    }

    /// Composite onto an opaque background colour.
    func flatten(onto bg: UInt32) -> Bitmap {
        let out = Bitmap(width: width, height: height, fill: bg)
        out.drawImage(snapshot(), in: bounds)
        return out
    }
}

extension CGImage {
    /// Opaque RGB copy (for formats without alpha).
    func opaqueCopy(background: CGColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)) -> CGImage {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGBSpace,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(background)
        c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        c.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        return c.makeImage()!
    }
}
