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
    print("PASS 1 layout, revision, page delta, hidden watch")
  }
}
