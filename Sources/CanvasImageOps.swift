import AppKit

extension CanvasView {
    /// Applies a transform to the selection if there is one, else to the whole image.
    func transformImage(_ name: String, selectionFill: UInt32 = 0, _ f: (Bitmap, Bool) -> Bitmap) {
        commitShape(); commitText()
        if let sel = selection {
            lift(sel, fillHole: true)
            guard let img = sel.floating else { return }
            let src = Bitmap(image: img, background: nil)
            let out = f(src, true)
            sel.setFloating(out.snapshot())
            sel.path = nil
            sel.bounds = CGRect(origin: sel.rect.origin, size: out.size)
            sel.rect = sel.bounds
        } else {
            let snap = bitmap.snapshot()
            let out = f(bitmap, false)
            pushUndo(snap, name)
            bitmap.replace(with: out.snapshot())
            canvasChanged()
        }
        needsDisplay = true
        onStatus?()
    }

    @objc func rotateRight(_ sender: Any?) { transformImage("向右旋轉 90°") { b, _ in b.rotated90(clockwise: true) } }
    @objc func rotateLeft(_ sender: Any?) { transformImage("向左旋轉 90°") { b, _ in b.rotated90(clockwise: false) } }
    @objc func rotate180(_ sender: Any?) { transformImage("旋轉 180°") { b, _ in b.rotated180() } }
    @objc func flipVertical(_ sender: Any?) { transformImage("垂直翻轉") { b, _ in b.flipped(horizontal: false) } }
    @objc func flipHorizontal(_ sender: Any?) { transformImage("水平翻轉") { b, _ in b.flipped(horizontal: true) } }

    func resizeSkew(sx: CGFloat, sy: CGFloat, skewX: CGFloat, skewY: CGFloat) {
        let bg = color2Pixel
        transformImage("調整大小及傾斜") { b, isSel in
            b.resizedSkewed(sx: sx, sy: sy, skewX: skewX, skewY: skewY, fill: isSel ? 0 : bg)
        }
    }

    /// Size the resize dialog works against.
    var transformTargetSize: CGSize { selection?.rect.size ?? bitmap.size }

    @objc func cropToSelection(_ sender: Any?) {
        guard let sel = selection, let img = selectionImage() else { NSSound.beep(); return }
        commitShape(); commitText()
        let snap = bitmap.snapshot()
        let out = Bitmap(width: Int(sel.rect.width), height: Int(sel.rect.height), fill: color2Pixel)
        out.drawImage(img, in: out.bounds)
        selection = nil
        pushUndo(snap, "裁切")
        bitmap.replace(with: out.snapshot())
        canvasChanged()
    }

    func setCanvasSize(width: Int, height: Int, name: String = "調整畫布大小") {
        commitAll()
        guard width > 0, height > 0, width != bitmap.width || height != bitmap.height else { return }
        let snap = bitmap.snapshot()
        let out = Bitmap(width: width, height: height, fill: color2Pixel)
        out.drawImage(snap, in: bitmap.bounds)
        pushUndo(snap, name)
        bitmap.replace(with: out.snapshot())
        canvasChanged()
    }
}
