import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let args = CommandLine.arguments
let width = Int(args[2])!
var windows = [NSWindow]()
for i in 0..<Int(args[1])! {
  let w = NSWindow(contentRect:CGRect(x:30+i*10,y:60+i*6,width:width,height:width/2),
    styleMask:.titled,backing:.buffered,defer:false)
  w.backgroundColor = .black
  w.title = "Portal Benchmark"
  w.setFrame(NSRect(x:0,y:0,width:width,height:width/2),display:true)
  w.setFrameOrigin(NSPoint(x:NSScreen.screens.first!.frame.midX-CGFloat(width)/2+CGFloat(i*5),y:NSScreen.screens.first!.frame.midY-100))
  w.orderFrontRegardless()
  windows.append(w)
}
var tick = 0, light = false
func paint() {
  tick += 1
  for w in windows {
    w.backgroundColor = NSColor(white:(light ? 0.88 : 0.04)+Double(tick%2)*0.07,alpha:1)
  }
}
if args[3] == "moving" {
  Timer.scheduledTimer(withTimeInterval:1/12.0,repeats:true) { _ in paint() }
}
DispatchQueue.global().async {
  while readLine() != nil { DispatchQueue.main.async { light = true; paint() } }
  exit(0)
}
app.run()
