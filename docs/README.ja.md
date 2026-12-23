# Portal

[English](../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [繁體香港](README.zh-HK.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md)

ビルドの進捗や会議のスライドを小さなウインドウで確認できます。画面が大きく変わると、収納したミラーが開きます。

![Portal](library.png)

## [ダウンロード](https://github.com/AresNing/Portal/releases/latest) · Apple Silicon · macOS 14+

arm64 ZIP と SHA256SUMS をダウンロードし、同じフォルダで以下を実行します。確認後に展開し、アプリケーションに移動します。

```sh
shasum -a 256 -c SHA256SUMS
```

アドホック署名のプレビュー版で、Apple の公証は受けていません。起動がブロックされる場合があります。システム設定で画面収録を許可し、必要に応じて再起動してください。

## Portal

- **⌃⌥P** 対象のディスプレイで単一ウインドウ内をドラッグし、Return で確定、Esc でキャンセルします。
- **⌃⌥A** ミラーの検索、グループ管理、一括表示。
- **⌃⌥,** 設定でショートカットを変更・リセットします。アプリ内では ⌘, も使えます。

目のアイコンを押して収納します。大きな変化が約 350 ミリ秒続くと一度通知します。再度押すと監視を再開します。右下をドラッグしてサイズを変更できます。

**処理はローカルメモリ内のみで、録音やアップロードはありません。非表示・収納・静止中もキャプチャは続きます。削除か終了で停止し、終了時にミラーとグループは消去されます。**

[Build & CI](RELEASING.md) · [Issues](https://github.com/AresNing/Portal/issues)
