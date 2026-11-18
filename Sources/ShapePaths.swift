import AppKit

enum ShapePaths {
    /// Path for a box shape filling `r` (top-left coordinates). `poly` holds normalized points for .polygon.
    static func path(_ kind: ShapeKind, in r: CGRect, poly polyPts: [CGPoint] = []) -> CGPath {
        let p = CGMutablePath()
        func P(_ u: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: r.minX + u * r.width, y: r.minY + v * r.height) }
        func poly(_ pts: [(CGFloat, CGFloat)]) { p.addLines(between: pts.map { P($0.0, $0.1) }); p.closeSubpath() }
        func normalized(_ pts: [CGPoint]) -> [(CGFloat, CGFloat)] {
            let xs = pts.map(\.x), ys = pts.map(\.y)
            let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
            return pts.map { (($0.x - minX) / max(maxX - minX, 1e-6), ($0.y - minY) / max(maxY - minY, 1e-6)) }
        }
        func regular(_ n: Int, start: CGFloat) -> [(CGFloat, CGFloat)] {
            normalized((0..<n).map { i in
                let a = start + CGFloat(i) * 2 * .pi / CGFloat(n)
                return CGPoint(x: cos(a), y: sin(a))
            })
        }
        func star(_ n: Int, inner: CGFloat) -> [(CGFloat, CGFloat)] {
            normalized((0..<(2 * n)).map { i in
                let a = -CGFloat.pi / 2 + CGFloat(i) * .pi / CGFloat(n)
                let rad: CGFloat = i % 2 == 0 ? 1 : inner
                return CGPoint(x: cos(a) * rad, y: sin(a) * rad)
            })
        }
        let arrowRight: [(CGFloat, CGFloat)] = [(0, 0.25), (0.5, 0.25), (0.5, 0), (1, 0.5), (0.5, 1), (0.5, 0.75), (0, 0.75)]

        switch kind {
        case .line, .curve:
            p.move(to: P(0, 0)); p.addLine(to: P(1, 1))
        case .ellipse:
            p.addEllipse(in: r)
        case .rect:
            p.addRect(r)
        case .roundRect:
            let rad = min(min(r.width, r.height) / 2, max(3, min(r.width, r.height) * 0.16))
            p.addRoundedRect(in: r, cornerWidth: rad, cornerHeight: rad)
        case .polygon:
            if polyPts.count >= 2 { poly(polyPts.map { ($0.x, $0.y) }) } else { p.addRect(r) }
        case .triangle:
            poly([(0.5, 0), (1, 1), (0, 1)])
        case .rightTriangle:
            poly([(0, 0), (1, 1), (0, 1)])
        case .diamond:
            poly([(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)])
        case .pentagon:
            poly(regular(5, start: -.pi / 2))
        case .hexagon:
            poly(regular(6, start: 0))
        case .arrowRight:
            poly(arrowRight)
        case .arrowLeft:
            poly(arrowRight.map { (1 - $0.0, $0.1) })
        case .arrowUp:
            poly(arrowRight.map { ($0.1, 1 - $0.0) })
        case .arrowDown:
            poly(arrowRight.map { ($0.1, $0.0) })
        case .star4:
            poly(star(4, inner: 0.38))
        case .star5:
            poly(star(5, inner: 0.40))
        case .star6:
            poly(star(6, inner: 0.55))
        case .roundCallout:
            let body = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.75)
            let rad = min(min(body.width, body.height) / 2, max(3, min(body.width, body.height) * 0.2))
            let x0 = body.minX, x1 = body.maxX, y0 = body.minY, y1 = body.maxY
            p.move(to: CGPoint(x: x0 + rad, y: y0))
            p.addArc(tangent1End: CGPoint(x: x1, y: y0), tangent2End: CGPoint(x: x1, y: y1), radius: rad)
            p.addArc(tangent1End: CGPoint(x: x1, y: y1), tangent2End: CGPoint(x: x0, y: y1), radius: rad)
            p.addLine(to: CGPoint(x: r.minX + r.width * 0.42, y: y1))
            p.addLine(to: P(0.18, 1))
            p.addLine(to: CGPoint(x: r.minX + r.width * 0.22, y: y1))
            p.addArc(tangent1End: CGPoint(x: x0, y: y1), tangent2End: CGPoint(x: x0, y: y0), radius: rad)
            p.addArc(tangent1End: CGPoint(x: x0, y: y0), tangent2End: CGPoint(x: x1, y: y0), radius: rad)
            p.closeSubpath()
        case .ovalCallout:
            let body = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.8)
            let t = CGAffineTransform(translationX: body.midX, y: body.midY).scaledBy(x: body.width / 2, y: body.height / 2)
            let a1: CGFloat = 100 * .pi / 180, a2: CGFloat = 128 * .pi / 180
            p.addArc(center: .zero, radius: 1, startAngle: a2, endAngle: a1 + 2 * .pi, clockwise: false, transform: t)
            p.addLine(to: P(0.12, 1))
            p.closeSubpath()
        case .cloudCallout:
            let body = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.78)
            let cx = body.midX, cy = body.midY, rx = body.width / 2 * 0.86, ry = body.height / 2 * 0.80
            let n = 11
            let pts = (0..<n).map { i -> CGPoint in
                let a = -CGFloat.pi / 2 + CGFloat(i) * 2 * .pi / CGFloat(n)
                return CGPoint(x: cx + cos(a) * rx, y: cy + sin(a) * ry)
            }
            p.move(to: pts[0])
            for i in 0..<n {
                let a = pts[i], b = pts[(i + 1) % n]
                let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                let ctrl = CGPoint(x: mid.x + (mid.x - cx) * 0.36, y: mid.y + (mid.y - cy) * 0.36)
                p.addQuadCurve(to: b, control: ctrl)
            }
            p.closeSubpath()
            p.addEllipse(in: CGRect(x: r.minX + r.width * 0.16, y: r.minY + r.height * 0.80, width: r.width * 0.10, height: r.height * 0.09))
            p.addEllipse(in: CGRect(x: r.minX + r.width * 0.06, y: r.minY + r.height * 0.92, width: r.width * 0.06, height: r.height * 0.07))
        case .heart:
            p.move(to: P(0.5, 0.28))
            p.addCurve(to: P(0, 0.3), control1: P(0.5, 0.02), control2: P(0, 0))
            p.addCurve(to: P(0.5, 1), control1: P(0, 0.62), control2: P(0.36, 0.76))
            p.addCurve(to: P(1, 0.3), control1: P(0.64, 0.76), control2: P(1, 0.62))
            p.addCurve(to: P(0.5, 0.28), control1: P(1, 0), control2: P(0.5, 0.02))
            p.closeSubpath()
        case .lightning:
            poly([(0.36, 0), (0.62, 0.30), (0.52, 0.35), (0.82, 0.64), (0.72, 0.69), (1, 1), (0.47, 0.75),
                  (0.58, 0.70), (0.22, 0.47), (0.33, 0.42), (0, 0.14)])
        }
        return p
    }
}
