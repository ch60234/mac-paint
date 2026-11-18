# 塗鴉板 DoodleBoard

個人用的 macOS 小畫家（仿 Windows 7 小畫家操作方式），Swift + AppKit，命令列建置，不需要 Xcode 專案。

## 建置與安裝

```bash
./build.sh            # 產生 build/塗鴉板.app（含圖示、ad-hoc 簽署）
ditto build/塗鴉板.app /Applications/塗鴉板.app
```

## 自動測試

App 內建 UI 自動測試（合成滑鼠／鍵盤事件、檢查像素、在程式內擷取視窗畫面，不需要螢幕錄製權限）：

```bash
DOODLE_SELFTEST=/tmp/doodle-test "build/塗鴉板.app/Contents/MacOS/DoodleBoard"
cat /tmp/doodle-test/report.txt
```

最近一次結果見 `docs/selftest-report.txt`，截圖在 `docs/screenshots/`。

## 功能

- 功能區：剪貼簿、影像（選取／裁切／調整大小及傾斜／旋轉翻轉）、工具（鉛筆、填入色彩、文字、橡皮擦、色彩選擇工具、放大鏡）、9 種筆刷、23 種圖形（外框／填滿）、大小、色彩 1／色彩 2、28 色調色盤、編輯色彩
- 左鍵 = 色彩 1，右鍵或 Control-點按 = 色彩 2；橡皮擦右鍵只把色彩 1 換成色彩 2
- 圖形在確定前可移動、拖控點縮放、改顏色／粗細／填滿；Shift 鎖定正方形／45°
- 選取：矩形、任意形狀、全選、反向選取、刪除、透明選取、移動、縮放、Option 拖曳複製、方向鍵微調
- 檔案：PNG／JPG／BMP／GIF／TIFF 開啟與儲存，HEIC 僅開啟（儲存時會要求另存）
- 檢視：縮放 12.5%–800%（選單、⌘+／⌘-、觸控板捏合、狀態列滑桿）、尺規、格線（300% 以上顯示）、狀態列、全螢幕
- 還原／重做 50 步（超大影像會自動減少步數以控制記憶體）

## 快捷鍵（畫布有焦點時）

S 選取、P 鉛筆、F 填入、T 文字、E 橡皮擦、K 取色、Z 放大鏡、B 筆刷、R 圖形、X 交換色彩 1/2、Esc 取消、Return 確定圖形、Delete 刪除選取範圍。
