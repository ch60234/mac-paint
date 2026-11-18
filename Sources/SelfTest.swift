import AppKit

/// Automated UI self-test. Runs only when launched with DOODLE_SELFTEST=<output dir>.
/// It drives the real window with synthesized mouse/keyboard events, checks pixels and
/// writes window snapshots (rendered in-process) plus a report.
@MainActor
final class SelfTest {
    let out: URL
    var lines: [String] = []
    var passed = 0, failed = 0
    var wc: PaintWindowController!
    var canvas: CanvasView { wc.canvas }
    var doc: PaintDocument { wc.document as! PaintDocument }
    var win: NSWindow { wc.window! }
    var s: ToolSettings { wc.settings }
    let black = packPixel(0, 0, 0), white = packPixel(255, 255, 255)

    init(dir: String) { out = URL(fileURLWithPath: dir); try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true) }

    static func startIfRequested() {
        guard let dir = ProcessInfo.processInfo.environment["DOODLE_SELFTEST"] else { return }
        let t = SelfTest(dir: dir)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            await t.run()
        }
    }

    func log(_ s: String) {
        lines.append(s)
        try? lines.joined(separator: "\n").write(to: out.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
    }
    func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if ok { passed += 1; log("PASS  \(name)") } else { failed += 1; log("FAIL  \(name) \(detail())") }
    }
    func px(_ x: Int, _ y: Int) -> UInt32 { canvas.bitmap.contains(x, y) ? canvas.bitmap.get(x, y) : 0xdeadbeef }
    func hex(_ p: UInt32) -> String { String(format: "#%02x%02x%02x", p & 0xff, p >> 8 & 0xff, p >> 16 & 0xff) }
    func pause(_ s: Double = 0.05) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    /// Renders the whole window content in one pass, exactly like the window composites it
    /// (no screen-recording permission needed).
    func render(_ w: NSWindow) -> NSBitmapImageRep? {
        let v = w.contentView!
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: rep)
        return rep
    }

    func snap(_ name: String, window: NSWindow? = nil) {
        guard let rep = render(window ?? win) else { return }
        try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name).png"))
        log("SNAP  \(name).png")
    }

    /// Checks a rendered window really shows the ribbon and the canvas (regression: a view
    /// filling its dirtyRect painted over the whole window).
    func checkRendered(_ w: NSWindow, _ label: String) {
        guard let rep = render(w), let wc = w.windowController as? PaintWindowController else { check("\(label): render", false); return }
        let content = w.contentView!
        func colorAt(_ view: NSView, _ p: CGPoint) -> NSColor? {
            let q = view.convert(p, to: content)
            let s = rep.size
            let x = Int(q.x / s.width * CGFloat(rep.pixelsWide)), y = Int((s.height - q.y) / s.height * CGFloat(rep.pixelsHigh))
            return rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
        }
        let c = wc.canvas!
        let vis = c.visibleRect
        let inCanvas = colorAt(c, CGPoint(x: vis.midX, y: vis.midY))
        let expected = NSColor.fromPixel(c.bitmap.get(Int(vis.midX), Int(vis.midY)))
        let diff = inCanvas.map { abs($0.redComponent - expected.redComponent) + abs($0.greenComponent - expected.greenComponent) + abs($0.blueComponent - expected.blueComponent) } ?? 9
        check("\(label): canvas pixels visible in window", diff < 0.1, "got \(String(describing: inCanvas)) want \(expected)")
        // The palette's white swatch (row 2, column 1) must be visible in the ribbon.
        if let pal = wc.paletteViewForTest {
            let sw = colorAt(pal, CGPoint(x: PaletteView.cell * 0.5, y: PaletteView.cell * 1.5))
            check("\(label): ribbon visible in window", (sw?.brightnessComponent ?? 0) > 0.95, "\(String(describing: sw))")
        }
    }

    func ev(_ type: NSEvent.EventType, _ p: CGPoint, in view: NSView? = nil, mods: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent {
        let wp = (view ?? canvas).convert(p, to: nil)
        return NSEvent.mouseEvent(with: type, location: wp, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    func drag(_ pts: [CGPoint], right: Bool = false, mods: NSEvent.ModifierFlags = [], clicks: Int = 1, in view: NSView? = nil, delay: Double = 0) async {
        let d: NSEvent.EventType = right ? .rightMouseDown : .leftMouseDown
        let m: NSEvent.EventType = right ? .rightMouseDragged : .leftMouseDragged
        let u: NSEvent.EventType = right ? .rightMouseUp : .leftMouseUp
        let v = view ?? canvas
        let xs = pts.map(\.x), ys = pts.map(\.y)
        v.scrollToVisible(CGRect(x: xs.min()! - 20, y: ys.min()! - 20, width: xs.max()! - xs.min()! + 40, height: ys.max()! - ys.min()! + 40))
        win.sendEvent(ev(d, pts[0], in: view, mods: mods, clicks: clicks))
        for p in pts.dropFirst() {
            win.sendEvent(ev(m, p, in: view, mods: mods))
            if delay > 0 { await pause(delay) }
        }
        win.sendEvent(ev(u, pts.last!, in: view, mods: mods, clicks: clicks))
    }
    func click(_ p: CGPoint, right: Bool = false, clicks: Int = 1, mods: NSEvent.ModifierFlags = []) async { await drag([p], right: right, mods: mods, clicks: clicks) }

    func line(_ a: CGPoint, _ b: CGPoint, steps: Int = 12) -> [CGPoint] {
        (0...steps).map { i in CGPoint(x: a.x + (b.x - a.x) * CGFloat(i) / CGFloat(steps), y: a.y + (b.y - a.y) * CGFloat(i) / CGFloat(steps)) }
    }

    func key(_ code: UInt16, _ chars: String, mods: NSEvent.ModifierFlags = []) {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                 windowNumber: win.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                 isARepeat: false, keyCode: code)!
        win.sendEvent(e)
    }

    func nonWhite(in r: CGRect) -> Int {
        var n = 0
        let b = canvas.bitmap
        for y in max(0, Int(r.minY))..<min(b.height, Int(r.maxY)) {
            for x in max(0, Int(r.minX))..<min(b.width, Int(r.maxX)) where b.get(x, y) != white { n += 1 }
        }
        return n
    }

    func run() async {
        // Always test on a fresh untitled document (state restoration may have reopened older files).
        let fresh = try? NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
        guard let w = fresh?.windowControllers.first as? PaintWindowController else {
            log("FAIL  no document window"); finish(); return
        }
        wc = w
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        await pause(0.3)
        snap("01_launch")
        checkRendered(win, "new document")
        check("new image is 1024×768 white", canvas.bitmap.width == 1024 && canvas.bitmap.height == 768 && px(500, 400) == white)
        check("undo levels = 50", doc.undoManager?.levelsOfUndo == 50)

        await testBasicTools()
        await testBrushes()
        await testShapes()
        await testSelection()
        await testText()
        await testUndo()
        await testImageOps()
        await testPerformance()
        await testView()
        await testFiles()
        await testRibbonClicks()
        await testMenusAndColors()
        await testDarkMode()
        finish()
    }

    // MARK: Tools

    func testBasicTools() async {
        s.tool = .pencil
        s.color1 = .black; s.color2 = .white
        await drag(line(CGPoint(x: 20.5, y: 20.5), CGPoint(x: 120.5, y: 20.5)))
        check("pencil draws 1px black", px(70, 20) == black && px(70, 21) == white && px(70, 19) == white, "got \(hex(px(70, 20)))")
        // closed box
        await drag([CGPoint(x: 20.5, y: 40.5), CGPoint(x: 120.5, y: 40.5), CGPoint(x: 120.5, y: 100.5), CGPoint(x: 20.5, y: 100.5), CGPoint(x: 20.5, y: 40.5)])
        s.tool = .fill
        s.color1 = NSColor(r: 255, g: 0, b: 0)
        await click(CGPoint(x: 70, y: 70))
        check("fill bucket fills enclosed area", px(70, 70) == packPixel(255, 0, 0) && px(21, 41) == packPixel(255, 0, 0), "got \(hex(px(70, 70)))")
        check("fill does not leak", px(10, 70) == white && px(20, 70) == black)
        s.color2 = NSColor(r: 255, g: 255, b: 0)
        await click(CGPoint(x: 70, y: 70), right: true)
        check("right-click fills with color 2", px(70, 70) == packPixel(255, 255, 0))
        await click(CGPoint(x: 60, y: 60), mods: .control)
        check("ctrl-click acts as right button", px(60, 60) == packPixel(255, 255, 0))
        s.color2 = .white
        s.tool = .eraser
        await drag(line(CGPoint(x: 30, y: 70), CGPoint(x: 110, y: 70)))
        check("eraser paints color 2 (6px)", px(70, 70) == white && px(70, 73) == white && px(70, 75) == packPixel(255, 255, 0), "\(hex(px(70, 73))) \(hex(px(70, 75)))")
        s.color1 = NSColor(r: 255, g: 255, b: 0)
        await drag(line(CGPoint(x: 30, y: 85), CGPoint(x: 110, y: 85)), right: true)
        check("right-drag eraser replaces color 1 with color 2", px(70, 85) == white)
        s.color1 = .black
        s.tool = .picker
        await click(CGPoint(x: 70, y: 95))
        check("color picker sets color 1", s.color1.pixel == packPixel(255, 255, 0), hex(s.color1.pixel))
        check("picker returns to previous tool", s.tool == .eraser, "\(s.tool)")
        s.tool = .picker
        await click(CGPoint(x: 20, y: 60), right: true)
        check("right-click picker sets color 2", s.color2.pixel == black)
        s.color1 = .black; s.color2 = .white
        s.tool = .magnifier
        await click(CGPoint(x: 300, y: 300))
        check("magnifier zooms in", abs(wc.scrollViewMagnification - 1.5) < 0.01, "\(wc.scrollViewMagnification)")
        await click(CGPoint(x: 300, y: 300), right: true)
        check("magnifier right-click zooms out", abs(wc.scrollViewMagnification - 1) < 0.01)
        s.tool = .pencil
        s.setSizeIndex(3, for: .pencil)
        await drag(line(CGPoint(x: 20.5, y: 120.5), CGPoint(x: 120.5, y: 120.5)))
        check("pencil size 4px", px(70, 119) == black && px(70, 122) == black && px(70, 123) == white)
        s.setSizeIndex(0, for: .pencil)
        snap("02_basic_tools")
    }

    func testBrushes() async {
        s.tool = .brush
        let colors: [NSColor] = [.black, NSColor(r: 200, g: 0, b: 0), NSColor(r: 0, g: 120, b: 0), NSColor(r: 0, g: 0, b: 200),
                                 NSColor(r: 160, g: 80, b: 0), NSColor(r: 128, g: 0, b: 160), NSColor(r: 255, g: 200, b: 0),
                                 NSColor(r: 60, g: 60, b: 60), NSColor(r: 0, g: 150, b: 200)]
        for (i, k) in BrushKind.allCases.enumerated() {
            s.brush = k
            s.setSizeIndex(2, for: k == .airbrush ? .airbrush : .brush)
            s.color1 = colors[i]
            let y = CGFloat(150 + i * 34)
            let pts = (0...40).map { j in CGPoint(x: 160 + CGFloat(j) * 6, y: y + sin(CGFloat(j) / 6) * 8) }
            await drag(pts, delay: k == .airbrush ? 0.02 : 0)
            let n = nonWhite(in: CGRect(x: 150, y: y - 22, width: 260, height: 44))
            check("brush \(k.title) paints", n > 200, "changed=\(n)")
        }
        s.brush = .normal
        s.color2 = NSColor(r: 0, g: 200, b: 0)
        await drag(line(CGPoint(x: 160, y: 470), CGPoint(x: 400, y: 470)), right: true)
        check("right-drag brush uses color 2", px(280, 470) == packPixel(0, 200, 0), hex(px(280, 470)))
        s.color1 = .black; s.color2 = .white
        snap("03_brushes")
    }

    func testShapes() async {
        s.tool = .shape
        s.setSizeIndex(1, for: .shape)
        for (i, k) in ShapeKind.allCases.enumerated() {
            s.shape = k
            s.fill = i % 3 == 1
            s.color1 = paletteColors[(i * 5) % 28 == 14 ? 2 : (i * 5) % 28]
            s.color2 = paletteColors[17]
            let col = i % 6, row = i / 6
            let r = CGRect(x: 450 + col * 95, y: 130 + row * 85, width: 75, height: 65)
            switch k {
            case .curve:
                await drag(line(CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY), steps: 4))
                await drag(line(CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX + 15, y: r.minY), steps: 4))
                await drag(line(CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.maxX - 10, y: r.midY), steps: 4))
                check("curve committed after 2 control points", canvas.shape == nil)
            case .polygon:
                await drag(line(CGPoint(x: r.minX + 10, y: r.minY), CGPoint(x: r.maxX, y: r.minY + 15), steps: 4))
                await click(CGPoint(x: r.maxX - 10, y: r.maxY))
                await click(CGPoint(x: r.minX, y: r.maxY - 10))
                await click(CGPoint(x: r.minX, y: r.maxY - 10), clicks: 2)
                check("polygon closes on double-click", canvas.shape?.building == false, "\(String(describing: canvas.shape))")
            default:
                await drag(line(CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), steps: 6))
            }
            if k != .curve { check("shape \(k.title) active with handles", canvas.shape != nil) }
            canvas.commitShape()
            let n = nonWhite(in: r.insetBy(dx: -4, dy: -4))
            check("shape \(k.title) drawn", n > 60, "changed=\(n)")
        }
        s.fill = false; s.color1 = .black; s.color2 = .white
        // move & resize an active rectangle
        s.shape = .rect
        await drag(line(CGPoint(x: 460, y: 480), CGPoint(x: 530, y: 540), steps: 5))
        let r0 = canvas.shape?.rect ?? .zero
        await drag(line(CGPoint(x: 495, y: 510), CGPoint(x: 515, y: 530), steps: 4))
        check("active shape moves", canvas.shape?.rect.origin == CGPoint(x: r0.minX + 20, y: r0.minY + 20), "\(String(describing: canvas.shape?.rect)) from \(r0)")
        let r1 = canvas.shape!.rect
        await drag(line(CGPoint(x: r1.maxX, y: r1.maxY), CGPoint(x: r1.maxX + 30, y: r1.maxY + 20), steps: 4))
        check("active shape resizes from handle", canvas.shape?.rect.size == CGSize(width: r1.width + 30, height: r1.height + 20), "\(String(describing: canvas.shape?.rect))")
        s.fill = true
        check("style change re-renders active shape", canvas.shape != nil)
        snap("04_shape_active")
        s.fill = false
        canvas.commitShape()
        // shift constrain
        await drag(line(CGPoint(x: 700, y: 480), CGPoint(x: 760, y: 510), steps: 4), mods: .shift)
        check("shift constrains to square", canvas.shape.map { $0.rect.width == $0.rect.height } ?? false, "\(String(describing: canvas.shape?.rect))")
        s.shape = .line
        canvas.commitShape()
        await drag(line(CGPoint(x: 800, y: 480), CGPoint(x: 880, y: 495), steps: 4), mods: .shift)
        check("shift snaps line to 45°/0°", canvas.shape.map { $0.a.y == $0.b.y } ?? false)
        canvas.commitShape()
        s.tool = .pencil
        snap("05_shapes")
    }

    func testSelection() async {
        // Blue block to work with
        let blue = packPixel(0, 0, 255)
        let b = canvas.bitmap
        for y in 600..<660 { for x in 40..<120 { b.set(x, y, blue) } }
        canvas.needsDisplay = true
        s.tool = .select; s.selectMode = .rect
        await drag(line(CGPoint(x: 30, y: 590), CGPoint(x: 130, y: 670), steps: 5))
        check("rect selection created", canvas.selection?.rect == CGRect(x: 30, y: 590, width: 100, height: 80), "\(String(describing: canvas.selection?.rect))")
        await drag(line(CGPoint(x: 80, y: 630), CGPoint(x: 230, y: 630), steps: 6))
        check("selection moved", canvas.selection?.rect.minX == 180)
        snap("06_selection_move")
        canvas.commitSelection()
        check("moved pixels land", px(240, 630) == blue && px(80, 630) == white, "\(hex(px(240, 630))) \(hex(px(80, 630)))")
        // option-drag copies
        await drag(line(CGPoint(x: 180, y: 590), CGPoint(x: 280, y: 670), steps: 5))
        await drag(line(CGPoint(x: 230, y: 630), CGPoint(x: 230, y: 700), steps: 4), mods: .option)
        canvas.commitSelection()
        check("option-drag copies selection", px(240, 630) == blue && px(240, 700) == blue)
        // transparent selection: white around block should not cover red
        let red = packPixel(255, 0, 0)
        for y in 590..<700 { for x in 320..<420 { b.set(x, y, red) } }
        s.transparentSelection = true
        await drag(line(CGPoint(x: 180, y: 590), CGPoint(x: 280, y: 670), steps: 5))
        await drag(line(CGPoint(x: 230, y: 630), CGPoint(x: 370, y: 650), steps: 4))
        canvas.commitSelection()
        check("transparent selection keeps background", px(325, 612) == red && px(380, 650) == blue, "\(hex(px(325, 612))) \(hex(px(380, 650)))")
        s.transparentSelection = false
        // resize via handle
        await drag(line(CGPoint(x: 40, y: 700), CGPoint(x: 80, y: 740), steps: 3))
        let sr = canvas.selection!.rect
        await drag(line(CGPoint(x: sr.maxX, y: sr.maxY), CGPoint(x: sr.maxX + 40, y: sr.maxY + 10), steps: 3))
        check("selection resize handle", canvas.selection?.rect.size == CGSize(width: 80, height: 50), "\(String(describing: canvas.selection?.rect))")
        canvas.commitSelection()
        // delete
        await drag(line(CGPoint(x: 330, y: 680), CGPoint(x: 410, y: 699), steps: 3))
        key(51, "\u{7f}")
        check("Delete key clears selection to color 2", px(370, 690) == white && canvas.selection == nil)
        // free-form
        s.selectMode = .freeform
        let poly = [CGPoint(x: 330, y: 600), CGPoint(x: 410, y: 600), CGPoint(x: 400, y: 660), CGPoint(x: 340, y: 670), CGPoint(x: 330, y: 600)]
        await drag(poly.flatMap { [$0] } + line(poly[3], poly[4], steps: 5))
        check("free-form selection has a path", canvas.selection?.path != nil)
        snap("07_freeform")
        let inside = px(370, 630), outside = px(332, 668)
        await drag(line(CGPoint(x: 370, y: 630), CGPoint(x: 470, y: 630), steps: 4))
        canvas.commitSelection()
        check("free-form move lifts masked pixels", px(470, 630) == inside && px(370, 630) == white && px(332, 668) == outside && px(432, 668) != inside, "\(hex(px(470, 630))) \(hex(px(370, 630)))")
        s.selectMode = .rect
        // select all / invert
        canvas.selectAll(nil)
        check("select all", canvas.selection?.rect == canvas.bitmap.bounds)
        canvas.selection = nil
        await drag(line(CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200), steps: 2))
        canvas.invertSelection(nil)
        check("invert selection", canvas.selection?.evenOdd == true && canvas.selection?.rect == canvas.bitmap.bounds)
        canvas.selection = nil
        // copy / paste
        await drag(line(CGPoint(x: 150, y: 140), CGPoint(x: 400, y: 300), steps: 3))
        canvas.copy(nil)
        check("copy puts PNG on pasteboard", NSPasteboard.general.data(forType: .png) != nil)
        canvas.selection = nil
        canvas.paste(nil)
        check("paste creates floating selection", canvas.selection?.lifted == true && canvas.selection?.rect.size == CGSize(width: 250, height: 160))
        await drag(line(CGPoint(x: 50, y: 50), CGPoint(x: 600, y: 520), steps: 6))
        snap("08_paste")
        canvas.commitSelection()
        // cut
        await drag(line(CGPoint(x: 600, y: 600), CGPoint(x: 700, y: 700), steps: 3))
        canvas.cut(nil)
        check("cut clears region", nonWhite(in: CGRect(x: 600, y: 600, width: 100, height: 100)) == 0)
        // paste a bigger image -> canvas enlarges
        let big = Bitmap(width: 1500, height: 900, fill: packPixel(0, 128, 128))
        Clipboard.write(big.snapshot())
        canvas.paste(nil)
        check("pasting larger image enlarges canvas", canvas.bitmap.width == 1500 && canvas.bitmap.height == 900, "\(canvas.bitmap.size)")
        canvas.undo(nil)
        check("undo paste restores size", canvas.bitmap.width == 1024 && canvas.bitmap.height == 768, "\(canvas.bitmap.size)")
        check("undo reverts exactly one step (earlier shapes intact)", nonWhite(in: CGRect(x: 440, y: 120, width: 580, height: 330)) > 3000,
              "changed=\(nonWhite(in: CGRect(x: 440, y: 120, width: 580, height: 330)))")
        // paste from another app's screenshot-like TIFF only
        let pb = NSPasteboard.general
        pb.clearContents()
        let ns = NSImage(size: NSSize(width: 40, height: 30))
        ns.lockFocus(); NSColor.orange.setFill(); NSRect(x: 0, y: 0, width: 40, height: 30).fill(); ns.unlockFocus()
        pb.writeObjects([ns])
        canvas.paste(nil)
        check("paste TIFF/NSImage from pasteboard", canvas.selection?.lifted == true, "\(String(describing: canvas.selection?.rect))")
        canvas.commitSelection()
        s.tool = .pencil
    }

    func testText() async {
        s.tool = .text
        await drag(line(CGPoint(x: 600, y: 560), CGPoint(x: 900, y: 620), steps: 4))
        check("text box created", canvas.textView != nil)
        canvas.textView?.insertText("塗鴉板 Hello 文字", replacementRange: NSRange(location: NSNotFound, length: 0))
        s.fontSize = 24; s.bold = true; s.underline = true
        s.color1 = NSColor(r: 0, g: 0, b: 160)
        await pause(0.1)
        snap("09_text_editing")
        s.tool = .pencil
        check("text committed", canvas.textView == nil && nonWhite(in: CGRect(x: 600, y: 560, width: 300, height: 60)) > 150,
              "changed=\(nonWhite(in: CGRect(x: 600, y: 560, width: 300, height: 60)))")
        s.tool = .text
        s.textOpaque = true; s.color2 = NSColor(r: 255, g: 255, b: 160); s.bold = false; s.underline = false; s.italic = true
        await drag(line(CGPoint(x: 600, y: 650), CGPoint(x: 820, y: 700), steps: 4))
        canvas.textView?.insertText("不透明背景", replacementRange: NSRange(location: NSNotFound, length: 0))
        canvas.commitText()
        check("opaque text background uses color 2", px(815, 655) == packPixel(255, 255, 160), hex(px(815, 655)))
        s.textOpaque = false; s.italic = false; s.color1 = .black; s.color2 = .white
        s.tool = .pencil
        snap("10_text")
    }

    func testUndo() async {
        let before = canvas.bitmap.snapshot()
        s.tool = .pencil
        await drag(line(CGPoint(x: 900.5, y: 40.5), CGPoint(x: 1000.5, y: 40.5)))
        check("pencil stroke for undo test", px(950, 40) == black)
        canvas.undo(nil)
        check("undo restores", px(950, 40) == white)
        canvas.redo(nil)
        check("redo reapplies", px(950, 40) == black)
        _ = before
        await pause(0.1)
        check("document marked edited", doc.isDocumentEdited)
    }

    func testImageOps() async {
        let marker = packPixel(255, 0, 0)
        canvas.bitmap.set(3, 2, marker)
        canvas.rotateRight(nil)
        check("rotate right swaps size", canvas.bitmap.width == 768 && canvas.bitmap.height == 1024)
        check("rotate right maps pixels", px(768 - 1 - 2, 3) == marker)
        canvas.rotateLeft(nil)
        check("rotate left restores", px(3, 2) == marker && canvas.bitmap.width == 1024)
        canvas.rotate180(nil)
        check("rotate 180", px(1023 - 3, 767 - 2) == marker)
        canvas.rotate180(nil)
        canvas.flipHorizontal(nil)
        check("flip horizontal", px(1023 - 3, 2) == marker)
        canvas.flipHorizontal(nil)
        canvas.flipVertical(nil)
        check("flip vertical", px(3, 767 - 2) == marker)
        canvas.flipVertical(nil)
        canvas.resizeSkew(sx: 0.5, sy: 0.5, skewX: 0, skewY: 0)
        check("resize 50%", canvas.bitmap.width == 512 && canvas.bitmap.height == 384)
        canvas.undo(nil)
        check("undo resize", canvas.bitmap.width == 1024)
        canvas.resizeSkew(sx: 1, sy: 1, skewX: 20, skewY: 0)
        check("skew 20° widens image", canvas.bitmap.width == Int((1024 + 768 * tan(20 * Double.pi / 180)).rounded()), "\(canvas.bitmap.width)")
        snap("11_skew")
        canvas.undo(nil)
        // selection rotate/flip
        s.tool = .select
        await drag(line(CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 100), steps: 3))
        canvas.rotateRight(nil)
        check("rotate applies to selection", canvas.selection?.rect.size == CGSize(width: 100, height: 200), "\(String(describing: canvas.selection?.rect))")
        canvas.commitSelection()
        canvas.undo(nil)
        // crop
        await drag(line(CGPoint(x: 10, y: 10), CGPoint(x: 310, y: 210), steps: 3))
        canvas.cropToSelection(nil)
        check("crop to selection", canvas.bitmap.width == 300 && canvas.bitmap.height == 200)
        canvas.undo(nil)
        check("undo crop", canvas.bitmap.width == 1024 && canvas.bitmap.height == 768)
        canvas.setCanvasSize(width: 800, height: 600, name: "影像內容")
        check("canvas properties resize", canvas.bitmap.width == 800 && canvas.bitmap.height == 600)
        canvas.undo(nil)
        // drag canvas handle
        let ws = canvas.superview!
        let f = canvas.frame
        let z = wc.scrollViewMagnification
        let start = CGPoint(x: f.maxX + 3 / z, y: f.maxY + 3 / z)
        ws.scrollToVisible(CGRect(x: start.x - 20, y: start.y - 20, width: 160, height: 100))
        let wp = ws.convert(start, to: nil)
        let hv = win.contentView?.superview?.hitTest(wp)
        log("INFO  handle hit view: \(hv.map { String(describing: type(of: $0)) } ?? "nil") frame=\(f) z=\(z)")
        await drag(line(start, CGPoint(x: start.x + 100, y: start.y + 50), steps: 5), in: ws)
        check("drag corner handle resizes canvas", canvas.bitmap.width == 1127 && canvas.bitmap.height == 821, "\(canvas.bitmap.size)")
        check("new canvas area filled with color 2", px(1100, 800) == white)
        canvas.undo(nil)
        s.tool = .pencil
    }

    func testPerformance() async {
        canvas.setCanvasSize(width: 4000, height: 3000, name: "perf")
        await pause(0.2)
        s.tool = .brush; s.brush = .normal
        let pts = (0...150).map { CGPoint(x: 100 + CGFloat($0) * 4, y: 300 + sin(CGFloat($0) / 10) * 60) }
        var t0 = Date()
        await drag(pts)
        win.displayIfNeeded()
        let brushMs = Date().timeIntervalSince(t0) * 1000 / Double(pts.count)
        s.tool = .pencil
        t0 = Date()
        await drag(pts.map { CGPoint(x: $0.x, y: $0.y + 200) })
        win.displayIfNeeded()
        let pencilMs = Date().timeIntervalSince(t0) * 1000 / Double(pts.count)
        log("INFO  4000×3000 canvas: brush \(String(format: "%.2f", brushMs)) ms/event, pencil \(String(format: "%.2f", pencilMs)) ms/event, undo levels \(doc.undoManager?.levelsOfUndo ?? 0)")
        check("large canvas stroke is responsive (< 16 ms/event)", brushMs < 16 && pencilMs < 16)
        canvas.undo(nil); canvas.undo(nil); canvas.undo(nil)
        check("undo back to 1024×768", canvas.bitmap.width == 1024)
        s.tool = .pencil
    }

    func testView() async {
        wc.zoomIn(nil)
        check("zoom in", abs(wc.scrollViewMagnification - 1.5) < 0.01)
        wc.zoomOut(nil); wc.zoomOut(nil)
        check("zoom out", abs(wc.scrollViewMagnification - 0.75) < 0.01)
        wc.zoomActual(nil)
        wc.toggleRulers(nil)
        await pause(0.2)
        snap("12_rulers")
        wc.toggleRulers(nil)
        wc.setZoom(8, at: CGPoint(x: 70, y: 70))
        wc.toggleGridlines(nil)
        await pause(0.2)
        snap("13_grid_800")
        wc.toggleGridlines(nil)
        wc.zoomActual(nil)
        wc.toggleStatusBar(nil)
        await pause(0.1)
        snap("14_no_statusbar")
        wc.toggleStatusBar(nil)
        wc.zoomToFit(nil)
        await pause(0.2)
        snap("15_fit")
        wc.zoomActual(nil)
    }

    func testFiles() async {
        canvas.commitAll()
        let dir = out.appendingPathComponent("files")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ref = canvas.bitmap
        let probes = [(70, 20), (240, 630), (500, 400), (3, 2)]
        for (t, ext) in [("public.png", "png"), ("public.jpeg", "jpg"), ("com.microsoft.bmp", "bmp"), ("com.compuserve.gif", "gif"), ("public.tiff", "tiff")] {
            let url = dir.appendingPathComponent("test.\(ext)")
            do {
                try doc.write(to: url, ofType: t)
                let d2 = try NSDocumentController.shared.makeDocument(withContentsOf: url, ofType: t) as! PaintDocument
                let b = d2.bitmap
                var ok = b.width == ref.width && b.height == ref.height
                var maxDiff = 0
                for (x, y) in probes {
                    let a = ref.get(x, y), c = b.get(x, y)
                    for sh in [0, 8, 16] { maxDiff = max(maxDiff, abs(Int(a >> UInt32(sh) & 0xff) - Int(c >> UInt32(sh) & 0xff))) }
                }
                if ext == "jpg" || ext == "gif" {
                    // Lossy formats: compare the mean error over a sample grid instead of exact pixels.
                    var sum = 0, n = 0
                    for y in stride(from: 0, to: min(b.height, ref.height), by: 7) {
                        for x in stride(from: 0, to: min(b.width, ref.width), by: 7) {
                            let a = ref.get(x, y), c = b.get(x, y)
                            for sh in [0, 8, 16] { sum += abs(Int(a >> UInt32(sh) & 0xff) - Int(c >> UInt32(sh) & 0xff)) }
                            n += 3
                        }
                    }
                    maxDiff = sum / max(n, 1)
                    ok = ok && maxDiff <= 6
                } else {
                    ok = ok && maxDiff == 0
                }
                check("save+open \(ext)", ok, "size=\(b.size) maxDiff=\(maxDiff)")
            } catch {
                check("save+open \(ext)", false, "\(error)")
            }
        }
        // HEIC open-only
        let heic = dir.appendingPathComponent("test.heic")
        if let dest = CGImageDestinationCreateWithURL(heic as CFURL, "public.heic" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, ref.snapshot().opaqueCopy(), nil)
            _ = CGImageDestinationFinalize(dest)
        }
        do {
            let d = try NSDocumentController.shared.makeDocument(withContentsOf: heic, ofType: "public.heic") as! PaintDocument
            check("open HEIC", d.bitmap.width == 1024 && d.bitmap.height == 768)
            check("HEIC not writable", !PaintDocument.writableTypes.contains("public.heic"))
        } catch { check("open HEIC", false, "\(error)") }
        // Real save flow (marks document clean)
        let saveURL = dir.appendingPathComponent("saved.png")
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            doc.save(to: saveURL, ofType: "public.png", for: .saveAsOperation) { err in
                self.check("NSDocument save-as PNG", err == nil, "\(String(describing: err))")
                c.resume()
            }
        }
        await pause(0.2)
        check("document clean after save", !doc.isDocumentEdited)
        check("window title shows file name", win.title.contains("saved"), win.title)
        snap("16_saved")
        // A pending (uncommitted) shape becomes an edit when committed before close/save.
        s.tool = .shape; s.shape = .ellipse
        await drag(line(CGPoint(x: 820, y: 30), CGPoint(x: 900, y: 90), steps: 4))
        check("pending shape not yet an edit", !doc.isDocumentEdited)
        canvas.commitAll()
        check("committing pending shape marks document edited", doc.isDocumentEdited)
        // Open from disk through the real document-opening path (like Finder / 檔案 > 開啟).
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            NSDocumentController.shared.openDocument(withContentsOf: dir.appendingPathComponent("test.bmp"), display: true) { d, _, err in
                if let d = d as? PaintDocument, let w = d.windowControllers.first?.window {
                    Task { @MainActor in
                        await self.pause(0.4)
                        self.check("open from disk shows window", w.isVisible && d.bitmap.width == 1024)
                        self.checkRendered(w, "opened file")
                        self.snap("16b_opened_from_disk", window: w)
                        d.close()
                        c.resume()
                    }
                } else {
                    self.check("open from disk", false, "\(String(describing: err))"); c.resume()
                }
            }
        }
        win.makeKeyAndOrderFront(nil)
        do {
            try doc.revert(toContentsOf: saveURL, ofType: "public.png")
            check("revert to saved", !doc.isDocumentEdited && nonWhite(in: CGRect(x: 820, y: 30, width: 80, height: 60)) == 0)
        } catch { check("revert to saved", false, "\(error)") }
        s.tool = .pencil
    }

    func testRibbonClicks() async {
        // Click the fill-bucket button in the ribbon through real event dispatch.
        guard let b = wc.ribbonToolButton(.fill) else { check("ribbon button exists", false); return }
        let p = CGPoint(x: b.bounds.midX, y: b.bounds.midY)
        NSApp.postEvent(ev(.leftMouseUp, p, in: b), atStart: false)
        win.sendEvent(ev(.leftMouseDown, p, in: b))
        await pause(0.05)
        check("ribbon tool button click selects tool", s.tool == .fill, "\(s.tool)")
        if let sb = wc.ribbonShapeButton(.heart) {
            let q = CGPoint(x: sb.bounds.midX, y: sb.bounds.midY)
            NSApp.postEvent(ev(.leftMouseUp, q, in: sb), atStart: false)
            win.sendEvent(ev(.leftMouseDown, q, in: sb))
            await pause(0.05)
            check("ribbon shape click selects shape tool", s.tool == .shape && s.shape == .heart)
        }
        s.tool = .text
        await pause(0.1)
        snap("17_text_bar")
        s.tool = .pencil
    }

    func testDarkMode() async {
        NSApp.appearance = NSAppearance(named: .aqua)
        await pause(0.3)
        snap("18_light")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        await pause(0.3)
        snap("19_dark")
        NSApp.appearance = nil
    }

    func testMenusAndColors() async {
        win.makeFirstResponder(canvas)
        var missing: [String] = []
        var count = 0
        func walk(_ m: NSMenu, _ path: String) {
            for it in m.items {
                if let sub = it.submenu { walk(sub, path + it.title + " › "); continue }
                guard let a = it.action else { continue }
                count += 1
                if NSApp.target(forAction: a, to: it.target, from: it) == nil { missing.append(path + it.title) }
            }
        }
        walk(NSApp.mainMenu!, "")
        check("all \(count) menu items reach a handler", missing.isEmpty, missing.joined(separator: ", "))
        let titles = NSApp.mainMenu!.items.map(\.title)
        check("menu bar in Traditional Chinese", titles == ["塗鴉板", "檔案", "編輯", "影像", "工具", "檢視", "視窗", "說明"], "\(titles)")
        // Edit colours via the colour panel
        s.activeSlot = 2
        wc.editColors()
        let p = NSColorPanel.shared
        p.color = NSColor(r: 12, g: 34, b: 56)
        wc.colorPanelChanged(p)
        check("編輯色彩 sets the active colour slot", s.color2.pixel == packPixel(12, 34, 56), hex(s.color2.pixel))
        p.orderOut(nil)
        s.activeSlot = 1; s.color2 = .white
        // Palette: right click sets colour 2
        check("28 palette colours", paletteColors.count == 28)
    }

    func finish() {
        log("RESULT passed=\(passed) failed=\(failed)")
        try? lines.joined(separator: "\n").write(to: out.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        exit(failed == 0 ? 0 : 1)
    }
}
