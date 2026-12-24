import Foundation

@main enum Checks {
  static func main() {
    let ids = (0..<20).map { _ in UUID() }
    let source = UUID()
    func visible(_ i: Int) -> MirrorDemand {
      MirrorDemand(source: source, binding: 1, visible: true, watch: false, preview: false)
    }
    func page(_ offset: Int) -> [UUID: MirrorDemand] {
      Dictionary(uniqueKeysWithValues: (offset..<offset+4).map { (ids[$0], visible($0)) })
    }
    var book = DemandBook()
    precondition(book.apply(page(0), version: 1).count == 4)
    precondition(book.apply(page(1), version: 2) == [ids[0], ids[4]])
    precondition(book.apply(page(0), version: 1).isEmpty && book.active[ids[4]] != nil)
    precondition(book.apply(page(1), version: 3).isEmpty)
    let watch = MirrorDemand(source: source, binding: 1, visible: false, watch: true, preview: false)
    precondition(book.apply([ids[1]: watch], version: 4).count == 4 && book.active.count == 1)
    let monitor = Watch(base: [76,76,76])
    precondition(monitor.changed([255,255,255]) && !monitor.changed([77,77,77]))
    var candidate = Candidate()
    let old = candidate.start(0)
    candidate.cancel()
    let resumed = candidate.start(0.30)
    precondition(!candidate.valid(old, at: 1) && !candidate.valid(resumed, at: 0.649))
    precondition(candidate.valid(resumed, at: 0.651))
    candidate.cancel()
    precondition(!candidate.valid(resumed, at: 1))
    let check = BindingCheck(aspect: 2, rect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5))
    precondition(check.fits(CGSize(width: 560, height: 280)))
    precondition(!check.fits(CGSize(width: 80, height: 40)) && !check.fits(CGSize(width: 640, height: 640)))
    print("PASS 2 watch cancellation, restart, remapping")
    var grace = Grace()
    for ms in [0,250,500,999] {
      grace.leave(at: 0)
      grace.leave(at: 0.8)
      precondition(!grace.expired(at: Double(ms)/1000) && grace.expired(at: 1))
      grace.resume()
      precondition(!grace.expired(at: 2))
    }
    precondition(CachePolicy.limit(age: 59, pressure: false) == 1280)
    precondition(CachePolicy.limit(age: 60, pressure: false) == 640)
    precondition(!CachePolicy.fits(33 << 20, used: CachePolicy.soft))
    print("PASS 3 grace, cancellation, cache")
    var queue = StartupQueue()
    for id in ids { queue.request(id, .normal) }
    for _ in 0..<3 { precondition(queue.take() != nil) }
    precondition(queue.take() == nil)
    queue.request(ids[19], .direct)
    precondition(queue.take() == ids[19] && queue.running.count == 4)
    var hover = HoverIntent()
    precondition(hover.update(ids, at: 0, dragging: false).isEmpty)
    precondition(hover.update(ids, at: 0.1, dragging: false).isEmpty)
    precondition(hover.update(ids, at: 0.25, dragging: false).count == 3)
    precondition(hover.update(ids, at: 0.26, dragging: true).isEmpty)
    print("PASS 4 reserved slot, promotion, hover")
    let all = Dictionary(uniqueKeysWithValues: ids.map { ($0, visible(0)) })
    _ = book.apply(all, version: 5)
    precondition(book.sources.count == 1 && book.sources[source]?.count == 20)
    let retired = book.active[ids[1]]
    _ = book.apply([ids[0]: watch], version: 6)
    precondition(book.sources.count == 1 && book.active[ids[1]] == nil)
    _ = book.apply([ids[1]: watch], version: 7)
    precondition(book.sources.count == 1 && book.active[ids[1]] != retired)
    var clock = FrameClock()
    let accepted = (0..<12).filter { clock.accept(Double($0)/12, fps: 4) }
    precondition(accepted == [0,3,6,9])
    print("PASS 5 one source, independent consumers, stale subscription, pacing")
    print("PASS 1 layout, revision, page delta, hidden watch")
  }
}
