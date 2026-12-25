import AppKit
import ScreenCaptureKit

private struct Failure: Error { let reason: String }
private func check(_ value: Bool, _ text: String) throws {
  guard value else { throw Failure(reason: text) }
  print("PASS", text)
  fflush(stdout)
}
private func delay(_ seconds: Double) async {
  try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
}
@MainActor private func until(_ timeout: Double, _ condition: () -> Bool) async -> Bool {
  let start = ProcessInfo.processInfo.systemUptime
  while !condition() {
    if ProcessInfo.processInfo.systemUptime - start > timeout { return false }
    await delay(0.012)
  }
  return true
}
private func corners(_ img: CGImage) -> Bool {
  var rgb = [[UInt8]]()
  for y in [0.065, 0.935] {
    for x in [0.0325, 0.9675] {
      guard
        let tile = img.cropping(
          to: CGRect(
            x: Double(img.width) * x - 2, y: Double(img.height) * y - 2, width: 4, height: 4))
      else { return false }
      var b = [UInt8](repeating: 0, count: 4)
      b.withUnsafeMutableBytes { ptr in
        let c = CGContext(
          data: ptr.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        c?.draw(tile, in: CGRect(x: 0, y: 0, width: 1, height: 1))
      }
      rgb.append(Array(b.prefix(3)))
    }
  }
  print("crop", img.width, img.height, "TL TR BL BR", rgb)
  return rgb[0][0] > 180 && rgb[0][1] < 100 && rgb[1][1] > 180 && rgb[2][2] > 180 && rgb[3][0] > 180
    && rgb[3][1] > 60 && rgb[3][2] < 90
}

@MainActor func captureTest() async {
  guard CGPreflightScreenCaptureAccess() else {
    print("BLOCKED screen capture preflight")
    exit(2)
  }
  let app = Portal()
  app.hub.observe()
  let path = Bundle.main.executableURL!.deletingLastPathComponent()
  guard CommandLine.arguments.count == 2, let pid = Int32(CommandLine.arguments[1]),
    let input = FileHandle(forWritingAtPath: path.appendingPathComponent("events").path)
  else { exit(2) }
  func send(_ s: String) { input.write(Data((s + "\n").utf8)) }
  var result: Int32 = 1
  do {
    await delay(2.5)
    try check(
      NSRunningApplication(processIdentifier: pid)?.executableURL?.path
        == path.appendingPathComponent("PortalTest.app/Contents/MacOS/PortalTest").path,
      "fixture identity")
    let content = try await SCShareableContent.excludingDesktopWindows(
      true, onScreenWindowsOnly: true)
    guard
      let source = content.windows.first(where: {
        $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width == 560
      })
    else { throw Failure(reason: "fixture unavailable") }
    let f = source.frame
    let top = NSScreen.screens.first!.frame.maxY
    let rect = CGRect(x: f.minX + 80, y: f.maxY - 270, width: 400, height: 200)
    let r = screenRect(rect, top: top)
    print("fixture bounds", f, "selection", r)
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(r) }) else {
      throw Failure(reason: "selection outside display")
    }
    let region = Region(frame: screen.frame)
    let local = r.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
    region.begin(CGPoint(x: local.maxX, y: local.maxY))
    region.drag(local.origin)
    let selected = region.box.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
    try check(selected == r, "reverse drag")
    await app.start(source.windowID, pid, screenRect(selected, top: top), selected, group: nil)
    guard let c = app.cards.first else { throw Failure(reason: "stream creation") }
    try check(await until(5) { c.last != nil }, "received real SCStream frame")
    try check(corners(c.last!), "crop orientation and corners")
    func bright() -> Bool {
      guard let frame = c.last else { return false }
      return fingerprint(frame).filter { $0 > 160 }.count > 300
    }
    try check(!bright(), "dark source")
    await app.start(source.windowID, pid, rect, r, group: nil)
    guard let extra = app.cards.first(where: { $0 !== c }) else {
      throw Failure(reason: "second stream")
    }
    try check(await until(5) { extra.last != nil }, "second subscription active")
    try check(app.hub.sessionCount == 1 && app.hub.subscriptionCount == 2, "shared source")
    extra.close()
    try check(
      await until(4) { app.hub.sessionCount == 1 && app.hub.subscriptionCount == 1 && extra.last == nil },
      "last remaining subscription survives")
    c.setHover(true)
    c.buttons[1].performClick(nil)
    c.buttons[3].performClick(nil)
    await delay(10)
    try check(c.docked && c.watcher != nil && c.alertCount == 0, "10 s static, no alert")
    let cover = NSWindow(
      contentRect: screenRect(f, top: top).insetBy(dx: -125, dy: -100), styleMask: .borderless,
      backing: .buffered, defer: false)
    cover.isReleasedWhenClosed = false
    cover.backgroundColor = .systemGray
    cover.orderFrontRegardless()
    send("move")
    await delay(0.6)
    try check(c.docked && c.alertCount == 0, "move and cover without false alert")
    let moved = try await SCShareableContent.excludingDesktopWindows(
      true, onScreenWindowsOnly: true)
    let after = moved.windows.first {
      $0.windowID == source.windowID && $0.owningApplication?.processID == pid
    }
    try check(
      after?.frame.origin != f.origin
        && after.map { cover.frame.contains(screenRect($0.frame, top: top)) } == true,
      "source moved inside cover")
    send("light")
    try check(await until(3) { bright() && c.pending != nil }, "short flash received")
    send("dark")
    try check(await until(1) { !bright() && c.pending == nil }, "flash cancelled")
    await delay(0.5)
    try check(c.docked && c.watcher != nil && c.alertCount == 0, "no flash alert")
    for (i, cmd) in ["light", "dark"].enumerated() {
      if i > 0 {
        c.setHover(true)
        c.buttons[1].performClick(nil)
        c.buttons[3].performClick(nil)
      }
      let start = ProcessInfo.processInfo.systemUptime
      send(cmd)
      let success = await until(5) { c.alertCount == i + 1 && !c.docked && c.w.isVisible }
      print(cmd, "to visible ms", Int(1000 * (ProcessInfo.processInfo.systemUptime - start)))
      try check(
        success && !c.stopped && c.notification && bright() == (i == 0) && c.watcher == nil,
        "one-shot " + cmd)
      await delay(1.2)
      try check(c.alertCount == i + 1 && c.pending == nil, "no repeat " + cmd)
    }
    cover.close()
    c.setHover(true)
    c.buttons[1].performClick(nil)
    c.buttons[0].performClick(nil)
    let held = c.image.image
    send("light")
    try check(await until(4) { app.hub.sessionCount == 0 && !bright() }, "freeze stopped last stream")
    await delay(0.7)
    try check(
      c.image.image === held && c.alertCount == 2 && c.watcher == nil,
      "freeze cancels watch and keeps displayed image")
    c.buttons[0].performClick(nil)
    try check(await until(4) { bright() && c.image.image !== held && c.watcher == nil && !c.frozen }, "resume without rearming")
    send("min")
    try check(await until(4) { c.paused && !c.stopped }, "minimized source paused")
    send("restore")
    await delay(1)
    send("dark")
    try check(await until(4) { !bright() && c.last != nil && !c.paused }, "restore and refresh")
    send("close")
    await delay(2)
    print("source closed", c.stateText)
    try check(c.stopped || c.paused, "interruption detected")
    send("quit")
    await delay(2)
    print("source exited", c.stateText)
    try check(
      NSRunningApplication(processIdentifier: pid) == nil && c.stopped,
      "source exited without stale live status")
    c.close()
    try check(
      app.cards.isEmpty && c.output == nil && c.last == nil && app.hub.sessionCount == 0,
      "stream references released")
    result = 0
  } catch { print("FAIL", error) }
  app.clear()
  input.closeFile()
  await delay(0.6)
  fflush(stdout)
  exit(result)
}
