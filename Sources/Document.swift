import AppKit
import UniformTypeIdentifiers

let writableImageTypes = ["public.png", "public.jpeg", "com.microsoft.bmp", "com.compuserve.gif", "public.tiff"]

@objc(PaintDocument)
final class PaintDocument: NSDocument {
    var bitmap = Bitmap(width: 1024, height: 768, fill: packPixel(255, 255, 255))
    weak var controller: PaintWindowController?

    override init() {
        super.init()
        undoManager?.levelsOfUndo = 50
    }

    override class var autosavesInPlace: Bool { false }
    override class var readableTypes: [String] { writableImageTypes + ["public.heic", "public.heif"] }
    override class var writableTypes: [String] { writableImageTypes }
    override class func isNativeType(_ type: String) -> Bool { writableImageTypes.contains(type) }

    override func makeWindowControllers() {
        let wc = PaintWindowController(document: self)
        controller = wc
        addWindowController(wc)
    }

    override func read(from data: Data, ofType typeName: String) throws {
        guard let img = ImageIO.load(data: data) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError,
                          userInfo: [NSLocalizedDescriptionKey: "無法讀取這個影像檔案。"])
        }
        bitmap = Bitmap(image: img)
        undoManager?.removeAllActions()
        controller?.documentReloaded()
    }

    override func data(ofType typeName: String) throws -> Data {
        controller?.canvas.commitAll()
        var img = bitmap.snapshot()
        if typeName != "public.png" && typeName != "public.tiff" { img = img.opaqueCopy() }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, typeName as CFString, 1, nil) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                          userInfo: [NSLocalizedDescriptionKey: "不支援以這種格式儲存。"])
        }
        var props: [CFString: Any] = [kCGImagePropertyDPIWidth: 72, kCGImagePropertyDPIHeight: 72]
        if typeName == "public.jpeg" { props[kCGImageDestinationLossyCompressionQuality] = 0.92 }
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                          userInfo: [NSLocalizedDescriptionKey: "儲存影像時發生錯誤。"])
        }
        return out as Data
    }

    /// Opening a read-only format (HEIC): the first save asks for a new file.
    override func save(_ sender: Any?) {
        if commitPending() { DispatchQueue.main.async { self.save(sender) }; return }
        if let t = fileType, !writableImageTypes.contains(t) { saveAs(sender); return }
        super.save(sender)
    }

    override func saveAs(_ sender: Any?) {
        if commitPending() { DispatchQueue.main.async { self.saveAs(sender) }; return }
        super.saveAs(sender)
    }

    override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        if let t = fileType, !writableImageTypes.contains(t) { fileType = "public.png" }
        return super.prepareSavePanel(savePanel)
    }

    override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        if commitPending() {
            // Let the undo group close so the document is marked edited before asking.
            let ctx = contextInfo
            DispatchQueue.main.async {
                super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: ctx)
            }
            return
        }
        super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
    }

    /// Commits floating selections / shapes / text. Returns true when the canvas changed.
    private func commitPending() -> Bool {
        guard let c = controller?.canvas else { return false }
        let changed = c.commitAll()
        if changed { updateChangeCount(.changeDone) }
        return changed
    }

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        controller?.canvas.commitAll()
        let iv = NSImageView(frame: NSRect(origin: .zero, size: bitmap.size))
        iv.image = NSImage(cgImage: bitmap.snapshot(), size: bitmap.size)
        iv.imageScaling = .scaleProportionallyDown
        let info = printInfo.copy() as! NSPrintInfo
        info.horizontalPagination = .fit; info.verticalPagination = .fit
        info.isHorizontallyCentered = true; info.isVerticallyCentered = true
        return NSPrintOperation(view: iv, printInfo: info)
    }
}
