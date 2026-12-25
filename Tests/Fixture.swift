import AppKit

final class Target: NSView {
  var bright = false
  override func draw(_ dirty: NSRect) {
    NSColor(white: 0.32, alpha: 1).setFill()
    bounds.fill()
    let r = CGRect(x: 80, y: 70, width: 400, height: 200)
    (bright ? NSColor.white : NSColor.black).setFill()
    r.fill()
    for (i, p) in [
      CGPoint(x: 80, y: 244), CGPoint(x: 454, y: 244), CGPoint(x: 80, y: 70),
      CGPoint(x: 454, y: 70),
    ].enumerated() {
      [NSColor.red, .green, .blue, .orange][i].setFill()
      CGRect(origin: p, size: CGSize(width: 26, height: 26)).fill()
    }
    ((bright ? "B  /  LIGHT" : "A  /  DARK") as NSString).draw(
      at: CGPoint(x: 180, y: 145),
      withAttributes: [
        .foregroundColor: bright ? NSColor.black : NSColor.white,
        .font: NSFont.monospacedSystemFont(ofSize: 30, weight: .bold),
      ])
    ("Portal   /   ScreenCaptureKit   •   Fixture" as NSString).draw(
      at: CGPoint(x: 80, y: 294),
      withAttributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 16)])
  }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let screen = NSScreen.screens.first!
let w = NSWindow(
  contentRect: CGRect(x: 0, y: 0, width: 560, height: 340),
  styleMask: [.titled, .miniaturizable, .resizable, .closable], backing: .buffered, defer: false)
w.title = "Portal Capture Fixture"
w.isReleasedWhenClosed = false
let canvas = Target(frame: CGRect(x: 0, y: 0, width: 560, height: 340))
w.contentView = canvas
w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
w.setFrameOrigin(CGPoint(x: screen.frame.midX - 280, y: screen.frame.midY - 170))
w.makeKeyAndOrderFront(nil)
app.activate()
print("fixture", getpid(), w.windowNumber, w.frame, w.isVisible, w.isOnActiveSpace)
fflush(stdout)
DispatchQueue.global().async {
  while let command = readLine() {
    DispatchQueue.main.async {
      switch command {
      case "light", "dark":
        canvas.bright = command == "light"
        canvas.needsDisplay = true
        canvas.displayIfNeeded()
      case "move": w.setFrameOrigin(CGPoint(x: w.frame.minX - 100, y: w.frame.minY - 60))
      case "min": w.miniaturize(nil)
      case "restore": w.deminiaturize(nil)
      case "close": w.close()
      case "quit": app.terminate(nil)
      default: break
      }
    }
  }
  DispatchQueue.main.async { app.terminate(nil) }
}
app.run()
