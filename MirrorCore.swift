import Foundation

struct MirrorDemand: Equatable {
  let source: UUID
  let binding: Int
  let visible: Bool
  let watch: Bool
  let preview: Bool
  var active: Bool { visible || watch || preview }
}

struct Subscription: Equatable {
  let revision: Int
  let demand: MirrorDemand
}

struct DemandBook {
  private(set) var version = 0
  private(set) var active = [UUID: Subscription]()

  // Replace a complete layout in one transaction, never act on intermediate orderOut.
  mutating func apply(_ snapshot: [UUID: MirrorDemand], version next: Int) -> Set<UUID> {
    guard next > version else { return [] }
    version = next
    let previous = active
    active = [:]
    for (id, demand) in snapshot where demand.active {
      if let old = previous[id], old.demand == demand {
        active[id] = old
      } else {
        active[id] = Subscription(revision: next, demand: demand)
      }
    }
    return Set(previous.keys).union(active.keys).filter { previous[$0] != active[$0] }
  }
}

struct BindingCheck {
  let aspect: CGFloat
  let rect: CGRect
  func fits(_ size: CGSize) -> Bool {
    size.height > 0 && aspect > 0 && abs(size.width / size.height / aspect - 1) <= 0.15 &&
      CGRect(x: 0, y: 0, width: 1, height: 1).contains(rect) &&
      rect.width * size.width >= 48 && rect.height * size.height >= 32
  }
}

struct Candidate {
  private(set) var generation = 0
  private(set) var due: TimeInterval?
  mutating func cancel() {
    generation += 1
    due = nil
  }
  mutating func start(_ now: TimeInterval) -> Int {
    if due == nil { due = now + 0.350 }
    return generation
  }
  func valid(_ token: Int, at now: TimeInterval) -> Bool {
    generation == token && due.map { now >= $0 } == true
  }
}
struct Watch {
  var base: [UInt8]?
  func changed(_ sample: [UInt8]) -> Bool {
    guard let old = base, sample.count == old.count, !sample.isEmpty else { return false }
    var changed = 0
    for i in sample.indices where abs(Int(sample[i]) - Int(old[i])) > 32 { changed += 1 }
    return changed * 100 >= sample.count * 9
  }
}

struct Grace {
  private(set) var deadline: TimeInterval?
  mutating func leave(at now: TimeInterval) {
    if deadline == nil { deadline = now + 1 }
  }
  mutating func resume() { deadline = nil }
  func expired(at now: TimeInterval) -> Bool { deadline.map { $0 <= now } ?? false }
}

enum CachePolicy {
  static let soft = 64 << 20, hard = 96 << 20
  static func limit(age: TimeInterval, pressure: Bool) -> Int {
    pressure || age >= 60 ? 640 : 1280
  }
  static func fits(_ cost: Int, used: Int) -> Bool {
    cost >= 0 && used >= 0 && cost <= hard - used
  }
}

struct StartupQueue {
  enum Priority: Int { case direct, normal, preview }
  private var waiting = [UUID]()
  private var priorities = [UUID: Priority]()
  private(set) var running = [UUID: Priority]()
  mutating func request(_ id: UUID, _ priority: Priority) {
    guard running[id] == nil else { return }
    if priorities[id] == nil { waiting.append(id) }
    priorities[id] = priority
  }
  mutating func cancel(_ id: UUID) {
    waiting.removeAll { $0 == id }
    priorities[id] = nil
  }
  mutating func finish(_ id: UUID) { running[id] = nil }
  mutating func take(directOnly: Bool = false) -> UUID? {
    guard running.count < 4 else { return nil }
    for priority in [Priority.direct, .normal, .preview] {
      if directOnly && priority != .direct { return nil }
      if priority != .direct && running.values.filter({ $0 != .direct }).count >= 3 { continue }
      if priority == .preview && running.values.contains(.preview) { continue }
      guard let i = waiting.firstIndex(where: { priorities[$0] == priority }) else { continue }
      let id = waiting.remove(at: i)
      running[id] = priority
      priorities[id] = nil
      return id
    }
    return nil
  }
}

struct HoverIntent {
  private var targets = [UUID]()
  private var since: TimeInterval = 0
  mutating func update(_ ids: [UUID], at now: TimeInterval, dragging: Bool) -> Set<UUID> {
    let next = dragging ? [] : Array(ids.prefix(3))
    if targets != next { targets = next; since = now }
    return now - since >= 0.25 ? Set(targets) : []
  }
}

extension DemandBook {
  var sources: [UUID: [UUID: Subscription]] {
    var groups = [UUID: [UUID: Subscription]]()
    for (id, subscription) in active {
      groups[subscription.demand.source, default: [:]][id] = subscription
    }
    return groups
  }
}

struct FrameClock {
  private(set) var next: Double?
  mutating func accept(_ time: Double, fps: Int) -> Bool {
    guard fps > 0, time.isFinite else { return false }
    let period = 1 / Double(fps)
    if let next, time + 0.002 < next { return false }
    next = max(time - period * 0.25, next ?? time) + period
    return true
  }
}

enum Load: Int {
  case normal, busy, severe
  func fps(_ demand: MirrorDemand, interacting: Bool) -> Int {
    if demand.watch { return 12 }
    if demand.visible { return interacting ? [12,12,8][rawValue] : [12,8,4][rawValue] }
    return demand.preview ? [4,2,0][rawValue] : 0
  }
}

struct LoadControl {
  private(set) var level = Load.normal
  private var changed: TimeInterval?
  private var target = Load.normal
  mutating func update(_ sample: Load, at now: TimeInterval) -> Bool {
    if sample == level { changed = nil; return false }
    if target != sample || changed == nil { changed = now; target = sample }
    let delay = sample.rawValue > level.rawValue ? 0.25 : 5
    guard now - (changed ?? now) >= delay else { return false }
    level = sample
    changed = nil
    return true
  }
}
