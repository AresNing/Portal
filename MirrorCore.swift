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
