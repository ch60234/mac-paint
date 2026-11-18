import AppKit

/// Floating or marquee selection.
final class Selection {
    var path: CGPath?          // mask region in canvas coords (nil = rectangle `bounds`)
    var evenOdd = false
    var bounds: CGRect         // original region bbox (integral)
    var rect: CGRect           // current placement (moved / resized)
    var floating: CGImage?     // lifted content
    private var keyCache: (UInt32, CGImage)?

    init(rect: CGRect, path: CGPath? = nil) { bounds = rect; self.rect = rect; self.path = path }
    var lifted: Bool { floating != nil }

    func displayImage(transparentKey: UInt32?) -> CGImage? {
        guard let f = floating else { return nil }
        guard let key = transparentKey else { return f }
        if let c = keyCache, c.0 == key { return c.1 }
        let b = Bitmap(image: f, background: nil)
        b.keyOut(key)
        let img = b.snapshot()
        keyCache = (key, img)
        return img
    }
    func invalidate() { keyCache = nil }
    func setFloating(_ img: CGImage) { floating = img; keyCache = nil }
}

struct ActiveShape {
    var kind: ShapeKind
    var rect: CGRect = .zero
    var a = CGPoint.zero, b = CGPoint.zero, c1 = CGPoint.zero, c2 = CGPoint.zero
    var curveStage = 0
    var polyPoints: [CGPoint] = []
    var polyNorm: [CGPoint] = []
    var building = false
    var swap = false
}

final class CanvasView: NSView, NSTextViewDelegate, NSMenuItemValidation {
    let doc: PaintDocument  // strong: the window (and this view) can outlive close() during teardown
    let settings: ToolSettings
    var bitmap: Bitmap { doc.bitmap }
    var onStatus: (() -> Void)?
    var onSizeChanged: (() -> Void)?
    var onZoomRequest: ((CGFloat, CGPoint) -> Void)?   // magnification, canvas point
    var showGrid = false { didSet { needsDisplay = true } }

    // Interaction state
    var hover: CGPoint?
    var isRight = false
    var strokeUndo: CGImage?
    var lastPixel = (0, 0)
    var brushStroke: BrushStroke?
    var airTimer: Timer?

    var shape: ActiveShape?
    var shapeBase: CGImage?
    enum ShapeDrag { case create(CGPoint), move(CGPoint, ActiveShape), handle(Int, CGRect), lineEnd(Int), curveCtrl(Int), polyPoint }
    var shapeDrag: ShapeDrag?

    var selection: Selection?
    enum SelDrag { case create(CGPoint), freeform, move(CGPoint, CGRect), resize(Int, CGRect) }
    var selDrag: SelDrag?
    var creatingRect: CGRect?
    var freePoints: [CGPoint] = []

    var textView: NSTextView?
    var textUndo = UndoManager()
    enum TextDrag { case create(CGPoint), move(CGPoint, CGPoint) }
    var textDrag: TextDrag?

    init(doc: PaintDocument, settings: ToolSettings) {
        self.doc = doc; self.settings = settings
        super.init(frame: CGRect(origin: .zero, size: doc.bitmap.size))
        registerForDraggedTypes([.fileURL])
        settings.observe { [weak self] c in self?.settingsChanged(c) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var zoom: CGFloat { enclosingScrollView?.magnification ?? 1 }
    var undo: UndoManager? { doc.undoManager }

    var color1Pixel: UInt32 { settings.color1.pixel }
    var color2Pixel: UInt32 { settings.color2.pixel }
    var primary: NSColor { isRight ? settings.color2 : settings.color1 }
    var secondary: NSColor { isRight ? settings.color1 : settings.color2 }

    // MARK: Undo

    func pushUndo(_ snap: CGImage, _ name: String) {
        guard let um = undo else { return }
        // Explicit grouping: one undo step per action, independent of event timing.
        let grouped = !(um.isUndoing || um.isRedoing)
        if grouped { um.beginUndoGrouping() }
        um.registerUndo(withTarget: self) { $0.restore(snap, name) }
        um.setActionName(name)
        if grouped { um.endUndoGrouping() }
    }

    private func restore(_ snap: CGImage, _ name: String) {
        discardTransient()
        pushUndo(bitmap.snapshot(), name)
        bitmap.replace(with: snap)
        canvasChanged()
    }

    /// Drops in-progress items without drawing them.
    func discardTransient() {
        if let base = shapeBase, shape != nil { bitmap.replace(with: base) }
        shape = nil; shapeBase = nil; shapeDrag = nil
        selection = nil; selDrag = nil
        removeTextView()
        needsDisplay = true
    }

    @objc func undo(_ sender: Any?) {
        if textView != nil {
            if textUndo.canUndo { textUndo.undo() } else { removeTextView() }
            return
        }
        if shape != nil { cancelShape(); return }
        selection = nil
        needsDisplay = true
        undo?.undo()
    }

    @objc func redo(_ sender: Any?) {
        if textView != nil { if textUndo.canRedo { textUndo.redo() }; return }
        if shape != nil || selection?.lifted == true { return }
        selection = nil
        undo?.redo()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)):
            if textView != nil { item.title = "還原"; return true }
            if shape != nil { item.title = "還原"; return true }
            item.title = undo?.undoMenuItemTitle ?? "還原"
            return undo?.canUndo ?? false
        case #selector(redo(_:)):
            item.title = undo?.redoMenuItemTitle ?? "重做"
            if textView != nil { return textUndo.canRedo }
            return shape == nil && selection?.lifted != true && (undo?.canRedo ?? false)
        case #selector(copy(_:)), #selector(cut(_:)), #selector(delete(_:)), #selector(cropToSelection(_:)):
            return selection != nil
        case #selector(toggleTransparentSelection(_:)):
            item.state = settings.transparentSelection ? .on : .off
            return true
        default:
            return true
        }
    }

    // MARK: Canvas state changes

    func canvasChanged() {
        if frame.size != bitmap.size {
            setFrameSize(bitmap.size); onSizeChanged?()
            // Undo keeps full snapshots: cap memory at roughly 1.5 GB for very large images.
            let bytes = max(1, bitmap.count * 4)
            undo?.levelsOfUndo = max(8, min(50, 1_500_000_000 / bytes))
        }
        needsDisplay = true
        onStatus?()
    }

    func documentReloaded() {
        discardTransient()
        canvasChanged()
    }

    func settingsChanged(_ c: ToolSettings.Change) {
        switch c {
        case .tool:
            commitShape(); commitText()
            if settings.tool != .select { commitSelection() }
            window?.invalidateCursorRects(for: self)
            updateCursor()
        case .style, .colors:
            if shape != nil { renderShape() }
            if c == .colors { applyTextAttributes(); selection?.invalidate() }
        case .text:
            applyTextAttributes()
        case .selection:
            selection?.invalidate()
        }
        needsDisplay = true
        onStatus?()
    }

    /// Commits every pending edit. Returns true when something was drawn.
    @discardableResult
    func commitAll() -> Bool {
        let a = commitText(), b = commitShape(), c = commitSelection()
        return a || b || c
    }

    // MARK: Coordinates

    func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    func pixel(_ p: CGPoint) -> (Int, Int) { (Int(floor(p.x)), Int(floor(p.y))) }
    func clampToCanvas(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), CGFloat(bitmap.width)), y: min(max(p.y, 0), CGFloat(bitmap.height)))
    }
    var handleSize: CGFloat { 7 / zoom }

    static func handlePoints(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.midY),
         CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
    }

    func hitHandle(_ r: CGRect, _ p: CGPoint) -> Int? {
        let tol = handleSize * 0.8 + 2 / zoom
        for (i, h) in Self.handlePoints(r).enumerated() where abs(h.x - p.x) <= tol && abs(h.y - p.y) <= tol { return i }
        return nil
    }

    static func resize(_ r: CGRect, handle: Int, to p: CGPoint, keepAspect: Bool = false) -> CGRect {
        var x0 = r.minX, y0 = r.minY, x1 = r.maxX, y1 = r.maxY
        let px = p.x.rounded(), py = p.y.rounded()
        switch handle {
        case 0: x0 = px; y0 = py
        case 1: y0 = py
        case 2: x1 = px; y0 = py
        case 3: x1 = px
        case 4: x1 = px; y1 = py
        case 5: y1 = py
        case 6: x0 = px; y1 = py
        default: x0 = px
        }
        var out = CGRect(x: min(x0, x1), y: min(y0, y1), width: max(1, abs(x1 - x0)), height: max(1, abs(y1 - y0)))
        if keepAspect && [0, 2, 4, 6].contains(handle) && r.width > 0 && r.height > 0 {
            let s = max(out.width / r.width, out.height / r.height)
            let w = (r.width * s).rounded(), h = (r.height * s).rounded()
            out.origin.x = (handle == 0 || handle == 6) ? out.maxX - w : out.minX
            out.origin.y = (handle == 0 || handle == 2) ? out.maxY - h : out.minY
            out.size = CGSize(width: w, height: h)
        }
        return out
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.interpolationQuality = .none
        // Draw only the dirty part of the bitmap (cheap for large images).
        let dr = dirtyRect.intersection(bounds).integral
        if !dr.isEmpty, let part = bitmap.liveImage().cropping(to: dr) {
            Bitmap.drawUpright(part, in: dr, ctx: ctx)
        }
        if let sel = selection, let img = sel.displayImage(transparentKey: settings.transparentSelection ? color2Pixel : nil) {
            ctx.interpolationQuality = sel.rect.size == CGSize(width: img.width, height: img.height) ? .none : .high
            Bitmap.drawUpright(img, in: sel.rect, ctx: ctx)
        }
        ctx.restoreGState()

        let z = zoom
        if showGrid && z >= 3 { drawGrid(ctx, dirtyRect) }

        let lw = 1 / z
        func dashed(_ path: CGPath, color: NSColor = .black) {
            ctx.saveGState()
            ctx.setLineWidth(lw)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.addPath(path); ctx.strokePath()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineDash(phase: 0, lengths: [4 / z, 4 / z])
            ctx.addPath(path); ctx.strokePath()
            ctx.restoreGState()
        }
        func handles(_ pts: [CGPoint]) {
            let s = handleSize
            for p in pts {
                let r = CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)
                ctx.setFillColor(NSColor.white.cgColor); ctx.fill(r)
                ctx.setStrokeColor(NSColor(srgbRed: 0.2, green: 0.35, blue: 0.6, alpha: 1).cgColor)
                ctx.setLineWidth(lw); ctx.stroke(r.insetBy(dx: lw / 2, dy: lw / 2))
            }
        }

        if let sel = selection {
            if let path = sel.path {
                var t = CGAffineTransform(translationX: sel.rect.minX, y: sel.rect.minY)
                    .scaledBy(x: sel.rect.width / max(sel.bounds.width, 1), y: sel.rect.height / max(sel.bounds.height, 1))
                    .translatedBy(x: -sel.bounds.minX, y: -sel.bounds.minY)
                if let moved = path.copy(using: &t) { dashed(moved, color: .systemBlue) }
            }
            dashed(CGPath(rect: sel.rect.insetBy(dx: -lw / 2, dy: -lw / 2), transform: nil))
            handles(Self.handlePoints(sel.rect))
        }
        if let r = creatingRect { dashed(CGPath(rect: r, transform: nil)) }
        if freePoints.count > 1 {
            let p = CGMutablePath(); p.addLines(between: freePoints); dashed(p)
        }
        if let s = shape {
            if s.kind.isBoxShape && !s.building {
                dashed(CGPath(rect: s.rect.insetBy(dx: -lw / 2, dy: -lw / 2), transform: nil), color: .systemBlue)
                handles(Self.handlePoints(s.rect))
            } else if s.kind == .line && !s.building {
                handles([s.a, s.b])
            } else if s.kind == .curve && s.curveStage > 0 {
                handles([s.a, s.b])
            }
        }
        if let tv = textView {
            dashed(CGPath(rect: tv.frame.insetBy(dx: -2 / z, dy: -2 / z), transform: nil), color: .systemBlue)
        }
        if settings.tool == .eraser, let h = hover, brushStroke == nil || true {
            let s = CGFloat(settings.size(.eraser))
            let (px, py) = pixel(h)
            let o = CGFloat((Int(s) - 1) / 2)
            let r = CGRect(x: CGFloat(px) - o, y: CGFloat(py) - o, width: s, height: s)
            ctx.setFillColor(settings.color2.cgColor); ctx.fill(r)
            ctx.setStrokeColor(NSColor.black.cgColor); ctx.setLineWidth(lw)
            ctx.stroke(r.insetBy(dx: lw / 2, dy: lw / 2))
        }
    }

    private func drawGrid(_ ctx: CGContext, _ dirty: CGRect) {
        let r = dirty.intersection(bounds)
        guard !r.isNull else { return }
        ctx.saveGState()
        ctx.setStrokeColor(NSColor(white: 0.5, alpha: 0.45).cgColor)
        ctx.setLineWidth(1 / zoom)
        var x = floor(r.minX)
        while x <= r.maxX { ctx.move(to: CGPoint(x: x, y: r.minY)); ctx.addLine(to: CGPoint(x: x, y: r.maxY)); x += 1 }
        var y = floor(r.minY)
        while y <= r.maxY { ctx.move(to: CGPoint(x: r.minX, y: y)); ctx.addLine(to: CGPoint(x: r.maxX, y: y)); y += 1 }
        ctx.strokePath()
        ctx.restoreGState()
    }

    // MARK: Cursor & hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func mouseMoved(with e: NSEvent) {
        let old = hover
        hover = point(e)
        updateCursor()
        if settings.tool == .eraser { invalidateEraserCursor(old); invalidateEraserCursor(hover) }
        onStatus?()
    }
    func invalidateEraserCursor(_ p: CGPoint?) {
        guard let p else { return }
        let s = CGFloat(settings.size(.eraser) + 4)
        setNeedsDisplay(CGRect(x: floor(p.x) - s, y: floor(p.y) - s, width: s * 2, height: s * 2))
    }

    override func mouseExited(with e: NSEvent) {
        let old = hover
        hover = nil
        if settings.tool == .eraser { invalidateEraserCursor(old) }
        onStatus?()
    }
    override func cursorUpdate(with event: NSEvent) { updateCursor() }

    func updateCursor() {
        guard let h = hover else { return }
        if let sel = selection, settings.tool == .select {
            if let i = hitHandle(sel.rect, h) { Cursors.resize(i).set(); return }
            if sel.rect.contains(h) { NSCursor.openHand.set(); return }
        }
        if let s = shape, s.kind.isBoxShape, !s.building {
            if let i = hitHandle(s.rect, h) { Cursors.resize(i).set(); return }
            if s.rect.contains(h) { NSCursor.openHand.set(); return }
        }
        if let tv = textView, tv.frame.insetBy(dx: -6 / zoom, dy: -6 / zoom).contains(h), !tv.frame.contains(h) {
            NSCursor.openHand.set(); return
        }
        Cursors.forTool(settings.tool).set()
    }

    // MARK: Mouse

    override func mouseDown(with e: NSEvent) { down(e, right: e.modifierFlags.contains(.control)) }
    override func rightMouseDown(with e: NSEvent) { down(e, right: true) }
    override func mouseDragged(with e: NSEvent) { dragged(e) }
    override func rightMouseDragged(with e: NSEvent) { dragged(e) }
    override func mouseUp(with e: NSEvent) { up(e) }
    override func rightMouseUp(with e: NSEvent) { up(e) }
    override func otherMouseDown(with e: NSEvent) {}

    private func down(_ e: NSEvent, right: Bool) {
        if window?.firstResponder !== self && window?.firstResponder !== textView { window?.makeFirstResponder(self) }
        isRight = right
        let p = point(e)
        hover = p
        switch settings.tool {
        case .pencil, .eraser:
            if textView != nil { commitText() }
            strokeUndo = bitmap.snapshot()
            lastPixel = pixel(p)
            plot(from: lastPixel, to: lastPixel)
        case .brush:
            strokeUndo = bitmap.snapshot()
            let c = primary.pixel
            brushStroke = BrushStroke(bitmap: bitmap, kind: settings.brush, size: CGFloat(settings.size(settings.sizeCategory ?? .brush)), color: c, at: p)
            brushStroke?.composite(into: bitmap)
            if settings.brush == .airbrush {
                airTimer = Timer.scheduledTimer(withTimeInterval: 0.025, repeats: true) { [weak self] _ in
                    guard let self, let s = self.brushStroke else { return }
                    s.spray()
                    if let r = s.composite(into: self.bitmap) { self.setNeedsDisplay(r.insetBy(dx: -2, dy: -2)) }
                }
                RunLoop.current.add(airTimer!, forMode: .eventTracking)
            }
        case .fill:
            let (x, y) = pixel(p)
            let snap = bitmap.snapshot()
            if bitmap.floodFill(x: x, y: y, color: primary.pixel) { pushUndo(snap, "填入色彩") }
        case .picker:
            let (x, y) = pixel(p)
            if bitmap.contains(x, y) {
                let c = NSColor.fromPixel(bitmap.get(x, y))
                if isRight { settings.color2 = c } else { settings.color1 = c }
            }
        case .magnifier:
            let levels = ZoomLevels.all
            let z = zoom
            let next = isRight ? (levels.last { $0 < z - 0.001 } ?? levels.first!) : (levels.first { $0 > z + 0.001 } ?? levels.last!)
            onZoomRequest?(next, p)
        case .shape:
            shapeMouseDown(p, e)
        case .select:
            selectMouseDown(p, e)
        case .text:
            textMouseDown(p, e)
        }
        needsDisplay = true
        onStatus?()
    }

    private func dragged(_ e: NSEvent) {
        let p = point(e)
        hover = p
        autoscroll(with: e)
        switch settings.tool {
        case .pencil, .eraser:
            guard strokeUndo != nil else { break }
            let px = pixel(p)
            plot(from: lastPixel, to: px)
            // Only repaint the segment (keeps large images fast).
            let pad = CGFloat(settings.tool == .eraser ? settings.size(.eraser) + 2 : settings.size(.pencil) + 2)
            let r = CGRect(x: CGFloat(min(lastPixel.0, px.0)), y: CGFloat(min(lastPixel.1, px.1)),
                           width: CGFloat(abs(px.0 - lastPixel.0)), height: CGFloat(abs(px.1 - lastPixel.1))).insetBy(dx: -pad, dy: -pad)
            lastPixel = px
            setNeedsDisplay(r)
            onStatus?()
            return
        case .brush:
            if let s = brushStroke {
                s.move(to: p)
                if let r = s.composite(into: bitmap) { setNeedsDisplay(r.insetBy(dx: -2, dy: -2)) }
            }
            onStatus?()
            return
        case .shape: shapeDragged(p, e)
        case .select: selectDragged(p, e)
        case .text: textDragged(p, e)
        default: break
        }
        needsDisplay = true
        onStatus?()
    }

    private func up(_ e: NSEvent) {
        let p = point(e)
        switch settings.tool {
        case .pencil, .eraser:
            if let s = strokeUndo { pushUndo(s, settings.tool == .pencil ? "鉛筆" : "橡皮擦") }
            strokeUndo = nil
        case .brush:
            airTimer?.invalidate(); airTimer = nil
            if let s = strokeUndo, brushStroke != nil { pushUndo(s, settings.brush.title) }
            brushStroke = nil; strokeUndo = nil
        case .picker:
            settings.tool = settings.previousTool
        case .shape: shapeUp(p, e)
        case .select: selectUp(p, e)
        case .text: textUp(p, e)
        default: break
        }
        needsDisplay = true
        onStatus?()
    }

    private func plot(from a: (Int, Int), to b: (Int, Int)) {
        let bm = bitmap
        if settings.tool == .pencil {
            let c = primary.pixel, s = settings.size(.pencil)
            bm.plotLine(a.0, a.1, b.0, b.1) { x, y in bm.fillSquare(cx: x, cy: y, size: s, color: c) }
        } else {
            let s = settings.size(.eraser)
            if isRight {
                let from = color1Pixel, to = color2Pixel
                bm.plotLine(a.0, a.1, b.0, b.1) { x, y in bm.replaceInSquare(cx: x, cy: y, size: s, from: from, to: to) }
            } else {
                let c = color2Pixel
                bm.plotLine(a.0, a.1, b.0, b.1) { x, y in bm.fillSquare(cx: x, cy: y, size: s, color: c) }
            }
        }
    }

    // MARK: Keyboard

    override func keyDown(with e: NSEvent) {
        let key = e.charactersIgnoringModifiers ?? ""
        switch e.keyCode {
        case 51, 117: // delete, forward delete
            if selection != nil { delete(nil); return }
        case 53: // escape
            if shape != nil { cancelShape(); return }
            if let sel = selection {
                if sel.lifted { commitSelection() } else { selection = nil }
                needsDisplay = true; onStatus?(); return
            }
        case 123, 124, 125, 126:
            let step: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
            let d: CGPoint = [123: CGPoint(x: -step, y: 0), 124: CGPoint(x: step, y: 0), 125: CGPoint(x: 0, y: step), 126: CGPoint(x: 0, y: -step)][e.keyCode]!
            if let sel = selection {
                lift(sel, fillHole: true)
                sel.rect = sel.rect.offsetBy(dx: d.x, dy: d.y)
                needsDisplay = true; onStatus?(); return
            }
            if shape?.kind.isBoxShape == true, shape?.building == false {
                shape!.rect = shape!.rect.offsetBy(dx: d.x, dy: d.y); renderShape(); needsDisplay = true; return
            }
        case 36, 76: // return
            if shape != nil { commitShape(); needsDisplay = true; return }
        default: break
        }
        // Single-letter tool shortcuts (only while the canvas has focus).
        if e.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            let map: [String: Tool] = ["s": .select, "p": .pencil, "f": .fill, "t": .text, "e": .eraser, "k": .picker, "z": .magnifier, "b": .brush, "r": .shape]
            if let t = map[key.lowercased()] { settings.tool = t; return }
            if key == "x" { let c = settings.color1; settings.color1 = settings.color2; settings.color2 = c; return }
        }
        super.keyDown(with: e)
    }

    // MARK: Drag & drop files onto the window

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: ["public.image"]]) ? .copy : []
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: ["public.image"]]) as? [URL], !urls.isEmpty else { return false }
        for u in urls {
            NSDocumentController.shared.openDocument(withContentsOf: u, display: true) { _, _, err in
                if let err { NSApp.presentError(err) }
            }
        }
        return true
    }
}

enum ZoomLevels {
    static let all: [CGFloat] = [0.125, 0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 5, 6, 7, 8]
}
