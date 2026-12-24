# Portal

[English](../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [繁體香港](README.zh-HK.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md)

將編譯進度或會議簡報變成即時浮動視窗。畫面明顯改變時，收起的鏡像會展開提醒。

![Portal](library.png)

## [下載與安裝](https://github.com/AresNing/Portal/releases/latest) · Apple Silicon · macOS 14+

下載 arm64 ZIP 和 SHA256SUMS，在下載目錄執行下方指令。驗證後解壓縮，拖入「應用程式」。

```sh
shasum -a 256 -c SHA256SUMS
```

此預覽版採用臨時簽署，未經 Apple 公證。首次開啟可能遭阻擋。請在系統設定允許屏幕錄製並依提示重新啟動。

## Portal

- **⌃⌥P** 在目標屏幕的單一視窗中拖拉選取範圍，按 Return 確認或 Esc 取消。
- **⌃⌥A** 搜尋鏡像、管理群組或同時顯示整組。
- **⌃⌥,** 開啟設定，自訂或重設快捷鍵。在應用程式內也可按 ⌘,。

移入鏡像，按眼睛圖示並收起。明顯變化持續約 350 毫秒會提醒一次。再按一次即可重新監控。拖拉右下角可縮放。

**開發版只在本機記憶體處理，不錄音或上載。隱藏或收起後仍會監察，凍結會取消監察。同一視窗共用截取，最後一個一般需求消失 1 秒後要求停止。移入可啟動預覽。切換分頁仍跟隨原視窗，按右鍵可重新關聯。結束後清空鏡像與群組。**

[Build & CI](RELEASING.md) · [Issues](https://github.com/AresNing/Portal/issues)
