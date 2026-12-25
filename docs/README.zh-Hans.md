# Portal

[English](../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [繁體香港](README.zh-HK.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md)

把编译进度、会议幻灯片或航班状态留在桌面。Portal 将窗口局部变成实时悬浮镜像，画面出现明显变化时可自动展开提醒。

![Portal](library.png)

## [下载与安装](https://github.com/AresNing/Portal/releases/latest) · Apple Silicon · macOS 14+

下载 arm64 ZIP 和 SHA256SUMS，在下载目录运行下方命令，核对成功后解压并拖入「应用程序」。

```sh
shasum -a 256 -c SHA256SUMS
```

本预览版使用临时签名，未经 Apple 公证。首次打开可能被拦截。请在系统设置的隐私与安全性中允许屏幕录制，按提示重启。

## Portal

- **⌃⌥P** 把鼠标移到目标屏幕，在一个窗口内拖选区域，回车创建，Esc 取消。
- **⌃⌥A** 打开全部镜像，搜索、分组或整组同屏。
- **⌃⌥,** 打开设置，修改或重置快捷键。应用内也可按 ⌘,。

悬停点击眼睛后收纳。明显变化持续约 350 毫秒会提醒一次，再点眼睛重新监控。拖动右下角缩放。

**开发版只在本机内存处理，不录音、不上传。隐藏或收纳后监控继续，冻结会取消监控。同窗共享捕获，最后一个普通需求消失 1 秒后请求停流。悬停可启动预览。换标签页仍跟随原窗口，右键镜像可重新关联。退出清空镜像和分组。**

[Build & CI](RELEASING.md) · [Issues](https://github.com/AresNing/Portal/issues)
