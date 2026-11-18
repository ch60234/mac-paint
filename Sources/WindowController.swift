import AppKit

final class PaintWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let settings = ToolSettings()
    static weak var colorOwner: PaintWindowController?
    private(set) var canvas: CanvasView!
    private var workspace: WorkspaceView!
    private var scrollView: NSScrollView!
    private var ribbon: RibbonView!
    private var textBar: TextBar!
    private var statusBar: StatusBar!
    private var resizePreview: CGSize?
    private var paintDoc: PaintDocument { document as! PaintDocument }

    init(document: PaintDocument) {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        win.minSize = NSSize(width: 900, height: 480)
        win.tabbingMode = .disallowed
        super.init(window: win)
        win.delegate = self
        buildUI(document)
        // Centre the first window; cascade later ones from the front-most document window.
        if let last = NSApp.orderedWindows.first(where: { $0.windowController is PaintWindowController && $0 !== win && $0.isVisible }) {
            let tl = NSPoint(x: last.frame.minX, y: last.frame.maxY)
            win.setFrameTopLeftPoint(win.cascadeTopLeft(from: tl))
            win.setFrameTopLeftPoint(NSPoint(x: tl.x + 26, y: tl.y - 26))
        } else {
            win.center()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func buildUI(_ doc: PaintDocument) {
        canvas = CanvasView(doc: doc, settings: settings)
        workspace = WorkspaceView(canvas: canvas)
        scrollView = NSScrollView()
        scrollView.documentView = workspace
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = false
        scrollView.backgroundColor = workspaceColor
        scrollView.drawsBackground = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = ZoomLevels.all.first!
        scrollView.maxMagnification = ZoomLevels.all.last!
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        NSRulerView.registerUnit(withName: NSRulerView.UnitName("DBPixels"), abbreviation: "px", unitToPointsConversionFactor: 1, stepUpCycle: [5, 2], stepDownCycle: [0.5])
        scrollView.hasHorizontalRuler = true
        scrollView.hasVerticalRuler = true
        scrollView.horizontalRulerView?.measurementUnits = NSRulerView.UnitName("DBPixels")
        scrollView.verticalRulerView?.measurementUnits = NSRulerView.UnitName("DBPixels")
        scrollView.horizontalRulerView?.originOffset = WorkspaceView.margin
        scrollView.verticalRulerView?.originOffset = WorkspaceView.margin
        scrollView.rulersVisible = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewChanged), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(viewChanged), name: NSScrollView.didEndLiveMagnifyNotification, object: scrollView)

        ribbon = RibbonView(settings: settings, controller: self)
        textBar = TextBar(settings: settings)
        textBar.isHidden = true
        statusBar = StatusBar()
        statusBar.onZoom = { [weak self] z in self?.setZoom(z) }

        let stack = NSStackView(views: [ribbon, textBar, scrollView, statusBar])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        stack.distribution = .fill
        stack.setHuggingPriority(.defaultLow, for: .vertical)
        for v in [ribbon!, textBar!, scrollView!, statusBar!] as [NSView] {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        let content = NSView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window?.contentView = content

        canvas.onStatus = { [weak self] in self?.updateStatus() }
        canvas.onSizeChanged = { [weak self] in self?.workspace.layoutCanvas(); self?.updateStatus() }
        canvas.onZoomRequest = { [weak self] z, p in self?.setZoom(z, at: p) }
        workspace.onResizePreview = { [weak self] s in self?.resizePreview = s; self?.updateStatus() }
        settings.observe { [weak self] c in
            guard let self else { return }
            if c == .tool { self.textBar.isHidden = self.settings.tool != .text }
            if c == .colors { self.syncColorPanel() }
        }
        window?.initialFirstResponder = canvas
        window?.makeFirstResponder(canvas)
        updateStatus()
    }

    var scrollViewMagnification: CGFloat { scrollView.magnification }
    func ribbonToolButton(_ t: Tool) -> RibbonButton? { ribbon.toolButton(t) }
    func ribbonShapeButton(_ k: ShapeKind) -> RibbonButton? { ribbon.shapeButton(k) }
    var paletteViewForTest: PaletteView? { ribbon.paletteView }

    func documentReloaded() {
        canvas?.documentReloaded()
        workspace?.layoutCanvas()
    }

    override func windowTitle(forDocumentDisplayName displayName: String) -> String { displayName }

    // MARK: Status

    @objc private func viewChanged() {
        workspace.layoutCanvas()
        workspace.needsDisplay = true
        canvas.needsDisplay = true
        updateStatus()
    }

    func updateStatus() {
        let pos: (Int, Int)? = canvas.hover.flatMap { p in
            let (x, y) = canvas.pixel(p)
            return canvas.bitmap.contains(x, y) ? (x, y) : nil
        }
        var sel: CGSize? = canvas.selection?.rect.size ?? canvas.creatingRect?.size
        if let s = canvas.shape, s.kind.isBoxShape { sel = s.rect.size }
        if let s = canvas.shape, !s.kind.isBoxShape { sel = CGSize(width: abs(s.b.x - s.a.x) + 1, height: abs(s.b.y - s.a.y) + 1) }
        if let tv = canvas.textView { sel = tv.frame.size }
        statusBar.update(pos: pos, sel: sel, size: resizePreview ?? canvas.bitmap.size, zoom: scrollView.magnification)
    }

    // MARK: Actions

    func send(_ sel: Selector) {
        if !NSApp.sendAction(sel, to: nil, from: self) { canvas.perform(sel, with: nil) }
    }

    func editColors() {
        let p = NSColorPanel.shared
        p.showsAlpha = false
        PaintWindowController.colorOwner = self
        p.setTarget(self)
        p.setAction(#selector(colorPanelChanged(_:)))
        syncingPanel = true
        p.color = settings.activeColor
        syncingPanel = false
        p.orderFront(nil)
    }

    private var syncingPanel = false

    private func syncColorPanel() {
        let p = NSColorPanel.shared
        guard p.isVisible, PaintWindowController.colorOwner === self, p.color.pixel != settings.activeColor.pixel else { return }
        // Setting the panel colour fires its action; ignore that echo (it can drift through colour-space conversion).
        syncingPanel = true
        p.color = settings.activeColor
        syncingPanel = false
    }

    @objc func colorPanelChanged(_ p: NSColorPanel) {
        guard !syncingPanel else { return }
        let c = p.color.opaqueSRGB
        if c.pixel != settings.activeColor.pixel { settings.activeColor = c }
    }

    func setZoom(_ z: CGFloat, at canvasPoint: CGPoint? = nil) {
        let p: CGPoint
        if let cp = canvasPoint {
            p = workspace.convert(cp, from: canvas)
        } else {
            let vis = scrollView.contentView.bounds
            p = CGPoint(x: vis.midX, y: vis.midY)
        }
        scrollView.setMagnification(min(max(z, scrollView.minMagnification), scrollView.maxMagnification), centeredAt: p)
        viewChanged()
    }

    @objc func zoomIn(_ sender: Any?) {
        let z = scrollView.magnification
        setZoom(ZoomLevels.all.first { $0 > z + 0.001 } ?? ZoomLevels.all.last!)
    }
    @objc func zoomOut(_ sender: Any?) {
        let z = scrollView.magnification
        setZoom(ZoomLevels.all.last { $0 < z - 0.001 } ?? ZoomLevels.all.first!)
    }
    @objc func zoomActual(_ sender: Any?) { setZoom(1) }
    @objc func zoomToFit(_ sender: Any?) {
        let avail = scrollView.contentView.frame.size
        let s = canvas.bitmap.size
        let z = min((avail.width - 40) / s.width, (avail.height - 40) / s.height)
        setZoom(min(max(z, ZoomLevels.all.first!), ZoomLevels.all.last!))
        scrollView.contentView.scroll(to: .zero)
    }

    @objc func toggleRulers(_ sender: Any?) {
        scrollView.rulersVisible.toggle()
    }
    @objc func toggleGridlines(_ sender: Any?) {
        canvas.showGrid.toggle()
        if canvas.showGrid && scrollView.magnification < 3 { setZoom(4) }
    }
    @objc func toggleStatusBar(_ sender: Any?) { statusBar.isHidden.toggle() }

    @objc func showResizeDialog(_ sender: Any?) {
        guard let w = window else { return }
        canvas.commitShape(); canvas.commitText()
        let d = ResizeDialog(size: canvas.transformTargetSize)
        d.run(on: w) { [weak self] sx, sy, kx, ky in self?.canvas.resizeSkew(sx: sx, sy: sy, skewX: kx, skewY: ky); _ = d }
    }

    @objc func showProperties(_ sender: Any?) {
        guard let w = window else { return }
        canvas.commitAll()
        let d = PropertiesDialog(size: canvas.bitmap.size)
        d.run(on: w, doc: paintDoc) { [weak self] wd, ht in self?.canvas.setCanvasSize(width: wd, height: ht, name: "影像內容"); _ = d }
    }

    @objc func selectTool(_ sender: NSMenuItem) {
        let tools: [Tool] = [.select, .pencil, .fill, .text, .eraser, .picker, .magnifier, .brush, .shape]
        settings.tool = tools[sender.tag]
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleRulers(_:)): item.state = scrollView.rulersVisible ? .on : .off
        case #selector(toggleGridlines(_:)): item.state = canvas.showGrid ? .on : .off
        case #selector(toggleStatusBar(_:)): item.state = statusBar.isHidden ? .off : .on
        case #selector(selectTool(_:)):
            let tools: [Tool] = [.select, .pencil, .fill, .text, .eraser, .picker, .magnifier, .brush, .shape]
            item.state = tools[item.tag] == settings.tool ? .on : .off
        case #selector(zoomIn(_:)): return scrollView.magnification < ZoomLevels.all.last! - 0.001
        case #selector(zoomOut(_:)): return scrollView.magnification > ZoomLevels.all.first! + 0.001
        default: break
        }
        return true
    }

    // Forward image/edit actions to the canvas when it isn't first responder (e.g. colour panel key).
    override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) { return true }
        return forwardable.contains(aSelector) && canvas != nil
    }
    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        forwardable.contains(aSelector) ? canvas : nil
    }
    private var forwardable: Set<Selector> {
        [#selector(CanvasView.rotateLeft(_:)), #selector(CanvasView.rotateRight(_:)), #selector(CanvasView.rotate180(_:)),
         #selector(CanvasView.flipVertical(_:)), #selector(CanvasView.flipHorizontal(_:)), #selector(CanvasView.cropToSelection(_:)),
         #selector(CanvasView.invertSelection(_:)), #selector(CanvasView.toggleTransparentSelection(_:)), #selector(CanvasView.pasteFromFile(_:))]
    }

    // MARK: Window delegate

    func windowDidBecomeKey(_ notification: Notification) {
        if NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.isVisible { editColors() }
    }
    func windowWillClose(_ notification: Notification) {
        if NSColorPanel.sharedColorPanelExists, PaintWindowController.colorOwner === self {
            NSColorPanel.shared.setTarget(nil); NSColorPanel.shared.setAction(nil)
        }
        canvas.airTimer?.invalidate()
    }
}
