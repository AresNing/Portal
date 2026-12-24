#if os(Linux)
import Foundation

// The real hub, scheduler and render queues run against deterministic in-memory endpoints.
typealias CGImage = Int
struct CIImage {
  let value: Int
  let extent = CGRect(x: 0, y: 0, width: 640, height: 320)
}
enum CIContextOption { case cacheIntermediates }
class CIContext {
  init(options: [CIContextOption: Bool]) {}
  func createCGImage(_ image: CIImage, from rect: CGRect) -> Int? {
    if image.value == 13 && rect.minX == 0 { return nil }
    return image.value + Int(rect.minX)
  }
}
func cropBox(_ rect: CGRect, width: CGFloat, height: CGFloat) -> CGRect {
  CGRect(x: rect.minX * width, y: 0, width: width * rect.width, height: height)
}
func fingerprint(_ image: CGImage) -> [UInt8] { [UInt8(truncatingIfNeeded: image)] }
func tr(_ s: String) -> String { s }
var permitted = true
func CGPreflightScreenCaptureAccess() -> Bool { permitted }
class NSRunningApplication: NSObject {
  var isTerminated = false
  let processIdentifier: Int32 = 1
  let processID: Int32 = 1
  let icon = -1
  static let fixture = NSRunningApplication()
  override init() {}
  convenience init?(processIdentifier: Int32) { self.init() }
  override func isEqual(_ object: Any?) -> Bool { object is NSRunningApplication }
}
class SCShareableContent {
  let windows = (1...20).map { Window(windowID: UInt32($0)) }
  static func excludingDesktopWindows(_ exclude: Bool, onScreenWindowsOnly: Bool) async throws -> SCShareableContent {
    SCShareableContent()
  }
}
struct Window {
  let windowID: UInt32
  let owningApplication: NSRunningApplication? = .fixture
  let frame = CIImage(value: 0).extent
}
struct SCContentFilter {
  let desktopIndependentWindow: Window
  let pointPixelScale = 1
}
typealias CMTimeScale = Int32
struct CMTime { let value: Int; let timescale: Int32 }
class SCStreamConfiguration {
  var width = 0, height = 0, queueDepth = 0
  var showsCursor = true, capturesAudio = true, ignoreShadowsSingleWindow = false
  var preservesAspectRatio = false, scalesToFit = false
  var minimumFrameInterval = CMTime(value: 1, timescale: 12)
}
enum State { case stopped, suspended }
class Frames {
  init(_ rect: CGRect) {}
  var enabled = true
  var receive: ((CGImage) -> Void)?
  var forward: ((CIImage) -> Void)?
  var state: ((State) -> Void)?
}
class SCStream {
  enum Output { case screen }
  static var started = [SCStream]()
  static var stopped = 0
  static var deferStop = false
  static var pendingStop: ((Error?) -> Void)?
  let output: Frames
  init(filter: SCContentFilter, configuration: SCStreamConfiguration, delegate: Frames) { output = delegate }
  func addStreamOutput(_ out: Frames, type: Output, sampleHandlerQueue: DispatchQueue) throws {}
  func startCapture() async throws { await MainActor.run { Self.started.append(self) } }
  func updateConfiguration(_ config: SCStreamConfiguration) async throws {}
  func stopCapture() async throws { }
  func stopCapture(completionHandler: @escaping (Error?) -> Void) {
    Self.stopped += 1
    if Self.deferStop { Self.pendingStop = completionHandler } else { completionHandler(nil) }
  }
  func push(_ value: Int) { output.forward?(CIImage(value: value)) }
}
class View { var image: Int?; var isEnabled = false; var title = "" }
class Card {
  let mirrorID = UUID()
  var sourceID: UUID?
  var source = NSRunningApplication.fixture
  var windowID: UInt32 = 1
  var bindingRevision = 1, recoveryID = 0, waitStage = 0, cacheBytes = 0
  var aspect: CGFloat = 2
  var thawing = false, retryRequired = false
  var stopped = false, paused = false, frozen = false, masked = false, closed = false
  var cached = false, recovering = false, moving = false, expanded = false, previewing = false
  var region = CGRect(x: 0, y: 0, width: 0.25, height: 1)
  var last: Int?
  var output: Frames?
  var watcher: Watch?
  let image = View(), buttons = [View(), View()]
  var frameTime: TimeInterval = 0
  func layoutMirror() {}
  func interrupt(_ state: State) { paused = true; stopped = state == .stopped }
  func show(_ value: Int) { image.image = value }
  func accept(_ value: Int, comparison: [UInt8]?) { last = value; paused = false; recovering = false }
}
class Portal {
  var cards = [Card]()
  var demands = DemandBook()
  var capsule: Portal?
  var notices = 0
  lazy var hub = CaptureHub(self)
  func notice(_ text: String) { notices += 1 }
  func hidePreview() {}
  func layoutChanged() { DispatchQueue.main.async { self.hub.sync() } }
  func apply(_ cards: [Card]) {
    let map = Dictionary(uniqueKeysWithValues: cards.map { c in
      (c.mirrorID, MirrorDemand(source: c.sourceID!, binding: c.bindingRevision, visible: !c.previewing,
        watch: c.watcher != nil, preview: c.previewing))
    })
    let version = demands.version + 1
    _ = demands.apply(map, version: version)
    hub.sync()
  }
}

@main enum Integration {
  @MainActor static func until(_ condition: () -> Bool, line: Int = #line) async {
    for _ in 0..<500 {
      if condition() { return }
      try? await Task.sleep(nanoseconds: 5_000_000)
    }
    fatalError("timeout at line \(line)")
  }
  @MainActor static func main() async {
    let portal = Portal()
    let source = UUID()
    let cards = (0..<20).map { i -> Card in
      let card = Card()
      card.sourceID = source
      card.region.origin.x = CGFloat(i % 4) / 4
      return card
    }
    portal.cards = cards
    let hub = portal.hub
    portal.apply(cards)
    await until { SCStream.started.count == 1 }
    let stream = SCStream.started[0]
    stream.push(100)
    await until { cards.allSatisfy { $0.last != nil } }
    for (i, c) in cards.enumerated() { precondition(c.last == 100 + 160*(i%4)) }
    cards[1].watcher = Watch(base: [0])
    cards[2].previewing = true
    portal.apply(cards)
    stream.push(13)
    var confirmed = false
    hub.afterPending(cards[1]) {
      precondition(cards[1].last == 173)
      confirmed = true
    }
    await until { confirmed && cards[0].paused && cards[2].last == 333 }
    precondition(SCStream.started.count == 1)
    cards[1].watcher = nil
    cards[2].previewing = false
    stream.push(100)
    await until { cards[0].last == 100 && !cards[0].paused }
    print("PASS mixed consumers, ordered monitor confirmation and isolated crop failure")
    portal.apply([cards[0]])
    precondition(hub.sessionCount == 1 && hub.subscriptionCount == 1)
    portal.apply([cards[1]])
    await until { cards[1].last == 260 }
    precondition(SCStream.stopped == 0)
    portal.apply([])
    precondition(!stream.output.enabled)
    portal.apply([cards[0]])
    stream.push(22)
    await until { cards[0].last == 22 }
    portal.apply([])
    await until { hub.sessionCount == 0 }
    precondition(SCStream.stopped == 1)
    portal.apply([cards[0]])
    await until { SCStream.started.count == 2 }
    stream.push(71)
    SCStream.started[1].push(31)
    await until { cards[0].last == 31 }
    cards[0].frozen = true
    portal.apply([])
    await until { hub.sessionCount == 0 }
    precondition(SCStream.stopped == 2)
    cards[0].frozen = false
    portal.apply(cards)
    await until { SCStream.started.count == 3 }
    let reconnect = SCStream.started[2]
    reconnect.push(12)
    await until { cards[0].last == 12 }
    reconnect.push(14)
    await until { cards[0].last == 14 }
    reconnect.output.state?(.stopped)
    await until { SCStream.started.count == 4 }
    SCStream.started[3].push(45)
    await until { cards[0].last == 45 }
    precondition(SCStream.started.count == 4 && hub.sessionCount == 1)
    reconnect.push(99)
    try? await Task.sleep(nanoseconds: 150_000_000)
    precondition(cards[0].last == 45, "old stream wrote into a restarted session")
    SCStream.deferStop = true
    cards.forEach { $0.frozen = true }
    portal.apply([])
    precondition(SCStream.pendingStop != nil)
    cards.forEach { $0.frozen = false }
    portal.apply(cards)
    portal.apply(cards)
    precondition(SCStream.started.count == 4)
    SCStream.deferStop = false
    SCStream.pendingStop?(nil)
    SCStream.pendingStop = nil
    await until { SCStream.started.count == 5 }
    SCStream.started[4].push(78)
    await until { cards[0].last == 78 }
    print("PASS static trailing update, shared retry, single restart during stop")
    for (i, card) in cards.enumerated() {
      card.windowID = UInt32(i+1)
      card.sourceID = UUID()
      card.bindingRevision += 1
    }
    portal.apply(cards)
    await until { SCStream.started.count == 8 }
    hub.promote(cards[19])
    await until { SCStream.started.count == 9 }
    var fed = 5
    while fed < 25 {
      await until { SCStream.started.count > fed }
      let end = SCStream.started.count
      precondition(end-fed <= 4)
      for i in fed..<end { SCStream.started[i].push(800+i) }
      fed = end
    }
    await until { cards.allSatisfy { ($0.last ?? 0) > 800 } }
    precondition(hub.sessionCount == 20 && hub.subscriptionCount == 20)
    print("PASS 20 independent sources, bounded startup, direct promotion")
    try? await Task.sleep(nanoseconds: 1_010_000_000)
    permitted = false
    hub.checkAccess()
    await until { hub.sessionCount == 0 }
    precondition(cards.allSatisfy { $0.masked && $0.last == nil } && portal.notices == 1)
    print("PASS simulated hub: 20 crops, replacement, grace, cold start, late frame, freeze, revocation")
  }
}
#endif
