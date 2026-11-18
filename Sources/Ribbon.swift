import AppKit

/// Flat toolbar button: icon (optionally with a title under it), highlighted when selected or hovered.
final class RibbonButton: NSControl {
    var image: NSImage? { didSet { needsDisplay = true } }
    var title: String { didSet { needsDisplay = true } }
    var isOn = false { didSet { needsDisplay = true } }
    var isEnabledLook = true { didSet { needsDisplay = true } }
    var big: Bool
    var dropMenu: NSMenu?           // shown when clicking the lower (label) part, or whole button if `menuOnly`
    var menuOnly = false
    var onClick: (() -> Void)?
    private var hovering = false
    private var pressed = false

    init(title: String, image: NSImage?, big: Bool = false, tooltip: String? = nil) {
        self.title = title; self.image = image; self.big = big
        super.init(frame: .zero)
        toolTip = tooltip ?? title
        translatesAutoresizingMaskIntoConstraints = false
        let size = big ? NSSize(width: 50, height: 66) : (title.isEmpty ? NSSize(width: 24, height: 22) : NSSize(width: 70, height: 22))
        widthAnchor.constraint(equalToConstant: size.width).isActive = true
        heightAnchor.constraint(equalToConstant: size.height).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with e: NSEvent) {
        guard isEnabledLook else { return }
        let p = convert(e.locationInWindow, from: nil)
        if let m = dropMenu, menuOnly || (big && p.y > bounds.height - 26) || (!big && p.x > bounds.width - 12) {
            pressed = true; needsDisplay = true
            m.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 2), in: self)
            pressed = false; needsDisplay = true
            return
        }
        pressed = true; needsDisplay = true
        // Simple tracking loop
        var inside = true
        while let ev = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            inside = bounds.contains(convert(ev.locationInWindow, from: nil))
            pressed = inside; needsDisplay = true
            if ev.type == .leftMouseUp { break }
        }
        pressed = false; needsDisplay = true
        if inside { onClick?() }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        if isOn || pressed || hovering {
            let path = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
            let accent = NSColor.controlAccentColor
            (pressed ? accent.withAlphaComponent(0.38) : isOn ? accent.withAlphaComponent(0.25) : NSColor.labelColor.withAlphaComponent(0.08)).setFill()
            path.fill()
            if isOn { accent.withAlphaComponent(0.7).setStroke(); path.lineWidth = 1; path.stroke() }
        }
        let fg = isEnabledLook ? NSColor.labelColor : NSColor.tertiaryLabelColor
        let font = NSFont.systemFont(ofSize: 11)
        var titleText = title
        if dropMenu != nil && !menuOnly && big { titleText += " ▾" } else if dropMenu != nil && menuOnly { titleText += big ? " ▾" : "" }
        if big {
            if let img = image { drawImage(img, in: NSRect(x: (bounds.width - 28) / 2, y: 6, width: 28, height: 28), color: fg) }
            let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineBreakMode = .byWordWrapping
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fg, .paragraphStyle: para]
            (titleText as NSString).draw(in: NSRect(x: 0, y: 38, width: bounds.width, height: 28), withAttributes: attrs)
        } else {
            var x: CGFloat = 4
            if let img = image {
                drawImage(img, in: NSRect(x: title.isEmpty ? (bounds.width - 16) / 2 : 4, y: (bounds.height - 16) / 2, width: 16, height: 16), color: fg)
                x = 24
            }
            if !title.isEmpty {
                (titleText as NSString).draw(at: NSPoint(x: x, y: (bounds.height - 14) / 2), withAttributes: [.font: font, .foregroundColor: fg])
            }
            if dropMenu != nil && !menuOnly {
                ("▾" as NSString).draw(at: NSPoint(x: bounds.width - 11, y: 4), withAttributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: fg])
            }
        }
    }

    private func drawImage(_ img: NSImage, in rect: NSRect, color: NSColor) {
        // Fit preserving aspect.
        let s = img.size
        let scale = min(rect.width / max(s.width, 1), rect.height / max(s.height, 1), img.isTemplate ? 10 : 1)
        let w = s.width * scale, h = s.height * scale
        let dst = NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
        if img.isTemplate {
            let tinted = NSImage(size: s, flipped: false) { rr in
                img.draw(in: rr); color.set(); rr.fill(using: .sourceAtop); return true
            }
            tinted.draw(in: dst, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            img.draw(in: dst, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}

/// A labelled group in the ribbon.
final class RibbonGroup: NSView {
    init(title: String, content: NSView) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        let sep = NSBox(); sep.boxType = .separator; sep.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content); addSubview(label); addSubview(sep)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            content.trailingAnchor.constraint(equalTo: sep.leadingAnchor, constant: -6),
            content.bottomAnchor.constraint(lessThanOrEqualTo: label.topAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: sep.leadingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            sep.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            sep.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            sep.trailingAnchor.constraint(equalTo: trailingAnchor),
            sep.widthAnchor.constraint(equalToConstant: 1),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Colour 1 / colour 2 swatch button.
final class ColorSlotView: NSControl {
    var color: NSColor = .black { didSet { needsDisplay = true } }
    var isOn = false { didSet { needsDisplay = true } }
    let label: String
    var onClick: (() -> Void)?
    init(label: String) {
        self.label = label
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 46).isActive = true
        heightAnchor.constraint(equalToConstant: 66).isActive = true
        toolTip = label
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func draw(_ dirtyRect: NSRect) {
        if isOn {
            let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4)
            NSColor.controlAccentColor.withAlphaComponent(0.25).setFill(); p.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.7).setStroke(); p.stroke()
        }
        let sw = NSRect(x: (bounds.width - 28) / 2, y: 6, width: 28, height: 28)
        color.setFill(); sw.fill()
        NSColor.gray.setStroke(); NSBezierPath(rect: sw.insetBy(dx: 0.5, dy: 0.5)).stroke()
        let para = NSMutableParagraphStyle(); para.alignment = .center
        (label as NSString).draw(in: NSRect(x: 0, y: 38, width: bounds.width, height: 28),
                                 withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor, .paragraphStyle: para])
    }
}

/// 2 × 14 colour palette.
final class PaletteView: NSView {
    var onPick: ((NSColor, Bool) -> Void)?
    static let cell: CGFloat = 19
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Self.cell * 14 + 1).isActive = true
        heightAnchor.constraint(equalToConstant: Self.cell * 2 + 1).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        for (i, c) in paletteColors.enumerated() {
            let r = NSRect(x: CGFloat(i % 14) * Self.cell + 1, y: CGFloat(i / 14) * Self.cell + 1, width: Self.cell - 3, height: Self.cell - 3)
            c.setFill(); r.fill()
            NSColor.gray.setStroke(); NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5)).stroke()
        }
    }
    private func index(_ e: NSEvent) -> Int? {
        let p = convert(e.locationInWindow, from: nil)
        let col = Int(p.x / Self.cell), row = Int(p.y / Self.cell)
        guard col >= 0, col < 14, row >= 0, row < 2 else { return nil }
        return row * 14 + col
    }
    override func mouseDown(with e: NSEvent) {
        if let i = index(e) { onPick?(paletteColors[i], e.modifierFlags.contains(.control)) }
    }
    override func rightMouseDown(with e: NSEvent) { if let i = index(e) { onPick?(paletteColors[i], true) } }
}

/// The whole Paint-style ribbon.
final class RibbonView: NSView {
    let settings: ToolSettings
    weak var controller: PaintWindowController?
    private var toolButtons: [Tool: RibbonButton] = [:]
    private var shapeButtons: [ShapeKind: RibbonButton] = [:]
    private var selectButton: RibbonButton!
    private var brushButton: RibbonButton!
    private var sizeButton: RibbonButton!
    private var outlineButton: RibbonButton!
    private var fillButton: RibbonButton!
    private var slot1: ColorSlotView!
    private var slot2: ColorSlotView!
    private var transparentItem: NSMenuItem!
    private var selectModeItems: [NSMenuItem] = []
    private var brushItems: [NSMenuItem] = []
    private(set) var paletteView: PaletteView?

    init(settings: ToolSettings, controller: PaintWindowController) {
        self.settings = settings
        self.controller = controller
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build()
        settings.observe { [weak self] _ in self?.refresh() }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        NSColor.separatorColor.setFill(); NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    private func item(_ title: String, _ sel: Selector, image: String? = nil, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        if let image { i.image = Icons.symbol(image, size: 14) }
        return i
    }

    private func vstack(_ views: [NSView], spacing: CGFloat = 0) -> NSStackView {
        let s = NSStackView(views: views); s.orientation = .vertical; s.alignment = .leading; s.spacing = spacing; return s
    }
    private func hstack(_ views: [NSView], spacing: CGFloat = 2) -> NSStackView {
        let s = NSStackView(views: views); s.orientation = .horizontal; s.alignment = .top; s.spacing = spacing; return s
    }

    private func build() {
        let c = controller!
        // Clipboard
        let paste = RibbonButton(title: "貼上", image: Icons.symbol("doc.on.clipboard", size: 22), big: true)
        paste.onClick = { c.send(#selector(CanvasView.paste(_:))) }
        let pasteMenu = NSMenu()
        pasteMenu.addItem(item("貼上", #selector(CanvasView.paste(_:))))
        pasteMenu.addItem(item("貼上來源…", #selector(CanvasView.pasteFromFile(_:))))
        paste.dropMenu = pasteMenu
        let cut = RibbonButton(title: "剪下", image: Icons.symbol("scissors"))
        cut.onClick = { c.send(#selector(CanvasView.cut(_:))) }
        let copy = RibbonButton(title: "複製", image: Icons.symbol("doc.on.doc"))
        copy.onClick = { c.send(#selector(CanvasView.copy(_:))) }
        let clip = hstack([paste, vstack([cut, copy], spacing: 1)])

        // Image
        selectButton = RibbonButton(title: "選取", image: Icons.symbol("rectangle.dashed", size: 22), big: true)
        selectButton.onClick = { [unowned self] in self.settings.tool = .select }
        let selMenu = NSMenu()
        let rectItem = NSMenuItem(title: "矩形選取", action: #selector(menuSelectRect), keyEquivalent: ""); rectItem.target = self
        rectItem.image = Icons.symbol("rectangle.dashed", size: 14)
        let freeItem = NSMenuItem(title: "任意形狀選取", action: #selector(menuSelectFree), keyEquivalent: ""); freeItem.target = self
        freeItem.image = Icons.symbol("lasso", size: 14)
        selectModeItems = [rectItem, freeItem]
        selMenu.addItem(rectItem); selMenu.addItem(freeItem); selMenu.addItem(.separator())
        selMenu.addItem(item("全選", #selector(CanvasView.selectAll(_:))))
        selMenu.addItem(item("反向選取", #selector(CanvasView.invertSelection(_:))))
        selMenu.addItem(item("刪除", #selector(CanvasView.delete(_:))))
        transparentItem = NSMenuItem(title: "透明選取", action: #selector(menuTransparent), keyEquivalent: ""); transparentItem.target = self
        selMenu.addItem(transparentItem)
        selectButton.dropMenu = selMenu
        let crop = RibbonButton(title: "裁切", image: Icons.symbol("crop"))
        crop.onClick = { c.send(#selector(CanvasView.cropToSelection(_:))) }
        let resize = RibbonButton(title: "調整大小", image: Icons.symbol("arrow.up.left.and.arrow.down.right"))
        resize.onClick = { c.showResizeDialog(nil) }
        let rotate = RibbonButton(title: "旋轉", image: Icons.symbol("rotate.right"))
        let rotMenu = NSMenu()
        rotMenu.addItem(item("向右旋轉 90°", #selector(CanvasView.rotateRight(_:)), image: "rotate.right"))
        rotMenu.addItem(item("向左旋轉 90°", #selector(CanvasView.rotateLeft(_:)), image: "rotate.left"))
        rotMenu.addItem(item("旋轉 180°", #selector(CanvasView.rotate180(_:)), image: "arrow.clockwise"))
        rotMenu.addItem(item("垂直翻轉", #selector(CanvasView.flipVertical(_:)), image: "arrow.up.and.down.righttriangle.up.righttriangle.down"))
        rotMenu.addItem(item("水平翻轉", #selector(CanvasView.flipHorizontal(_:)), image: "arrow.left.and.right.righttriangle.left.righttriangle.right"))
        rotate.dropMenu = rotMenu; rotate.menuOnly = true
        let imageGroup = hstack([selectButton, vstack([crop, resize, rotate], spacing: 1)])

        // Tools
        let toolDefs: [(Tool, String, String)] = [(.pencil, "pencil", "鉛筆"), (.fill, "drop.fill", "填入色彩"), (.text, "character", "文字"),
                                                  (.eraser, "eraser", "橡皮擦"), (.picker, "eyedropper", "色彩選擇工具"), (.magnifier, "magnifyingglass", "放大鏡")]
        var tb: [RibbonButton] = []
        for (t, sym, name) in toolDefs {
            let b = RibbonButton(title: "", image: Icons.symbol(sym), tooltip: name)
            b.onClick = { [unowned self] in self.settings.tool = t }
            toolButtons[t] = b; tb.append(b)
        }
        let tools = vstack([hstack(Array(tb[0..<3])), hstack(Array(tb[3..<6]))], spacing: 2)

        // Brushes
        brushButton = RibbonButton(title: "筆刷", image: Icons.symbol("paintbrush.pointed", size: 22), big: true)
        brushButton.onClick = { [unowned self] in self.settings.tool = .brush }
        let brushMenu = NSMenu()
        for k in BrushKind.allCases {
            let mi = NSMenuItem(title: k.title, action: #selector(menuBrush(_:)), keyEquivalent: "")
            mi.target = self; mi.tag = k.rawValue; mi.image = Icons.brushPreview(k)
            brushMenu.addItem(mi); brushItems.append(mi)
        }
        brushButton.dropMenu = brushMenu

        // Shapes gallery
        var rows: [NSView] = []
        var row: [NSView] = []
        for k in ShapeKind.allCases {
            let b = RibbonButton(title: "", image: Icons.shape(k), tooltip: k.title)
            b.onClick = { [unowned self] in self.settings.shape = k; self.settings.tool = .shape }
            shapeButtons[k] = b
            row.append(b)
            if row.count == 8 { rows.append(hstack(row, spacing: 0)); row = [] }
        }
        if !row.isEmpty { rows.append(hstack(row, spacing: 0)) }
        let gallery = vstack(rows, spacing: 0)
        outlineButton = RibbonButton(title: "外框", image: Icons.symbol("square"))
        let om = NSMenu()
        for (i, t) in ["無外框", "單色"].enumerated() {
            let mi = NSMenuItem(title: t, action: #selector(menuOutline(_:)), keyEquivalent: ""); mi.target = self; mi.tag = i; om.addItem(mi)
        }
        outlineButton.dropMenu = om; outlineButton.menuOnly = true
        fillButton = RibbonButton(title: "填滿", image: Icons.symbol("square.fill"))
        let fm = NSMenu()
        for (i, t) in ["無填滿", "單色"].enumerated() {
            let mi = NSMenuItem(title: t, action: #selector(menuFill(_:)), keyEquivalent: ""); mi.target = self; mi.tag = i; fm.addItem(mi)
        }
        fillButton.dropMenu = fm; fillButton.menuOnly = true
        let shapes = hstack([gallery, vstack([outlineButton, fillButton], spacing: 2)], spacing: 6)

        // Size
        sizeButton = RibbonButton(title: "大小", image: Icons.symbol("line.3.horizontal", size: 22), big: true)
        sizeButton.menuOnly = true
        sizeButton.dropMenu = NSMenu()

        // Colours
        slot1 = ColorSlotView(label: "色彩 1")
        slot1.onClick = { [unowned self] in self.settings.activeSlot = 1 }
        slot2 = ColorSlotView(label: "色彩 2")
        slot2.onClick = { [unowned self] in self.settings.activeSlot = 2 }
        let palette = PaletteView()
        paletteView = palette
        palette.onPick = { [unowned self] color, right in
            if right { self.settings.color2 = color } else { self.settings.activeColor = color }
        }
        let edit = RibbonButton(title: "編輯色彩", image: Icons.symbol("paintpalette", size: 22), big: true)
        edit.onClick = { c.editColors() }
        let colors = hstack([slot1, slot2, palette, edit], spacing: 4)

        let groups = [RibbonGroup(title: "剪貼簿", content: clip), RibbonGroup(title: "影像", content: imageGroup),
                      RibbonGroup(title: "工具", content: tools), RibbonGroup(title: "筆刷", content: brushButton),
                      RibbonGroup(title: "圖形", content: shapes), RibbonGroup(title: "大小", content: sizeButton),
                      RibbonGroup(title: "色彩", content: colors)]
        let bar = NSStackView(views: groups)
        bar.orientation = .horizontal; bar.alignment = .top; bar.spacing = 0
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            bar.topAnchor.constraint(equalTo: topAnchor),
            bar.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 92),
        ])
        for g in groups { g.heightAnchor.constraint(equalTo: bar.heightAnchor).isActive = true }
    }

    @objc private func menuSelectRect() { settings.selectMode = .rect; settings.tool = .select }
    @objc private func menuSelectFree() { settings.selectMode = .freeform; settings.tool = .select }
    @objc private func menuTransparent() { settings.transparentSelection.toggle() }
    @objc private func menuBrush(_ s: NSMenuItem) { settings.brush = BrushKind(rawValue: s.tag)!; settings.tool = .brush }
    @objc private func menuOutline(_ s: NSMenuItem) { settings.outline = s.tag == 1 }
    @objc private func menuFill(_ s: NSMenuItem) { settings.fill = s.tag == 1 }
    @objc private func menuSize(_ s: NSMenuItem) {
        if let c = settings.sizeCategory { settings.setSizeIndex(s.tag, for: c) }
    }

    func toolButton(_ t: Tool) -> RibbonButton? { toolButtons[t] }
    func shapeButton(_ k: ShapeKind) -> RibbonButton? { shapeButtons[k] }

    func refresh() {
        let t = settings.tool
        for (k, b) in toolButtons { b.isOn = k == t }
        for (k, b) in shapeButtons { b.isOn = t == .shape && k == settings.shape }
        selectButton.isOn = t == .select
        selectButton.image = Icons.symbol(settings.selectMode == .rect ? "rectangle.dashed" : "lasso", size: 22)
        selectModeItems[0].state = settings.selectMode == .rect ? .on : .off
        selectModeItems[1].state = settings.selectMode == .freeform ? .on : .off
        transparentItem.state = settings.transparentSelection ? .on : .off
        brushButton.isOn = t == .brush
        brushButton.image = Icons.brushPreview(settings.brush)
        brushButton.toolTip = settings.brush.title
        for mi in brushItems { mi.state = mi.tag == settings.brush.rawValue ? .on : .off }
        let shapeTool = t == .shape
        outlineButton.isEnabledLook = shapeTool; fillButton.isEnabledLook = shapeTool
        outlineButton.title = settings.outline ? "外框" : "無外框"
        outlineButton.image = Icons.symbol(settings.outline ? "square" : "square.dashed")
        fillButton.title = settings.fill ? "填滿" : "無填滿"
        fillButton.image = Icons.symbol(settings.fill ? "square.fill" : "square.dashed")
        outlineButton.dropMenu?.items.forEach { $0.state = ($0.tag == 1) == settings.outline ? .on : .off }
        fillButton.dropMenu?.items.forEach { $0.state = ($0.tag == 1) == settings.fill ? .on : .off }

        // Size menu depends on the tool.
        let m = sizeButton.dropMenu!
        m.removeAllItems()
        if let cat = settings.sizeCategory {
            sizeButton.isEnabledLook = true
            for (i, px) in ToolSettings.sizes(cat).enumerated() {
                let mi = NSMenuItem(title: "\(px) 像素", action: #selector(menuSize(_:)), keyEquivalent: "")
                mi.target = self; mi.tag = i
                mi.image = Icons.sizePreview(cat == .airbrush ? px / 4 : px)
                mi.state = i == settings.sizeIndex(cat) ? .on : .off
                m.addItem(mi)
            }
            let px = settings.size(cat)
            sizeButton.image = Icons.sizePreview(cat == .airbrush ? px / 4 : min(px, 12), width: 30)
        } else {
            sizeButton.isEnabledLook = false
            sizeButton.image = Icons.symbol("line.3.horizontal", size: 22)
        }

        slot1.color = settings.color1; slot2.color = settings.color2
        slot1.isOn = settings.activeSlot == 1; slot2.isOn = settings.activeSlot == 2
    }
}

/// Contextual text formatting bar shown while the text tool is active.
final class TextBar: NSView, NSComboBoxDelegate {
    let settings: ToolSettings
    private let fontPopup = NSPopUpButton()
    private let sizeBox = NSComboBox()
    private let boldB = NSButton(), italicB = NSButton(), underB = NSButton()
    private let bgSeg = NSSegmentedControl(labels: ["透明", "不透明"], trackingMode: .selectOne, target: nil, action: nil)

    init(settings: ToolSettings) {
        self.settings = settings
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(labelWithString: "文字工具：")
        title.font = .boldSystemFont(ofSize: 12)
        fontPopup.addItems(withTitles: NSFontManager.shared.availableFontFamilies)
        fontPopup.target = self; fontPopup.action = #selector(fontChanged)
        fontPopup.controlSize = .small; fontPopup.font = .systemFont(ofSize: 11)
        fontPopup.widthAnchor.constraint(equalToConstant: 200).isActive = true
        sizeBox.addItems(withObjectValues: [8, 9, 10, 11, 12, 14, 16, 18, 20, 22, 24, 26, 28, 36, 48, 72].map { "\($0)" })
        sizeBox.target = self; sizeBox.action = #selector(sizeChanged)
        sizeBox.delegate = self
        sizeBox.controlSize = .small; sizeBox.font = .systemFont(ofSize: 11)
        sizeBox.widthAnchor.constraint(equalToConstant: 56).isActive = true
        for (b, sym, tip) in [(boldB, "bold", "粗體"), (italicB, "italic", "斜體"), (underB, "underline", "底線")] {
            b.setButtonType(.pushOnPushOff); b.bezelStyle = .texturedRounded
            b.image = Icons.symbol(sym, size: 12); b.imagePosition = .imageOnly
            b.target = self; b.action = #selector(styleChanged); b.toolTip = tip
        }
        bgSeg.target = self; bgSeg.action = #selector(bgChanged)
        bgSeg.controlSize = .small
        let fontLabel = NSTextField(labelWithString: "字型"), sizeLabel = NSTextField(labelWithString: "大小"), bgLabel = NSTextField(labelWithString: "背景")
        [fontLabel, sizeLabel, bgLabel].forEach { $0.font = .systemFont(ofSize: 11); $0.textColor = .secondaryLabelColor }
        let s = NSStackView(views: [title, fontLabel, fontPopup, sizeLabel, sizeBox, boldB, italicB, underB, bgLabel, bgSeg])
        s.orientation = .horizontal; s.spacing = 6
        s.setCustomSpacing(14, after: underB)
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        NSLayoutConstraint.activate([
            s.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            s.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 32),
        ])
        refresh()
        settings.observe { [weak self] c in if c == .text || c == .tool { self?.refresh() } }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill(); bounds.fill()
        NSColor.separatorColor.setFill(); NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    func refresh() {
        if fontPopup.titleOfSelectedItem != settings.fontFamily { fontPopup.selectItem(withTitle: settings.fontFamily) }
        let sz = settings.fontSize == settings.fontSize.rounded() ? "\(Int(settings.fontSize))" : "\(settings.fontSize)"
        if sizeBox.stringValue != sz { sizeBox.stringValue = sz }
        boldB.state = settings.bold ? .on : .off
        italicB.state = settings.italic ? .on : .off
        underB.state = settings.underline ? .on : .off
        bgSeg.selectedSegment = settings.textOpaque ? 1 : 0
    }

    @objc private func fontChanged() { if let t = fontPopup.titleOfSelectedItem { settings.fontFamily = t } }
    @objc private func sizeChanged() {
        if let v = Double(sizeBox.stringValue), v >= 1, v <= 500 { settings.fontSize = CGFloat(v) } else { refresh() }
    }
    func comboBoxSelectionDidChange(_ notification: Notification) {
        if let v = sizeBox.objectValueOfSelectedItem as? String, let d = Double(v) { settings.fontSize = CGFloat(d) }
    }
    @objc private func styleChanged() {
        settings.bold = boldB.state == .on; settings.italic = italicB.state == .on; settings.underline = underB.state == .on
    }
    @objc private func bgChanged() { settings.textOpaque = bgSeg.selectedSegment == 1 }
}
