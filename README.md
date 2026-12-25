# Portal

[English](README.md) · [简体中文](docs/README.zh-Hans.md) · [繁體中文](docs/README.zh-Hant.md) · [繁體香港](docs/README.zh-HK.md) · [日本語](docs/README.ja.md) · [한국어](docs/README.ko.md) · [Español](docs/README.es.md)

[![Portal CI](https://github.com/AresNing/Portal/actions/workflows/portal.yml/badge.svg?branch=main)](https://github.com/AresNing/Portal/actions/workflows/portal.yml) · [Download for Apple Silicon](https://github.com/AresNing/Portal/releases/latest) · macOS 14+

Keep a build log, meeting slide or progress bar visible without switching windows. Portal mirrors a region of a window into a floating panel. When the picture changes, a tucked-away panel can pop back out.

![Portal library with three simulated windows](docs/library.png)

## Try it with a build log

1. Download the arm64 ZIP and SHA256SUMS from the [latest release](https://github.com/AresNing/Portal/releases/latest). In the download directory run `shasum -a 256 -c SHA256SUMS`. Unzip and drag Portal into Applications.
2. This MVP is ad hoc signed and **not notarized by Apple**. If macOS blocks it, review the source and checksum before choosing Open Anyway in System Settings → Privacy & Security. Do not disable system protections. Allow Screen Recording for Portal and restart if prompted.
3. Move the pointer to the display with your terminal. Press **⌃⌥P**, drag around the test summary inside one window (at least 48 × 32 points), adjust the corners and press Return. Esc cancels.
4. Hover over the mirror, enable the eye and tuck it away. A substantial change lasting about 350 ms triggers one alert. Click the eye again to rearm. Avoid animated spinners in the region.

| Shortcut | Action |
| --- | --- |
| ⌃⌥P | Create a mirror |
| ⌃⌥A | Search mirrors, create groups and show a group together |
| ⌃⌥, | Settings · change global shortcuts or reset defaults |
| ⌘, | Settings while Portal is active |

Drag to move, scroll or pinch to scale, and double-click to restore size. The lower-right grip resizes without opening the toolbar. Hover over the top capsule to preview recent content. Settings → Appearance changes the language.

## Privacy and limits

- Native Swift, AppKit, SwiftUI and ScreenCaptureKit. Frames are processed in memory. No audio capture, server, account or upload.
- **× hides the panel.** Watching continues while hidden. Freezing cancels watching and detaches that mirror. When no mirror needs a window for display, watching or preview, Portal requests a stop after one second. Quitting clears mirrors and groups. Preferences persist locally.
- Mirrors of one window share capture. Hovering can start a preview. Use the library row’s context menu to retry or explicitly relink a source. The binding follows the window, including browser tab changes. More active sources can increase load. Visual alerts can miss small changes. Interact with the original app using Return to Source.
- [Build, test and release](docs/RELEASING.md) · [Report a bug](https://github.com/AresNing/Portal/issues/new). Use synthetic examples and redact private window content.
