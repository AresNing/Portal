import AppKit
import ScreenCaptureKit

private struct Target: Decodable {
  let pid: Int32
  let window: UInt32
  let rect: [Int]
  let code: Int
  let mode: String
}

private func uptime() -> Double { ProcessInfo.processInfo.systemUptime }
private func emit(_ name: String, _ card: Int = -1, _ value: Int = 0) {
  print("P0", uptime(), name, card, value)
  fflush(stdout)
}
private func waitMs(_ ms: Int) async {
  try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
}

// Decode the synthetic marker only at transitions. No image leaves the process.
private func decode(_ image: CGImage) -> Int {
  var code = 0
  for bit in 0..<7 {
    let x = CGFloat(image.width) * CGFloat(8 + bit * 8) / 240
    let y = CGFloat(image.height) * 8 / 120
    guard let tile = image.cropping(to: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
    else { return -1 }
    var gray = UInt8(0)
    let success = withUnsafeMutableBytes(of: &gray) { bytes -> Bool in
      guard let ctx = CGContext(data: bytes.baseAddress, width: 1, height: 1,
        bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
      ctx.draw(tile, in: CGRect(x: 0, y: 0, width: 1, height: 1))
      return true
    }
    if !success || (64...191).contains(gray) { return -1 }
    if gray > 191 { code |= 1 << bit }
  }
  return code
}

// Test-only hooks inserted into a temporary main.swift. All run on the main queue.
private var indices = [ObjectIdentifier: Int]()
private var counts = [Int]()
private var lastCodes = [Int]()
private var shownCodes = [Int]()
private var changing = false
private var counters = true

func phaseObserve(_ c: Card, _ frame: CGImage, _ commit: Bool) {
  guard let i = indices[ObjectIdentifier(c)] else { return }
  if !commit && counters { counts[i] += 1 }
  let previous = commit ? shownCodes[i] : lastCodes[i]
  if previous != -1 && !changing { return }
  let code = decode(frame)
  if code == -1 { emit("badMarker", i); exit(10) }
  if code == previous { return }
  if commit { shownCodes[i] = code } else { lastCodes[i] = code }
  emit(commit ? "commit" : "receive", i, code)
}

func phaseEvent(_ c: Card, _ event: String) {
  if let i = indices[ObjectIdentifier(c)] { emit(event, i) }
}

@MainActor func captureTest() async {
  let args = CommandLine.arguments
  guard args.count == 4, let width = Int(args[1]),
    let targets = try? JSONDecoder().decode([Target].self, from: Data(args[2].utf8)),
    CGPreflightScreenCaptureAccess(), let screen = NSScreen.screens.first else { exit(2) }
  counters = args[3] == "on"
  let app = Portal()
  let executable = Bundle.main.executableURL!.deletingLastPathComponent()
    .appendingPathComponent("PortalTest.app/Contents/MacOS/PortalTest").path
  await waitMs(1200)
  guard let content = try? await SCShareableContent.excludingDesktopWindows(
    true, onScreenWindowsOnly: true) else { exit(3) }
  counts = Array(repeating: 0, count: targets.count)
  lastCodes = Array(repeating: -1, count: targets.count)
  shownCodes = lastCodes
  emit("startup")
  for (i, t) in targets.enumerated() {
    guard NSRunningApplication(processIdentifier: t.pid)?.executableURL?.path == executable,
      let window = content.windows.first(where: {
        $0.windowID == t.window && $0.owningApplication?.processID == t.pid &&
        $0.windowLayer == 0 && Int($0.frame.width) == width && Int($0.frame.height) == width / 2
      }) else { emit("missing", i); exit(4) }
    let pick = CGRect(x: window.frame.minX + CGFloat(t.rect[0]),
      y: window.frame.minY + CGFloat(t.rect[1]), width: 240, height: 120)
    emit("request", i)
    await app.start(t.window, t.pid, pick, screenRect(pick, top: screen.frame.maxY), group: nil)
    guard app.cards.count == i + 1 else { exit(5) }
  }
  let cards = app.cards
  for _ in 0..<100 where shownCodes.contains(-1) { await waitMs(40) }
  for (i, t) in targets.enumerated() {
    guard lastCodes[i] == t.code && shownCodes[i] == t.code && cards[i].w.isVisible
    else { emit("wrongFirst", i); exit(6) }
    emit("visible", i, shownCodes[i])
  }
  for (i, c) in cards.enumerated() {
    let mode = targets[i].mode
    if mode.hasSuffix("watch") { c.act(c.buttons[1]) }
    if mode.hasPrefix("dock") { c.dock() }
    if mode == "freeze" { c.act(c.buttons[0]) }
    if mode == "hide" { app.library.hide(c) }
  }
  emit("grace")
  await waitMs(1000)
  emit("settle")
  let dormant = !cards.isEmpty && targets.allSatisfy { ["hide","freeze","dock"].contains($0.mode) }
  if dormant {
    for _ in 0..<200 where app.hub.sessionCount != 0 { await waitMs(20) }
    guard app.hub.sessionCount == 0 else { exit(13) }
  }
  emit("sessions", -1, app.hub.sessionCount)
  await waitMs(250)
  let initial = counts
  emit("steady")
  await waitMs(30500)
  emit("endSteady")
  for (i, c) in cards.enumerated() {
    let mode = targets[i].mode
    guard (c.watcher != nil) == mode.hasSuffix("watch"), c.alertCount == 0,
      c.docked == mode.hasPrefix("dock"), c.frozen == (mode == "freeze"),
      c.w.isVisible == (mode != "hide"), !c.stopped, !c.paused else { exit(7) }
    if counters {
      emit("deliveries", i, counts[i] - initial[i])
      if ["hide","freeze","dock"].contains(mode) && counts[i] != initial[i] { exit(14) }
    }
  }
  let selection = targets.first?.mode == "selection"
  if selection { app.showSelection(on: screen) }
  if selection || targets.contains(where: { $0.mode.hasSuffix("watch") || $0.mode == "hide" }) {
    changing = true
    emit("light")
    if targets.contains(where: { $0.mode == "hide" }) {
      await waitMs(200)
      for (i, c) in cards.enumerated() where targets[i].mode == "hide" {
        emit("reveal", i)
        c.reveal()
      }
    }
    for _ in 0..<600 {
      if targets.indices.allSatisfy({ i in
        lastCodes[i] == targets[i].code + (targets[i].mode == "freeze" ? 0 : 1) &&
          (!targets[i].mode.hasSuffix("watch") || cards[i].alertCount == 1)
      }) { break }
      await waitMs(5)
    }
    if selection {
      guard cards.first?.w.isVisible == false else { exit(11) }
      emit("selectionEnd")
      app.finish(nil)
    }
    for (i, c) in cards.enumerated() {
      let t = targets[i]
      let expected = t.code + (t.mode == "freeze" ? 0 : 1)
      emit("restored", i, shownCodes[i])
      guard c.w.isVisible, !c.docked, shownCodes[i] == expected, lastCodes[i] == expected,
        c.alertCount == (t.mode.hasSuffix("watch") ? 1 : 0) else { exit(9) }
    }
  }
  emit("cleanup")
  cards.forEach { $0.close() }
  for _ in 0..<200 where app.hub.sessionCount != 0 { await waitMs(20) }
  guard app.hub.sessionCount == 0 else { exit(8) }
  emit("done")
  exit(0)
}

func phaseRegister(_ c: Card) {
  indices[ObjectIdentifier(c)] = indices.count
}
