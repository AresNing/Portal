import AppKit

// One synthetic process can own several windows. Codes occupy 56 x 8 points.
final class Pattern: NSView {
  var marks = [[Int]]()
  var light = false
  var tick = 0
  override var isFlipped: Bool { true }

  override func draw(_ dirty: NSRect) {
    NSColor(white: (light ? 0.86 : 0.06) + CGFloat(tick % 2) * 0.06, alpha: 1).setFill()
    bounds.fill()
    for m in marks {
      let word = 64 | (m[2] << 1) | (light ? 1 : 0)
      for bit in 0..<7 {
        (word & (1 << bit) == 0 ? NSColor.black : NSColor.white).setFill()
        CGRect(x: m[0] + 4 + bit * 8, y: m[1] + 4, width: 8, height: 8).fill()
      }
    }
  }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let args = CommandLine.arguments
let width = Int(args[1])!
let layout = try JSONDecoder().decode([[[Int]]].self, from: Data(args[3].utf8))
var windows = [NSWindow]()
var views = [Pattern]()
for marks in layout {
  let rect = CGRect(x: 0, y: 0, width: width, height: width / 2)
  let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
  w.hasShadow = false
  let view = Pattern(frame: rect)
  view.marks = marks
  w.contentView = view
  w.center()
  w.orderFrontRegardless()
  windows.append(w)
  views.append(view)
}
print(windows.map { String($0.windowNumber) }.joined(separator: ","))
fflush(stdout)

func paint(_ light: Bool) {
  for view in views {
    view.light = light
    view.tick += 1
    view.needsDisplay = true
    view.displayIfNeeded()
  }
}

var timer: Timer?
if args[2] != "static" {
  timer = Timer.scheduledTimer(withTimeInterval: 1 / (args[2] == "video" ? 30.0 : 12.0),
                               repeats: true) { _ in paint(false) }
}
DispatchQueue.global().async {
  while let command = readLine() {
    if command == "light" {
      DispatchQueue.main.async {
        timer?.invalidate()
        paint(true)
        print(ProcessInfo.processInfo.systemUptime)
        fflush(stdout)
      }
    }
  }
  exit(0)
}
app.run()
