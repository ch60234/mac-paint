import AppKit

/// Gray area holding the canvas, with resize handles on the right/bottom edges.
final class WorkspaceView: NSView {
    let canvas: CanvasView
    static let margin: CGFloat = 8
    var resizePreview: CGSize?
    private var dragHandle: Int?
    var onResizePreview: ((CGSize?) -> Void)?

    init(canvas: CanvasView) {
        self.canvas = canvas
        super.init(frame: .zero)
        addSubview(canvas)
        registerForDraggedTypes([.fileURL])
        layoutCanvas()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var zoom: CGFloat { enclosingScrollView?.magnification ?? 1 }

    func layoutCanvas() {
        let m = Self.margin
        canvas.setFrameOrigin(CGPoint(x: m, y: m))
        let s = canvas.frame.size
        setFrameSize(CGSize(width: s.width + m * 2 + 24 / max(zoom, 0.125), height: s.height + m * 2 + 24 / max(zoom, 0.125)))
        needsDisplay = true
    }

    private func handleRects() -> [CGRect] {
        let f = canvas.frame
        let s = 6 / zoom
        return [CGRect(x: f.maxX, y: f.midY - s / 2, width: s, height: s),        // right
                CGRect(x: f.midX - s / 2, y: f.maxY, width: s, height: s),        // bottom
                CGRect(x: f.maxX, y: f.maxY, width: s, height: s)]                // corner
    }

    override func draw(_ dirtyRect: NSRect) {
        workspaceColor.setFill()
        dirtyRect.fill()
        let f = canvas.frame
        let z = zoom
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.35)
        sh.shadowOffset = NSSize(width: 1.5 / z, height: -1.5 / z)
        sh.shadowBlurRadius = 3 / z
        sh.set()
        NSColor.white.setFill()
        f.fill()
        NSGraphicsContext.restoreGraphicsState()

        for r in handleRects() {
            NSColor.white.setFill(); r.fill()
            NSColor(srgbRed: 0.33, green: 0.42, blue: 0.58, alpha: 1).setStroke()
            let p = NSBezierPath(rect: r.insetBy(dx: 0.5 / z, dy: 0.5 / z)); p.lineWidth = 1 / z; p.stroke()
        }
        if let s = resizePreview {
            let r = CGRect(x: f.minX, y: f.minY, width: s.width, height: s.height)
            let p = NSBezierPath(rect: r)
            p.lineWidth = 1 / z
            p.setLineDash([3 / z, 3 / z], count: 2, phase: 0)
            NSColor.black.setStroke(); p.stroke()
        }
    }

    override func resetCursorRects() {
        let r = handleRects()
        addCursorRect(r[0], cursor: .resizeLeftRight)
        addCursorRect(r[1], cursor: .resizeUpDown)
        addCursorRect(r[2], cursor: NSCursor.frameResize(position: .bottomRight, directions: .all))
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let tol = 3 / zoom
        dragHandle = handleRects().firstIndex { $0.insetBy(dx: -tol, dy: -tol).contains(p) }
        if dragHandle != nil { canvas.commitAll() } else {
            // Clicking the gray area commits pending edits like Paint.
            canvas.commitAll()
            window?.makeFirstResponder(canvas)
        }
    }

    override func mouseDragged(with e: NSEvent) {
        guard let h = dragHandle else { return }
        autoscroll(with: e)
        let p = convert(e.locationInWindow, from: nil)
        let f = canvas.frame
        var w = f.width, ht = f.height
        if h == 0 || h == 2 { w = max(1, (p.x - f.minX).rounded()) }
        if h == 1 || h == 2 { ht = max(1, (p.y - f.minY).rounded()) }
        resizePreview = CGSize(width: w, height: ht)
        onResizePreview?(resizePreview)
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        if let s = resizePreview { canvas.setCanvasSize(width: Int(s.width), height: Int(s.height)) }
        resizePreview = nil; dragHandle = nil
        onResizePreview?(nil)
        needsDisplay = true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { canvas.draggingEntered(sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { canvas.performDragOperation(sender) }
}

