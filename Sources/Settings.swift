import AppKit

enum Tool: Equatable {
    case select, pencil, fill, text, eraser, picker, magnifier, brush, shape
}

enum SelectMode: Int { case rect, freeform }

enum BrushKind: Int, CaseIterable {
    case normal, calligraphy1, calligraphy2, airbrush, oil, crayon, marker, naturalPencil, watercolor

    var title: String {
        switch self {
        case .normal: return "筆刷"
        case .calligraphy1: return "書法筆刷 1"
        case .calligraphy2: return "書法筆刷 2"
        case .airbrush: return "噴槍"
        case .oil: return "油畫筆刷"
        case .crayon: return "蠟筆"
        case .marker: return "麥克筆"
        case .naturalPencil: return "自然鉛筆"
        case .watercolor: return "水彩筆刷"
        }
    }
}

enum ShapeKind: Int, CaseIterable {
    case line, curve, ellipse, rect, roundRect, polygon, triangle, rightTriangle, diamond, pentagon, hexagon,
         arrowRight, arrowLeft, arrowUp, arrowDown, star4, star5, star6,
         roundCallout, ovalCallout, cloudCallout, heart, lightning

    var title: String {
        switch self {
        case .line: return "直線"
        case .curve: return "曲線"
        case .ellipse: return "橢圓形"
        case .rect: return "矩形"
        case .roundRect: return "圓角矩形"
        case .polygon: return "多邊形"
        case .triangle: return "三角形"
        case .rightTriangle: return "直角三角形"
        case .diamond: return "菱形"
        case .pentagon: return "五邊形"
        case .hexagon: return "六邊形"
        case .arrowRight: return "向右箭號"
        case .arrowLeft: return "向左箭號"
        case .arrowUp: return "向上箭號"
        case .arrowDown: return "向下箭號"
        case .star4: return "四角星形"
        case .star5: return "五角星形"
        case .star6: return "六角星形"
        case .roundCallout: return "圓角矩形圖說文字"
        case .ovalCallout: return "橢圓形圖說文字"
        case .cloudCallout: return "雲朵形圖說文字"
        case .heart: return "心形"
        case .lightning: return "閃電"
        }
    }
    /// Shapes edited through a bounding box (everything but line/curve).
    var isBoxShape: Bool { self != .line && self != .curve }
}

enum SizeCategory { case pencil, eraser, brush, airbrush, shape }

final class ToolSettings {
    enum Change { case tool, colors, style, text, selection }

    var tool: Tool = .pencil {
        didSet { if tool != oldValue { if oldValue != .picker && oldValue != .magnifier { previousTool = oldValue }; notify(.tool) } }
    }
    private(set) var previousTool: Tool = .pencil
    var selectMode: SelectMode = .rect { didSet { notify(.tool) } }
    var brush: BrushKind = .normal { didSet { notify(.tool) } }
    var shape: ShapeKind = .rect { didSet { notify(.tool) } }
    var outline = true { didSet { notify(.style) } }
    var fill = false { didSet { notify(.style) } }
    var transparentSelection = false { didSet { notify(.selection) } }

    var color1: NSColor = .black { didSet { notify(.colors) } }
    var color2: NSColor = .white { didSet { notify(.colors) } }
    var activeSlot = 1 { didSet { notify(.colors) } }

    var fontFamily = "PingFang TC" { didSet { notify(.text) } }
    var fontSize: CGFloat = 18 { didSet { notify(.text) } }
    var bold = false { didSet { notify(.text) } }
    var italic = false { didSet { notify(.text) } }
    var underline = false { didSet { notify(.text) } }
    var textOpaque = false { didSet { notify(.text) } }

    private var sizeIndices: [SizeCategory: Int] = [.pencil: 0, .eraser: 1, .brush: 1, .airbrush: 1, .shape: 0]
    private var observers: [(Change) -> Void] = []

    func observe(_ f: @escaping (Change) -> Void) { observers.append(f) }
    private func notify(_ c: Change) { observers.forEach { $0(c) } }

    var sizeCategory: SizeCategory? {
        switch tool {
        case .pencil: return .pencil
        case .eraser: return .eraser
        case .brush: return brush == .airbrush ? .airbrush : .brush
        case .shape: return .shape
        default: return nil
        }
    }
    static func sizes(_ c: SizeCategory) -> [Int] {
        switch c {
        case .pencil: return [1, 2, 3, 4]
        case .eraser: return [4, 6, 8, 10]
        case .brush: return [3, 6, 10, 16]
        case .airbrush: return [8, 16, 24, 32]
        case .shape: return [1, 3, 5, 8]
        }
    }
    func sizeIndex(_ c: SizeCategory) -> Int { sizeIndices[c] ?? 0 }
    func setSizeIndex(_ i: Int, for c: SizeCategory) { sizeIndices[c] = i; notify(.style) }
    func size(_ c: SizeCategory) -> Int { Self.sizes(c)[sizeIndex(c)] }

    var activeColor: NSColor {
        get { activeSlot == 1 ? color1 : color2 }
        set { if activeSlot == 1 { color1 = newValue } else { color2 = newValue } }
    }

    var font: NSFont {
        var traits: NSFontTraitMask = []
        if bold { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }
        let fm = NSFontManager.shared
        if var f = fm.font(withFamily: fontFamily, traits: traits, weight: 5, size: fontSize) {
            // Synthesize missing traits where the family lacks them.
            if bold && !fm.traits(of: f).contains(.boldFontMask) { f = fm.convert(f, toHaveTrait: .boldFontMask) }
            if italic && !fm.traits(of: f).contains(.italicFontMask) { f = fm.convert(f, toHaveTrait: .italicFontMask) }
            return f
        }
        var f = NSFont.systemFont(ofSize: fontSize, weight: bold ? .bold : .regular)
        if italic { f = fm.convert(f, toHaveTrait: .italicFontMask) }
        return f
    }
}

// MARK: - Colors

let sRGBSpace = CGColorSpace(name: CGColorSpace.sRGB)!

/// Pixels are stored as RGBA bytes in memory; on little-endian this reads as A<<24|B<<16|G<<8|R.
@inline(__always) func packPixel(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8 = 255) -> UInt32 {
    UInt32(r) | UInt32(g) << 8 | UInt32(b) << 16 | UInt32(a) << 24
}

extension NSColor {
    convenience init(r: Int, g: Int, b: Int) {
        self.init(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }
    /// Opaque packed pixel value (canvas is always opaque).
    var pixel: UInt32 {
        let c = usingColorSpace(.sRGB) ?? .black
        func q(_ v: CGFloat) -> UInt8 { UInt8(max(0, min(255, (v * 255).rounded()))) }
        return packPixel(q(c.redComponent), q(c.greenComponent), q(c.blueComponent))
    }
    static func fromPixel(_ p: UInt32) -> NSColor {
        NSColor(r: Int(p & 0xff), g: Int(p >> 8 & 0xff), b: Int(p >> 16 & 0xff))
    }
    var opaqueSRGB: NSColor { NSColor.fromPixel(pixel) }
}

let paletteColors: [NSColor] = [
    (0, 0, 0), (128, 128, 128), (128, 0, 0), (128, 128, 0), (0, 128, 0), (0, 128, 128), (0, 0, 128),
    (128, 0, 128), (128, 128, 64), (0, 64, 64), (0, 128, 255), (0, 64, 128), (128, 0, 255), (128, 64, 0),
    (255, 255, 255), (192, 192, 192), (255, 0, 0), (255, 255, 0), (0, 255, 0), (0, 255, 255), (0, 0, 255),
    (255, 0, 255), (255, 255, 128), (0, 255, 128), (128, 255, 255), (128, 128, 255), (255, 0, 128), (255, 128, 64),
].map { NSColor(r: $0.0, g: $0.1, b: $0.2) }

let workspaceColor = NSColor(name: "workspace") { app in
    app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 0.16, green: 0.17, blue: 0.19, alpha: 1)
        : NSColor(srgbRed: 0.79, green: 0.83, blue: 0.89, alpha: 1)
}
