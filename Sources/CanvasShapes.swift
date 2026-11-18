import AppKit

extension CanvasView {
    private func centre(_ p: CGPoint) -> CGPoint { CGPoint(x: floor(p.x) + 0.5, y: floor(p.y) + 0.5) }

    private func boxRect(_ a: CGPoint, _ b: CGPoint, square: Bool) -> CGRect {
        let (ax, ay) = pixel(a)
        var (bx, by) = pixel(b)
        if square {
            let s = max(abs(bx - ax), abs(by - ay))
            bx = ax + (bx >= ax ? s : -s); by = ay + (by >= ay ? s : -s)
        }
        return CGRect(x: min(ax, bx), y: min(ay, by), width: abs(bx - ax) + 1, height: abs(by - ay) + 1)
    }

    private func snap45(_ from: CGPoint, _ to: CGPoint) -> CGPoint {
        let dx = to.x - from.x, dy = to.y - from.y
        let ang = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        let len = hypot(dx, dy)
        return centre(CGPoint(x: from.x + cos(ang) * len, y: from.y + sin(ang) * len))
    }

    func shapeMouseDown(_ p: CGPoint, _ e: NSEvent) {
        if var s = shape {
            if s.kind == .curve && s.curveStage > 0 {
                let c = centre(p)
                if s.curveStage == 1 { s.c1 = c; s.c2 = c } else { s.c2 = c }
                shape = s; shapeDrag = .curveCtrl(s.curveStage); renderShape(); return
            }
            if s.kind == .polygon && s.building {
                let c = centre(p)
                let first = s.polyPoints[0]
                if e.clickCount >= 2 || (hypot(c.x - first.x, c.y - first.y) <= max(4, 6 / zoom) && s.polyPoints.count > 2) {
                    finishPolygon(); return
                }
                s.polyPoints.append(c); shape = s; shapeDrag = .polyPoint; renderShape(); return
            }
            if s.kind.isBoxShape {
                if let h = hitHandle(s.rect, p) { shapeDrag = .handle(h, s.rect); return }
                if s.rect.contains(p) { shapeDrag = .move(p, s); return }
            } else if s.kind == .line {
                if hypot(p.x - s.a.x, p.y - s.a.y) <= handleSize { shapeDrag = .lineEnd(0); return }
                if hypot(p.x - s.b.x, p.y - s.b.y) <= handleSize { shapeDrag = .lineEnd(1); return }
                if distanceToSegment(p, s.a, s.b) <= max(CGFloat(settings.size(.shape)), 4 / zoom) { shapeDrag = .move(p, s); return }
            }
            commitShape()
        }
        // Start a new shape.
        shapeBase = bitmap.snapshot()
        var s = ActiveShape(kind: settings.shape)
        s.swap = isRight
        s.building = true
        let c = centre(p)
        s.a = c; s.b = c
        s.rect = CGRect(x: floor(p.x), y: floor(p.y), width: 1, height: 1)
        if s.kind == .polygon { s.polyPoints = [c, c] }
        shape = s
        shapeDrag = .create(p)
        renderShape()
    }

    func shapeDragged(_ p: CGPoint, _ e: NSEvent) {
        guard var s = shape, let d = shapeDrag else { return }
        let shift = e.modifierFlags.contains(.shift)
        switch d {
        case .create(let start):
            switch s.kind {
            case .line, .curve: s.b = shift ? snap45(s.a, p) : centre(p)
            case .polygon: s.polyPoints[s.polyPoints.count - 1] = shift ? snap45(s.polyPoints[0], p) : centre(p)
            default: s.rect = boxRect(start, p, square: shift)
            }
        case .move(let start, let orig):
            let dx = (p.x - start.x).rounded(), dy = (p.y - start.y).rounded()
            s.rect = orig.rect.offsetBy(dx: dx, dy: dy)
            s.a = CGPoint(x: orig.a.x + dx, y: orig.a.y + dy); s.b = CGPoint(x: orig.b.x + dx, y: orig.b.y + dy)
        case .handle(let h, let orig):
            s.rect = CanvasView.resize(orig, handle: h, to: p, keepAspect: shift)
        case .lineEnd(let i):
            let other = i == 0 ? s.b : s.a
            let np = shift ? snap45(other, p) : centre(p)
            if i == 0 { s.a = np } else { s.b = np }
        case .curveCtrl(let stage):
            if stage == 1 { s.c1 = centre(p); s.c2 = s.c1 } else { s.c2 = centre(p) }
        case .polyPoint:
            let prev = s.polyPoints[s.polyPoints.count - 2]
            s.polyPoints[s.polyPoints.count - 1] = shift ? snap45(prev, p) : centre(p)
        }
        shape = s
        renderShape()
    }

    func shapeUp(_ p: CGPoint, _ e: NSEvent) {
        guard var s = shape, let d = shapeDrag else { return }
        shapeDrag = nil
        switch d {
        case .create:
            switch s.kind {
            case .curve:
                if s.a == s.b { cancelShape(); return }
                s.curveStage = 1; s.c1 = s.a; s.c2 = s.b
            case .polygon:
                break // keep building: next clicks add vertices
            case .line:
                if s.a == s.b { cancelShape(); return }
                s.building = false
            default:
                if s.rect.width <= 1 && s.rect.height <= 1 { cancelShape(); return }
                s.building = false
            }
            shape = s
        case .curveCtrl(let stage):
            if stage == 1 { s.curveStage = 2; shape = s } else { shape = s; renderShape(); commitShape() }
        default: break
        }
        renderShape()
    }

    private func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let l2 = dx * dx + dy * dy
        guard l2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    func finishPolygon() {
        guard var s = shape, s.kind == .polygon else { return }
        var pts = s.polyPoints
        while pts.count > 1 && pts[pts.count - 1] == pts[pts.count - 2] { pts.removeLast() }
        if pts.count > 2, let f = pts.first, let l = pts.last, hypot(f.x - l.x, f.y - l.y) <= max(4, 6 / zoom) { pts.removeLast() }
        guard pts.count >= 3 else { cancelShape(); return }
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let r = CGRect(x: xs.min()! - 0.5, y: ys.min()! - 0.5, width: xs.max()! - xs.min()! + 1, height: ys.max()! - ys.min()! + 1)
        s.rect = r
        s.polyNorm = pts.map { CGPoint(x: ($0.x - r.minX) / r.width, y: ($0.y - r.minY) / r.height) }
        s.building = false
        shapeDrag = nil
        shape = s
        renderShape()
        needsDisplay = true
    }

    /// Re-renders the active shape over the saved base image.
    func renderShape() {
        guard let s = shape, let base = shapeBase else { return }
        bitmap.replace(with: base)
        let c = bitmap.ctx
        let lw = CGFloat(settings.size(.shape))
        let strokeColor = (s.swap ? settings.color2 : settings.color1).cgColor
        let fillColor = (s.swap ? settings.color1 : settings.color2).cgColor
        c.saveGState()
        c.setShouldAntialias(true)
        c.setLineWidth(lw)
        c.setStrokeColor(strokeColor)
        c.setFillColor(fillColor)
        c.setLineJoin(.round)
        c.setLineCap(.round)
        switch s.kind {
        case .line:
            c.move(to: s.a); c.addLine(to: s.b); c.strokePath()
        case .curve:
            c.move(to: s.a)
            if s.curveStage == 0 { c.addLine(to: s.b) } else { c.addCurve(to: s.b, control1: s.c1, control2: s.c2) }
            c.strokePath()
        case .polygon where s.building:
            c.addLines(between: s.polyPoints); c.strokePath()
        default:
            let inset = settings.outline ? lw / 2 : 0
            var r = s.rect.insetBy(dx: inset, dy: inset)
            if r.width <= 0 || r.height <= 0 { r = CGRect(x: s.rect.midX, y: s.rect.midY, width: 0.01, height: 0.01) }
            if s.kind == .rect || s.kind == .diamond || s.kind == .triangle || s.kind == .rightTriangle || s.kind == .lightning
                || s.kind == .polygon || s.kind == .pentagon || s.kind == .hexagon || s.kind.rawValue >= ShapeKind.arrowRight.rawValue && s.kind.rawValue <= ShapeKind.star6.rawValue {
                c.setLineJoin(.miter); c.setMiterLimit(3)
            }
            let path = ShapePaths.path(s.kind, in: r, poly: s.polyNorm)
            if settings.fill { c.addPath(path); c.fillPath() }
            if settings.outline { c.addPath(path); c.strokePath() }
        }
        c.restoreGState()
        needsDisplay = true
    }

    @discardableResult
    func commitShape() -> Bool {
        guard var s = shape, let base = shapeBase else { return false }
        if s.kind == .polygon && s.building {
            finishPolygon()
            guard shape != nil else { return false }
            s = shape!
        }
        renderShape()
        shape = nil; shapeBase = nil; shapeDrag = nil
        pushUndo(base, s.kind.title)
        needsDisplay = true
        return true
    }

    func cancelShape() {
        if let base = shapeBase { bitmap.replace(with: base) }
        shape = nil; shapeBase = nil; shapeDrag = nil
        needsDisplay = true
        onStatus?()
    }
}
