import AppKit

@inline(__always) func hash01(_ x: Int, _ y: Int, _ s: UInt64) -> Double {
    var h = UInt64(bitPattern: Int64(x)) &* 0x9E37_79B9_7F4A_7C15
    h ^= UInt64(bitPattern: Int64(y)) &* 0xC2B2_AE3D_27D4_EB4F
    h ^= s
    h ^= h >> 33; h &*= 0xff51_afd7_ed55_8ccd
    h ^= h >> 33; h &*= 0xc4ce_b9fe_1a85_ec53
    h ^= h >> 33
    return Double(h >> 11) / Double(UInt64(1) << 53)
}

/// A brush stroke: stamps write a coverage mask (max-combined, so a single stroke never
/// self-accumulates) which is composited over a copy of the canvas taken at stroke start.
final class BrushStroke {
    let kind: BrushKind
    let size: CGFloat
    let w: Int, h: Int
    private let cr: Double, cg: Double, cb: Double
    private let base: UnsafeMutablePointer<UInt32>
    private let mask: UnsafeMutablePointer<UInt8>
    private var dirty: (Int, Int, Int, Int)? // minX, minY, maxX, maxY inclusive
    private(set) var last: CGPoint
    private let seed = UInt64.random(in: 0...UInt64.max)
    private var dir = CGPoint(x: 1, y: 0)
    private var travelled: CGFloat = 0

    init(bitmap: Bitmap, kind: BrushKind, size: CGFloat, color: UInt32, at p: CGPoint) {
        self.kind = kind; self.size = size
        w = bitmap.width; h = bitmap.height
        cr = Double(color & 0xff); cg = Double(color >> 8 & 0xff); cb = Double(color >> 16 & 0xff)
        base = .allocate(capacity: w * h)
        base.update(from: bitmap.pixels, count: w * h)
        mask = .allocate(capacity: w * h)
        mask.initialize(repeating: 0, count: w * h)
        last = p
        stamp(p)
    }

    deinit { base.deallocate(); mask.deallocate() }

    var spacing: CGFloat {
        switch kind {
        case .calligraphy1, .calligraphy2: return 0.4
        case .airbrush: return max(2, size * 0.25)
        case .naturalPencil: return 0.5
        default: return max(0.5, size * 0.15)
        }
    }

    func move(to p: CGPoint) {
        let dx = p.x - last.x, dy = p.y - last.y
        let dist = hypot(dx, dy)
        guard dist > 0 else { return }
        dir = CGPoint(x: dx / dist, y: dy / dist)
        let step = spacing
        var t = step - travelled
        while t <= dist {
            stamp(CGPoint(x: last.x + dx * t / dist, y: last.y + dy * t / dist))
            t += step
        }
        travelled = dist - (t - step)
        last = p
    }

    /// Airbrush timer tick at the current position.
    func spray() { if kind == .airbrush { sprayDots(at: last, count: Int(size * size * 0.06) + 4) } }

    @inline(__always) private func put(_ x: Int, _ y: Int, _ v: Double) {
        guard x >= 0, y >= 0, x < w, y < h, v > 0 else { return }
        let m = UInt8(min(255, v * 255))
        let i = y * w + x
        if m > mask[i] { mask[i] = m }
    }

    private func grow(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) {
        let a = max(0, x0), b = max(0, y0), c = min(w - 1, x1), d = min(h - 1, y1)
        guard a <= c, b <= d else { return }
        if let r = dirty { dirty = (min(r.0, a), min(r.1, b), max(r.2, c), max(r.3, d)) } else { dirty = (a, b, c, d) }
    }

    private func sprayDots(at p: CGPoint, count: Int) {
        let r = size / 2
        for _ in 0..<count {
            let a = Double.random(in: 0..<(2 * .pi)), d = sqrt(Double.random(in: 0...1)) * Double(r)
            let x = Int(floor(Double(p.x) + cos(a) * d)), y = Int(floor(Double(p.y) + sin(a) * d))
            put(x, y, 1)
        }
        grow(Int(p.x - r) - 1, Int(p.y - r) - 1, Int(p.x + r) + 1, Int(p.y + r) + 1)
    }

    private func stamp(_ c: CGPoint) {
        let s = Double(size)
        let cx = Double(c.x), cy = Double(c.y)
        switch kind {
        case .airbrush:
            sprayDots(at: c, count: Int(size * 0.8) + 2)
            return
        case .calligraphy1, .calligraphy2:
            // Flat nib at 45°; distance from pixel centre to the nib segment.
            let k = s * 0.7
            let ux = 0.7071, uy = kind == .calligraphy1 ? -0.7071 : 0.7071
            let ext = Int(ceil(k)) + 2
            for y in (Int(cy) - ext)...(Int(cy) + ext) {
                for x in (Int(cx) - ext)...(Int(cx) + ext) {
                    let px = Double(x) + 0.5 - cx, py = Double(y) + 0.5 - cy
                    let t = max(-k, min(k, px * ux + py * uy))
                    let d = hypot(px - t * ux, py - t * uy)
                    put(x, y, min(1, max(0, 1.25 - d)))
                }
            }
            grow(Int(cx) - ext, Int(cy) - ext, Int(cx) + ext, Int(cy) + ext)
            return
        default: break
        }

        let r: Double
        switch kind {
        case .naturalPencil: r = max(0.8, s / 4)
        case .marker: r = s * 0.75
        case .watercolor: r = s * 0.9
        case .oil, .crayon: r = s / 2 + 1
        default: r = s / 2
        }
        let ext = Int(ceil(r)) + 1
        let nx = -Double(dir.y), ny = Double(dir.x) // perpendicular to motion (oil streaks)
        for y in (Int(floor(cy)) - ext)...(Int(floor(cy)) + ext) {
            for x in (Int(floor(cx)) - ext)...(Int(floor(cx)) + ext) {
                let px = Double(x) + 0.5 - cx, py = Double(y) + 0.5 - cy
                let v: Double
                switch kind {
                case .marker:
                    let d = max(abs(px), abs(py))
                    v = 0.55 * min(1, max(0, r + 0.5 - d))
                default:
                    let d = hypot(px, py)
                    let disc = min(1, max(0, r + 0.5 - d))
                    if disc <= 0 { continue }
                    switch kind {
                    case .oil:
                        let perp = Int(floor((px * nx + py * ny) / 1.6 + 100))
                        let streak = 0.45 + 0.55 * hash01(perp, 7, seed)
                        let grain = 0.85 + 0.15 * hash01(x, y, seed)
                        v = disc * streak * grain
                    case .crayon:
                        let g = hash01(x, y, 0x5eed)
                        v = disc * (g > 0.42 ? 1 : g * 0.5)
                    case .naturalPencil:
                        let g = hash01(x, y, 0x9e1c)
                        v = disc * (g > 0.3 ? 0.78 : 0.3)
                    case .watercolor:
                        let q = d / r
                        let edge = q > 0.75 ? 0.12 * (q - 0.75) / 0.25 : 0
                        let n = hash01(x >> 1, y >> 1, seed) * 0.08
                        v = disc * min(1, 0.26 + edge + n) * (q > 1 ? 0.5 : 1)
                    default:
                        v = disc
                    }
                }
                put(x, y, v)
            }
        }
        grow(Int(floor(cx)) - ext, Int(floor(cy)) - ext, Int(floor(cx)) + ext, Int(floor(cy)) + ext)
    }

    /// Writes the dirty region into the bitmap. Returns the updated rect.
    @discardableResult
    func composite(into bmp: Bitmap) -> CGRect? {
        guard let (x0, y0, x1, y1) = dirty else { return nil }
        dirty = nil
        let out = bmp.pixels
        for y in y0...y1 {
            let row = y * w
            for x in x0...x1 {
                let i = row + x
                let m = mask[i]
                let b = base[i]
                if m == 0 { out[i] = b; continue }
                if m == 255 { out[i] = packPixel(UInt8(cr), UInt8(cg), UInt8(cb)); continue }
                let a = Double(m) / 255
                let br = Double(b & 0xff), bg = Double(b >> 8 & 0xff), bb = Double(b >> 16 & 0xff)
                out[i] = packPixel(UInt8(br + (cr - br) * a + 0.5), UInt8(bg + (cg - bg) * a + 0.5), UInt8(bb + (cb - bb) * a + 0.5))
            }
        }
        return CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }
}
