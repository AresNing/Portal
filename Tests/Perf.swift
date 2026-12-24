import AppKit
import ScreenCaptureKit

private func sleepMs(_ ms: Int) async {
  try? await Task.sleep(nanoseconds: UInt64(ms)*1000000)
}
private func now() -> Double { ProcessInfo.processInfo.systemUptime }
private func report(_ s: String) { print(s); fflush(stdout) }

@MainActor func captureTest() async {
  let args = CommandLine.arguments
  guard args.count == 6 else { exit(2) }
  let n = Int(args[1])!, sources = Int(args[2])!, width = Int(args[3])!
  let mode = args[4], duration = Double(args[5])!
  let replay = ProcessInfo.processInfo.environment["REPLAY"] == "1"
  guard replay || CGPreflightScreenCaptureAccess() else { report("BLOCKED"); exit(2) }
  let app = Portal()
  let pid = Int32(ProcessInfo.processInfo.environment["FIXTURE"]!)!
  let path = Bundle.main.executableURL!.deletingLastPathComponent()
  await sleepMs(replay ? 100 : 1200)
  var targets = [SCWindow]()
  if !replay {
    guard NSRunningApplication(processIdentifier:pid)?.executableURL?.path ==
      path.appendingPathComponent("PortalTest.app/Contents/MacOS/PortalTest").path,
      let content = try? await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
      else { exit(3) }
    let windows = content.windows.filter { $0.owningApplication?.processID == pid &&
      $0.windowLayer == 0 && abs(Int($0.frame.width) - width) < 50 }
    if let f = windows.first?.frame { FileHandle.standardError.write(Data("source \(f.size)\n".utf8)) }
    guard windows.count == sources else {
      report("fixture windows \(content.windows.filter{$0.owningApplication?.processID == pid}.map{$0.frame})")
      exit(4)
    }
    targets = windows
  }
  var inputs = [[CIImage]]()
  if replay {
    for _ in 0..<sources {
      inputs.append([UInt8(10),28,240].map { v in
        CIImage(bitmapData:Data(repeating:v,count:width*width*8),bytesPerRow:width*8,
          size:CGSize(width:width*2,height:width),format:.BGRA8,colorSpace:CGColorSpaceCreateDeviceRGB())
          .settingAlphaOne(in:CGRect(x:0,y:0,width:width*2,height:width))
      })
    }
  }
  var light = false, tick = 0
  let queues = (0..<n).map { DispatchQueue(label:"perf.\($0)") }
  let screen = NSScreen.screens.first!
  var frames = Array(repeating:0,count:n)
  for i in 0..<n {
    let old = app.cards
    if replay {
      let c = Card(frame:CGRect(x:100,y:100,width:240,height:120),source:.current)
      app.add(c)
      c.output = Frames(CGRect(x:0,y:0,width:240/Double(width),height:240/Double(width)))
    } else {
      let source = targets[i % sources]
      let rect = CGRect(x:source.frame.minX+20,y:source.frame.minY+60,width:240,height:120)
      await app.start(source.windowID,pid,rect,screenRect(rect,top:screen.frame.maxY),group:nil)
    }
    guard let c = app.cards.first(where:{ card in !old.contains(where:{$0 === card}) }) else { exit(5) }
    c.countFrame = { frames[i] += 1 }
    if replay { c.output!.receive = { [weak c] img in c?.accept(img) } }
    let f = screen.visibleFrame
    c.w.setFrameOrigin(CGPoint(x:f.minX+CGFloat(i%5)*(f.width-240)/4,
      y:f.minY+CGFloat(i/5)*(f.height-120)/3))
  }
  let cards = app.cards
  func pushFrames() {
    for (i,c) in cards.enumerated() {
      let img = inputs[i%sources][light ? 2 : tick%2]
      let output = c.output!
      queues[i].async(execute: DispatchWorkItem { output.render(img) })
    }
    tick += 1
  }
  var timer: Timer?
  if replay {
    pushFrames()
    if ProcessInfo.processInfo.environment["MOTION"] == "moving" {
      timer = Timer.scheduledTimer(withTimeInterval:1/12.0,repeats:true) { _ in MainActor.assumeIsolated { pushFrames() } }
    }
  }
  for _ in 0..<100 where cards.contains(where:{$0.last == nil}) { await sleepMs(40) }
  guard cards.count == n && cards.allSatisfy({$0.last != nil}) else { exit(6) }
  let watch = mode.contains("watch")
  for c in cards {
    if watch { c.act(c.buttons[1]) }
    if mode.hasPrefix("dock") { c.dock() }
    if mode == "freeze" { c.act(c.buttons[0]) }
    if mode == "hide" { app.library.hide(c) }
  }
  await sleepMs(900)
  report("START")
  let initial = frames, start = now()
  await sleepMs(Int(duration*1000))
  let dt = now()-start
  let fps = zip(frames,initial).map { Double($0-$1)/dt }
  guard cards.allSatisfy({ ($0.watcher != nil) == watch && $0.alertCount == 0 &&
    $0.docked == mode.hasPrefix("dock") && $0.frozen == (mode == "freeze") &&
    (mode != "hide" || !$0.w.isVisible) }) else { report("invalid state"); exit(7) }
  report("END \(fps.reduce(0,+)/Double(max(n,1))) \(fps.min() ?? 0)")
  await sleepMs(500)
  if watch {
    await sleepMs(250)
    let t = now()
    if replay { light = true; if timer == nil { pushFrames() } }
    FileHandle.standardOutput.write(Data("LIGHT\n".utf8))
    var times = Array(repeating:-1,count:n)
    while now()-t < 3 && times.contains(-1) {
      await sleepMs(5)
      for (i,c) in cards.enumerated() where times[i]<0 && c.alertCount == 1 && !c.docked && c.w.isVisible {
        times[i] = Int((now()-t)*1000)
      }
    }
    report("MS "+times.map(String.init).joined(separator:","))
  }
  timer?.invalidate()
  for c in cards { c.close() }
  if replay { exit(0) }
  for _ in 0..<100 where cards.contains(where:{!$0.didStopCapture}) { await sleepMs(20) }
  exit(cards.allSatisfy({$0.didStopCapture}) ? 0 : 8)
}
