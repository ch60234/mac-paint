import AppKit

extension CanvasView {
    func selectMouseDown(_ p: CGPoint, _ e: NSEvent) {
        if let sel = selection {
            if let h = hitHandle(sel.rect, p) {
                lift(sel, fillHole: true)
                selDrag = .resize(h, sel.rect); return
            }
            if sel.rect.contains(p) {
                if e.modifierFlags.contains(.option) {
                    if sel.lifted { stampSelection(sel) } else { lift(sel, fillHole: false) }
                } else {
                    lift(sel, fillHole: true)
                }
                selDrag = .move(p, sel.rect); return
            }
            commitSelection()
        }
        if settings.selectMode == .rect {
            selDrag = .create(clampToCanvas(p))
            creatingRect = nil
        } else {
            selDrag = .freeform
            freePoints = [clampToCanvas(p)]
        }
    }

    func selectDragged(_ p: CGPoint, _ e: NSEvent) {
        guard let d = selDrag else { return }
        switch d {
        case .create(let start):
            let q = clampToCanvas(p)
            var x1 = q.x.rounded(), y1 = q.y.rounded()
            let x0 = start.x.rounded(), y0 = start.y.rounded()
            if e.modifierFlags.contains(.shift) {
                let s = max(abs(x1 - x0), abs(y1 - y0))
                x1 = x0 + (x1 >= x0 ? s : -s); y1 = y0 + (y1 >= y0 ? s : -s)
            }
            creatingRect = CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0)).intersection(bitmap.bounds)
        case .freeform:
            freePoints.append(clampToCanvas(p))
        case .move(let start, let orig):
            guard let sel = selection else { return }
            sel.rect = orig.offsetBy(dx: (p.x - start.x).rounded(), dy: (p.y - start.y).rounded())
        case .resize(let h, let orig):
            guard let sel = selection else { return }
            sel.rect = CanvasView.resize(orig, handle: h, to: p, keepAspect: e.modifierFlags.contains(.shift))
        }
    }

    func selectUp(_ p: CGPoint, _ e: NSEvent) {
        guard let d = selDrag else { return }
        selDrag = nil
        switch d {
        case .create:
            if let r = creatingRect, r.width >= 1, r.height >= 1 { selection = Selection(rect: r) }
            creatingRect = nil
        case .freeform:
            defer { freePoints = [] }
            guard freePoints.count > 2 else { return }
            let path = CGMutablePath()
            path.addLines(between: freePoints); path.closeSubpath()
            let r = path.boundingBoxOfPath.integral.intersection(bitmap.bounds)
            guard r.width >= 1, r.height >= 1 else { return }
            selection = Selection(rect: r, path: path)
        default: break
        }
        updateCursor()
    }

    /// Copies selected canvas pixels (masked) into an image.
    func extract(_ sel: Selection) -> CGImage {
        let r = sel.bounds
        let out = Bitmap(width: Int(r.width), height: Int(r.height), fill: 0)
        let c = out.ctx
        c.saveGState()
        c.translateBy(x: -r.minX, y: -r.minY)
        if let path = sel.path {
            c.setShouldAntialias(false)
            c.addPath(path)
            c.clip(using: sel.evenOdd ? .evenOdd : .winding)
        }
        c.setBlendMode(.copy)
        out.drawImage(bitmap.snapshot(), in: bitmap.bounds)
        c.restoreGState()
        return out.snapshot()
    }

    func fillRegion(_ sel: Selection, color: NSColor) {
        let c = bitmap.ctx
        c.saveGState()
        c.setShouldAntialias(false)
        c.setFillColor(color.opaqueSRGB.cgColor)
        if let path = sel.path { c.addPath(path); c.fillPath(using: sel.evenOdd ? .evenOdd : .winding) } else { c.fill(sel.bounds) }
        c.restoreGState()
    }

    /// Lifts the selection's pixels into a floating image (once).
    func lift(_ sel: Selection, fillHole: Bool) {
        guard !sel.lifted else { return }
        let snap = bitmap.snapshot()
        sel.setFloating(extract(sel))
        if fillHole { fillRegion(sel, color: settings.color2) }
        pushUndo(snap, "移動選取範圍")
        needsDisplay = true
    }

    /// Draws the floating image into the canvas (keeps it floating). Used for option-drag copies.
    func stampSelection(_ sel: Selection) {
        guard let img = sel.displayImage(transparentKey: settings.transparentSelection ? color2Pixel : nil) else { return }
        let snap = bitmap.snapshot()
        bitmap.drawImage(img, in: sel.rect)
        pushUndo(snap, "複製選取範圍")
    }

    @discardableResult
    func commitSelection() -> Bool {
        guard let sel = selection else { return false }
        selection = nil; selDrag = nil
        if let img = sel.displayImage(transparentKey: settings.transparentSelection ? color2Pixel : nil) {
            bitmap.drawImage(img, in: sel.rect)
            needsDisplay = true
            onStatus?()
            return true
        }
        needsDisplay = true
        onStatus?()
        return false
    }

    /// Image of the current selection (floating or extracted), used for copy and crop.
    func selectionImage() -> CGImage? {
        guard let sel = selection else { return nil }
        if let img = sel.displayImage(transparentKey: nil) {
            if sel.rect.size == CGSize(width: img.width, height: img.height) { return img }
            let b = Bitmap(width: Int(sel.rect.width), height: Int(sel.rect.height), fill: 0)
            b.ctx.setBlendMode(.copy)
            b.drawImage(img, in: b.bounds)
            return b.snapshot()
        }
        return extract(sel)
    }

    // MARK: Menu actions

    @objc override func selectAll(_ sender: Any?) {
        commitAll()
        settings.tool = .select
        selection = Selection(rect: bitmap.bounds)
        needsDisplay = true; onStatus?()
    }

    @objc func invertSelection(_ sender: Any?) {
        commitShape(); commitText()
        settings.tool = .select
        let path = CGMutablePath()
        path.addRect(bitmap.bounds)
        if let sel = selection {
            commitSelection()
            if sel.lifted { path.addRect(sel.rect) } else if let p = sel.path { path.addPath(p) } else { path.addRect(sel.bounds) }
            let s = Selection(rect: bitmap.bounds, path: path)
            s.evenOdd = true
            selection = s
        } else {
            selection = Selection(rect: bitmap.bounds)
        }
        needsDisplay = true; onStatus?()
    }

    @objc func toggleTransparentSelection(_ sender: Any?) {
        settings.transparentSelection.toggle()
    }

    @objc func delete(_ sender: Any?) { deleteSelection(name: "刪除選取範圍") }

    func deleteSelection(name: String) {
        guard let sel = selection else { NSSound.beep(); return }
        if !sel.lifted {
            let snap = bitmap.snapshot()
            fillRegion(sel, color: settings.color2)
            pushUndo(snap, name)
        }
        selection = nil
        needsDisplay = true; onStatus?()
    }

    @objc func copy(_ sender: Any?) {
        guard let img = selectionImage() else { NSSound.beep(); return }
        Clipboard.write(img)
    }

    @objc func cut(_ sender: Any?) {
        guard selection != nil else { NSSound.beep(); return }
        copy(sender)
        deleteSelection(name: "剪下")
    }

    @objc func paste(_ sender: Any?) {
        guard let img = Clipboard.readImage() else { NSSound.beep(); return }
        pasteImage(img, name: "貼上")
    }

    func pasteImage(_ img: CGImage, name: String) {
        commitAll()
        settings.tool = .select
        let snap = bitmap.snapshot()
        if img.width > bitmap.width || img.height > bitmap.height {
            let nb = Bitmap(width: max(img.width, bitmap.width), height: max(img.height, bitmap.height), fill: color2Pixel)
            nb.drawImage(snap, in: bitmap.bounds)
            bitmap.replace(with: nb.snapshot())
            canvasChanged()
        }
        pushUndo(snap, name)
        // Paste at the top-left of the visible part of the canvas.
        let vis = visibleRect
        var origin = CGPoint(x: max(0, floor(vis.minX)), y: max(0, floor(vis.minY)))
        if origin.x + CGFloat(img.width) > CGFloat(bitmap.width) { origin.x = max(0, CGFloat(bitmap.width - img.width)) }
        if origin.y + CGFloat(img.height) > CGFloat(bitmap.height) { origin.y = max(0, CGFloat(bitmap.height - img.height)) }
        let sel = Selection(rect: CGRect(origin: origin, size: CGSize(width: img.width, height: img.height)))
        sel.setFloating(img)
        selection = sel
        window?.makeFirstResponder(self)
        needsDisplay = true; onStatus?()
    }

    @objc func pasteFromFile(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "選擇要貼上的影像"
        panel.beginSheetModal(for: window!) { [weak self] r in
            guard r == .OK, let url = panel.url, let img = ImageIO.load(url: url) else { return }
            self?.pasteImage(img, name: "貼上來源")
        }
    }
}

enum Clipboard {
    static func write(_ img: CGImage) {
        let rep = NSBitmapImageRep(cgImage: img)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.declareTypes([.png, .tiff], owner: nil)
        if let png = rep.representation(using: .png, properties: [:]) { pb.setData(png, forType: .png) }
        if let tiff = rep.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
    }

    static var hasImage: Bool {
        let pb = NSPasteboard.general
        if pb.availableType(from: [.png, .tiff]) != nil { return true }
        return pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: ["public.image"]])
            || NSImage.canInit(with: pb)
    }

    static func readImage() -> CGImage? {
        let pb = NSPasteboard.general
        for t in [NSPasteboard.PasteboardType.png, .tiff] {
            if let d = pb.data(forType: t), let img = ImageIO.load(data: d) { return img }
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: ["public.image"]]) as? [URL],
           let u = urls.first, let img = ImageIO.load(url: u) { return img }
        if let ns = NSImage(pasteboard: pb), let tiff = ns.tiffRepresentation, let img = ImageIO.load(data: tiff) { return img }
        return nil
    }
}

enum ImageIO {
    static func load(data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return load(src)
    }
    static func load(url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return load(src)
    }
    private static func load(_ src: CGImageSource) -> CGImage? {
        guard CGImageSourceGetCount(src) > 0 else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let orientation = props?[kCGImagePropertyOrientation] as? Int ?? 1
        if orientation != 1 && w > 0 && h > 0 {
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceThumbnailMaxPixelSize: max(w, h)]
            if let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) { return img }
        }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}
