import AppKit

extension CanvasView {
    func textMouseDown(_ p: CGPoint, _ e: NSEvent) {
        if let tv = textView {
            if tv.frame.insetBy(dx: -6 / zoom, dy: -6 / zoom).contains(p) {
                textDrag = .move(p, tv.frame.origin); return
            }
            commitText()
            return // Paint: a click outside commits; next click starts a new box
        }
        textDrag = .create(clampToCanvas(p))
        creatingRect = nil
    }

    func textDragged(_ p: CGPoint, _ e: NSEvent) {
        guard let d = textDrag else { return }
        switch d {
        case .create(let s):
            let q = clampToCanvas(p)
            creatingRect = CGRect(x: min(s.x, q.x).rounded(), y: min(s.y, q.y).rounded(), width: abs(q.x - s.x).rounded(), height: abs(q.y - s.y).rounded())
        case .move(let s, let o):
            textView?.setFrameOrigin(CGPoint(x: (o.x + p.x - s.x).rounded(), y: (o.y + p.y - s.y).rounded()))
        }
    }

    func textUp(_ p: CGPoint, _ e: NSEvent) {
        guard let d = textDrag else { return }
        textDrag = nil
        if case .create(let s) = d {
            var r = creatingRect ?? .zero
            creatingRect = nil
            let lineH = ceil(settings.font.ascender - settings.font.descender + settings.font.leading) + 2
            if r.width < 20 || r.height < 10 {
                r = CGRect(x: s.x.rounded(), y: s.y.rounded(), width: max(r.width, 200), height: max(r.height, lineH))
            }
            r.size.width = min(r.width, max(20, CGFloat(bitmap.width) - r.minX))
            createTextView(r)
        }
    }

    private func createTextView(_ r: CGRect) {
        let tv = NSTextView(usingTextLayoutManager: false)
        tv.frame = r
        tv.isRichText = false
        tv.usesRuler = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.minSize = r.size
        tv.maxSize = CGSize(width: r.width, height: 100_000)
        tv.delegate = self
        textUndo = UndoManager()
        addSubview(tv)
        textView = tv
        applyTextAttributes()
        window?.makeFirstResponder(tv)
        needsDisplay = true
        onStatus?()
    }

    func undoManager(for view: NSTextView) -> UndoManager? { textUndo }

    func textDidChange(_ notification: Notification) {
        // Keep the whole box in one style (plain-text views drop extra attributes such as obliqueness).
        if let tv = textView, let ts = tv.textStorage, ts.length > 0 {
            let attrs = textAttributes
            let current = ts.attributes(at: 0, effectiveRange: nil)
            if current[.obliqueness] as? CGFloat != attrs[.obliqueness] as? CGFloat
                || (current[.underlineStyle] as? Int ?? 0) != (attrs[.underlineStyle] as? Int ?? 0) {
                ts.beginEditing(); ts.setAttributes(attrs, range: NSRange(location: 0, length: ts.length)); ts.endEditing()
            }
        }
        needsDisplay = true; onStatus?()
    }

    var textAttributes: [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.font: settings.font, .foregroundColor: settings.color1.opaqueSRGB]
        if settings.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        // Families without an italic face (e.g. PingFang) get a synthetic slant.
        let traits = NSFontManager.shared.traits(of: settings.font)
        if settings.italic && !traits.contains(.italicFontMask) { a[.obliqueness] = 0.2 }
        if settings.bold && !traits.contains(.boldFontMask) { a[.strokeWidth] = -3.0 }
        return a
    }

    func applyTextAttributes() {
        guard let tv = textView else { return }
        let attrs = textAttributes
        if let ts = tv.textStorage, ts.length > 0 {
            ts.beginEditing(); ts.setAttributes(attrs, range: NSRange(location: 0, length: ts.length)); ts.endEditing()
        }
        tv.typingAttributes = attrs
        tv.font = settings.font
        tv.insertionPointColor = settings.color1
        tv.drawsBackground = settings.textOpaque
        tv.backgroundColor = settings.color2.opaqueSRGB
        tv.needsDisplay = true
        needsDisplay = true
    }

    @discardableResult
    func commitText() -> Bool {
        guard let tv = textView else { return false }
        defer { removeTextView() }
        guard !tv.string.isEmpty, let lm = tv.layoutManager, let tc = tv.textContainer else { return false }
        if let ts = tv.textStorage { ts.setAttributes(textAttributes, range: NSRange(location: 0, length: ts.length)) }
        let snap = bitmap.snapshot()
        lm.ensureLayout(for: tc)
        let range = lm.glyphRange(for: tc)
        let used = lm.usedRect(for: tc)
        NSGraphicsContext.saveGraphicsState()
        let g = NSGraphicsContext(cgContext: bitmap.ctx, flipped: true)
        NSGraphicsContext.current = g
        bitmap.ctx.saveGState()
        bitmap.ctx.setShouldSmoothFonts(false)
        if settings.textOpaque {
            let fr = CGRect(origin: tv.frame.origin, size: CGSize(width: tv.frame.width, height: max(tv.frame.height, used.maxY)))
            bitmap.ctx.setFillColor(settings.color2.opaqueSRGB.cgColor)
            bitmap.ctx.fill(fr)
        }
        lm.drawGlyphs(forGlyphRange: range, at: tv.frame.origin)
        bitmap.ctx.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
        pushUndo(snap, "文字")
        return true
    }

    func removeTextView() {
        guard let tv = textView else { return }
        let wasFirst = window?.firstResponder === tv
        textView = nil
        tv.delegate = nil
        tv.removeFromSuperview()
        if wasFirst { window?.makeFirstResponder(self) }
        needsDisplay = true
        onStatus?()
    }
}
