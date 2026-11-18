import AppKit

final class StatusBar: NSView {
    let posLabel = NSTextField(labelWithString: "")
    let selLabel = NSTextField(labelWithString: "")
    let sizeLabel = NSTextField(labelWithString: "")
    let zoomLabel = NSTextField(labelWithString: "100%")
    let slider = NSSlider(value: 0, minValue: -3, maxValue: 3, target: nil, action: nil)
    var onZoom: ((CGFloat) -> Void)?

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        func item(_ sym: String, _ label: NSTextField, width: CGFloat) -> NSStackView {
            let iv = NSImageView(image: Icons.symbol(sym, size: 12))
            iv.contentTintColor = .secondaryLabelColor
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.widthAnchor.constraint(equalToConstant: width).isActive = true
            let s = NSStackView(views: [iv, label]); s.spacing = 4
            return s
        }
        let minus = NSButton(image: Icons.symbol("minus", size: 10), target: self, action: #selector(zoomOutClicked))
        let plus = NSButton(image: Icons.symbol("plus", size: 10), target: self, action: #selector(zoomInClicked))
        for b in [minus, plus] { b.isBordered = false; b.toolTip = b === minus ? "縮小" : "放大" }
        slider.target = self; slider.action = #selector(sliderChanged)
        slider.controlSize = .small
        slider.widthAnchor.constraint(equalToConstant: 130).isActive = true
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        zoomLabel.alignment = .right
        zoomLabel.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let left = NSStackView(views: [item("plus.viewfinder", posLabel, width: 120), item("rectangle.dashed", selLabel, width: 120), item("photo", sizeLabel, width: 140)])
        left.spacing = 16
        let right = NSStackView(views: [zoomLabel, minus, slider, plus])
        right.spacing = 4
        for s in [left, right] { s.translatesAutoresizingMaskIntoConstraints = false; addSubview(s) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            left.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            left.centerYAnchor.constraint(equalTo: centerYAnchor),
            right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            right.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); dirtyRect.fill()
        NSColor.separatorColor.setFill(); NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    func update(pos: (Int, Int)?, sel: CGSize?, size: CGSize, zoom: CGFloat) {
        posLabel.stringValue = pos.map { "\($0.0), \($0.1) 像素" } ?? ""
        selLabel.stringValue = sel.map { "\(Int($0.width)) × \(Int($0.height)) 像素" } ?? ""
        sizeLabel.stringValue = "\(Int(size.width)) × \(Int(size.height)) 像素"
        let pct = zoom * 100
        zoomLabel.stringValue = pct == pct.rounded() ? "\(Int(pct))%" : String(format: "%.1f%%", pct)
        slider.doubleValue = Double(log2(zoom))
    }

    @objc private func sliderChanged() {
        // Snap to the nearest standard zoom level.
        let z = pow(2, CGFloat(slider.doubleValue))
        let snapped = ZoomLevels.all.min { abs(log2($0) - log2(z)) < abs(log2($1) - log2(z)) } ?? 1
        onZoom?(snapped)
    }
    @objc private func zoomInClicked() { NSApp.sendAction(#selector(PaintWindowController.zoomIn(_:)), to: nil, from: self) }
    @objc private func zoomOutClicked() { NSApp.sendAction(#selector(PaintWindowController.zoomOut(_:)), to: nil, from: self) }
}
