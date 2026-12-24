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
