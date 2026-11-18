import AppKit

private func label(_ s: String, bold: Bool = false) -> NSTextField {
    let l = NSTextField(labelWithString: s)
    l.font = bold ? .boldSystemFont(ofSize: 12) : .systemFont(ofSize: 12)
    return l
}

private func numberField(_ v: String) -> NSTextField {
    let f = NSTextField(string: v)
    f.alignment = .right
    f.widthAnchor.constraint(equalToConstant: 80).isActive = true
    return f
}

private func grid(_ rows: [[NSView]]) -> NSGridView {
    let g = NSGridView(views: rows)
    g.rowSpacing = 8; g.columnSpacing = 8
    g.column(at: 0).xPlacement = .trailing
    return g
}

/// 調整大小及傾斜
final class ResizeDialog: NSObject, NSTextFieldDelegate {
    private let base: CGSize
    private let percentRadio = NSButton(radioButtonWithTitle: "百分比", target: nil, action: nil)
    private let pixelRadio = NSButton(radioButtonWithTitle: "像素", target: nil, action: nil)
    private let hField = numberField("100"), vField = numberField("100")
    private let keep = NSButton(checkboxWithTitle: "維持外觀比例", target: nil, action: nil)
    private let skewH = numberField("0"), skewV = numberField("0")
    private var updating = false

    init(size: CGSize) {
        base = size
        super.init()
    }

    func run(on window: NSWindow, done: @escaping (CGFloat, CGFloat, CGFloat, CGFloat) -> Void) {
        percentRadio.target = self; percentRadio.action = #selector(modeChanged)
        pixelRadio.target = self; pixelRadio.action = #selector(modeChanged)
        percentRadio.state = .on
        keep.state = .on
        hField.delegate = self; vField.delegate = self
        let modes = NSStackView(views: [label("依據："), percentRadio, pixelRadio])
        let resizeGrid = grid([[label("水平："), hField], [label("垂直："), vField], [NSView(), keep]])
        let skewGrid = grid([[label("水平（度）："), skewH], [label("垂直（度）："), skewV]])
        let stack = NSStackView(views: [label("調整大小", bold: true), modes, resizeGrid, label("傾斜（角度）", bold: true), skewGrid])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.frame = NSRect(x: 0, y: 0, width: 280, height: 250)

        let alert = NSAlert()
        alert.messageText = "調整大小及傾斜"
        alert.informativeText = "目前大小：\(Int(base.width)) × \(Int(base.height)) 像素"
        alert.addButton(withTitle: "確定"); alert.addButton(withTitle: "取消")
        alert.accessoryView = stack
        alert.layout()
        alert.window.initialFirstResponder = hField
        alert.beginSheetModal(for: window) { [self] r in
            guard r == .alertFirstButtonReturn else { return }
            let h = CGFloat(Double(hField.stringValue) ?? 0), v = CGFloat(Double(vField.stringValue) ?? 0)
            let sh = CGFloat(Double(skewH.stringValue) ?? 0), sv = CGFloat(Double(skewV.stringValue) ?? 0)
            var sx: CGFloat, sy: CGFloat
            if percentRadio.state == .on { sx = h / 100; sy = v / 100 } else { sx = h / base.width; sy = v / base.height }
            guard sx > 0, sy > 0, sx * base.width <= 20000, sy * base.height <= 20000, abs(sh) <= 89, abs(sv) <= 89 else {
                let a = NSAlert(); a.messageText = "數值無效"; a.informativeText = "大小必須大於 0 且不超過 20000 像素，傾斜角度須介於 -89 到 89 度。"
                a.beginSheetModal(for: window); return
            }
            done(sx, sy, sh, sv)
        }
    }

    @objc private func modeChanged() {
        if percentRadio.state == .on { hField.stringValue = "100"; vField.stringValue = "100" } else {
            hField.stringValue = "\(Int(base.width))"; vField.stringValue = "\(Int(base.height))"
        }
    }

    func controlTextDidChange(_ n: Notification) {
        guard keep.state == .on, !updating, let f = n.object as? NSTextField, let v = Double(f.stringValue) else { return }
        updating = true
        defer { updating = false }
        if percentRadio.state == .on {
            (f === hField ? vField : hField).stringValue = f.stringValue
        } else if f === hField {
            vField.stringValue = "\(Int((v * base.height / base.width).rounded()))"
        } else {
            hField.stringValue = "\(Int((v * base.width / base.height).rounded()))"
        }
    }
}

/// 影像內容
final class PropertiesDialog: NSObject, NSTextFieldDelegate {
    private let wField: NSTextField, hField: NSTextField
    private let unitPopup = NSPopUpButton()
    private var unit = 0 // 0 px, 1 in, 2 cm
    private var pxW: Double, pxH: Double

    init(size: CGSize) {
        pxW = Double(size.width); pxH = Double(size.height)
        wField = numberField("\(Int(size.width))"); hField = numberField("\(Int(size.height))")
        super.init()
    }

    private func fmt(_ px: Double) -> String {
        switch unit {
        case 1: return String(format: "%.2f", px / 72)
        case 2: return String(format: "%.2f", px / 72 * 2.54)
        default: return "\(Int(px.rounded()))"
        }
    }
    private func toPx(_ s: String) -> Double {
        let v = Double(s) ?? 0
        switch unit { case 1: return v * 72; case 2: return v / 2.54 * 72; default: return v }
    }

    func run(on window: NSWindow, doc: PaintDocument, done: @escaping (Int, Int) -> Void) {
        unitPopup.addItems(withTitles: ["像素", "英吋", "公分"])
        unitPopup.target = self; unitPopup.action = #selector(unitChanged)
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .short
        var saved = "無法使用", disk = "無法使用"
        if let url = doc.fileURL, let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) {
            if let d = attrs[.modificationDate] as? Date { saved = df.string(from: d) }
            if let s = attrs[.size] as? Int { disk = ByteCountFormatter.string(fromByteCount: Int64(s), countStyle: .file) }
        }
        let reset = NSButton(title: "預設值", target: self, action: #selector(resetDefaults))
        let g = grid([[label("上次儲存日期："), label(saved)], [label("磁碟大小："), label(disk)], [label("解析度："), label("72 DPI")],
                      [label("單位："), unitPopup], [label("寬度："), wField], [label("高度："), hField], [NSView(), reset]])
        g.frame = NSRect(x: 0, y: 0, width: 300, height: 230)
        let alert = NSAlert()
        alert.messageText = "影像內容"
        alert.addButton(withTitle: "確定"); alert.addButton(withTitle: "取消")
        alert.accessoryView = g
        alert.layout()
        alert.beginSheetModal(for: window) { [self] r in
            guard r == .alertFirstButtonReturn else { return }
            let w = Int(toPx(wField.stringValue).rounded()), h = Int(toPx(hField.stringValue).rounded())
            guard w >= 1, h >= 1, w <= 20000, h <= 20000 else {
                let a = NSAlert(); a.messageText = "數值無效"; a.informativeText = "寬度與高度必須介於 1 到 20000 像素。"
                a.beginSheetModal(for: window); return
            }
            done(w, h)
        }
    }

    @objc private func unitChanged() {
        pxW = toPx(wField.stringValue); pxH = toPx(hField.stringValue)
        unit = unitPopup.indexOfSelectedItem
        wField.stringValue = fmt(pxW); hField.stringValue = fmt(pxH)
    }
    @objc private func resetDefaults() {
        pxW = 1024; pxH = 768
        wField.stringValue = fmt(pxW); hField.stringValue = fmt(pxH)
    }
}
