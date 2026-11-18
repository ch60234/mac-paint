import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        SelfTest.startIfRequested()
    }
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            let host = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            host.submenu = m
            main.addItem(host)
            return m
        }
        func it(_ t: String, _ a: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
            i.keyEquivalentModifierMask = mods
            i.tag = tag
            return i
        }
        let sep = { NSMenuItem.separator() }
        let app = "塗鴉板"

        let services = NSMenu(title: "服務")
        let servicesItem = it("服務", nil); servicesItem.submenu = services
        NSApp.servicesMenu = services
        _ = sub(app, [
            it("關於\(app)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), sep(),
            servicesItem, sep(),
            it("隱藏\(app)", #selector(NSApplication.hide(_:)), "h"),
            it("隱藏其他", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            it("顯示全部", #selector(NSApplication.unhideAllApplications(_:))), sep(),
            it("結束\(app)", #selector(NSApplication.terminate(_:)), "q"),
        ])

        let recent = NSMenu(title: "打開最近使用過的檔案")
        recent.addItem(it("清除選單", #selector(NSDocumentController.clearRecentDocuments(_:))))
        let recentItem = it("打開最近使用過的檔案", nil); recentItem.submenu = recent
        _ = sub("檔案", [
            it("新增", #selector(NSDocumentController.newDocument(_:)), "n"),
            it("開啟…", #selector(NSDocumentController.openDocument(_:)), "o"),
            recentItem, sep(),
            it("關閉", #selector(NSWindow.performClose(_:)), "w"),
            it("儲存", #selector(NSDocument.save(_:)), "s"),
            it("另存新檔…", #selector(NSDocument.saveAs(_:)), "s", [.command, .shift]),
            it("回復成上次儲存的版本", #selector(NSDocument.revertToSaved(_:))), sep(),
            it("影像內容…", #selector(PaintWindowController.showProperties(_:)), "e"), sep(),
            it("設定頁面…", #selector(NSDocument.runPageLayout(_:)), "p", [.command, .shift]),
            it("列印…", #selector(NSDocument.printDocument(_:)), "p"),
        ])

        _ = sub("編輯", [
            it("還原", #selector(CanvasView.undo(_:)), "z"),
            it("重做", #selector(CanvasView.redo(_:)), "z", [.command, .shift]), sep(),
            it("剪下", #selector(NSText.cut(_:)), "x"),
            it("拷貝", #selector(NSText.copy(_:)), "c"),
            it("貼上", #selector(NSText.paste(_:)), "v"),
            it("貼上來源…", #selector(CanvasView.pasteFromFile(_:)), "v", [.command, .option]),
            it("刪除", #selector(NSText.delete(_:))), sep(),
            it("全選", #selector(NSText.selectAll(_:)), "a"),
            it("反向選取", #selector(CanvasView.invertSelection(_:)), "i", [.command, .shift]),
            it("透明選取", #selector(CanvasView.toggleTransparentSelection(_:)), "t", [.command, .option]),
        ])

        _ = sub("影像", [
            it("裁切", #selector(CanvasView.cropToSelection(_:)), "x", [.command, .shift]),
            it("調整大小及傾斜…", #selector(PaintWindowController.showResizeDialog(_:)), "r", [.command, .option]), sep(),
            it("向右旋轉 90°", #selector(CanvasView.rotateRight(_:)), "]"),
            it("向左旋轉 90°", #selector(CanvasView.rotateLeft(_:)), "["),
            it("旋轉 180°", #selector(CanvasView.rotate180(_:))),
            it("垂直翻轉", #selector(CanvasView.flipVertical(_:))),
            it("水平翻轉", #selector(CanvasView.flipHorizontal(_:))), sep(),
            it("影像內容…", #selector(PaintWindowController.showProperties(_:))),
        ])

        let toolNames = ["選取", "鉛筆", "填入色彩", "文字", "橡皮擦", "色彩選擇工具", "放大鏡", "筆刷", "圖形"]
        _ = sub("工具", toolNames.enumerated().map { i, n in
            it(n, #selector(PaintWindowController.selectTool(_:)), "", [], tag: i)
        })

        _ = sub("檢視", [
            it("放大", #selector(PaintWindowController.zoomIn(_:)), "+"),
            it("縮小", #selector(PaintWindowController.zoomOut(_:)), "-"),
            it("100%", #selector(PaintWindowController.zoomActual(_:)), "0"),
            it("符合視窗大小", #selector(PaintWindowController.zoomToFit(_:)), "9"), sep(),
            it("尺規", #selector(PaintWindowController.toggleRulers(_:)), "r"),
            it("格線", #selector(PaintWindowController.toggleGridlines(_:)), "g"),
            it("狀態列", #selector(PaintWindowController.toggleStatusBar(_:)), "/"), sep(),
            it("進入全螢幕", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        // ⌘= also zooms in (same key as + without shift)
        if let view = main.items.last?.submenu {
            let alt = it("放大", #selector(PaintWindowController.zoomIn(_:)), "=")
            alt.isAlternate = false; alt.isHidden = true; alt.allowsKeyEquivalentWhenHidden = true
            view.addItem(alt)
        }

        let win = sub("視窗", [
            it("最小化", #selector(NSWindow.performMiniaturize(_:)), "m"),
            it("縮放", #selector(NSWindow.performZoom(_:))), sep(),
            it("將全部移至最前", #selector(NSApplication.arrangeInFront(_:))),
        ])
        NSApp.windowsMenu = win
        let help = sub("說明", [])
        NSApp.helpMenu = help
        return main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
