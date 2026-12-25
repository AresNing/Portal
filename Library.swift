import AppKit
import SwiftUI

extension Library {
  func examples() {
    let id = UUID()
    var group = MirrorGroup(name: tr("演示镜像"))
    if groups.contains(where: { $0.name == group.name }) {
      group.name += " · " + String(id.uuidString.prefix(4))
    }
    groups.append(group)
    for (i, name) in [tr("视频会议"), tr("浏览器"), tr("软件编译")].enumerated() {
      let area = visibleArea()
      let frame = CGRect(x: area.maxX - 362, y: area.maxY - 210, width: 340, height: 130)
      let c = Card(frame: frame, source: .current)
      c.customTitle = name + tr(" · 演示")
      c.group = group.id
      owner.add(c)
      c.accept(Self.sample(i, false))
      c.sampleTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: true) { [weak c] _ in
        guard let c, !c.closed else { return }
        c.samplePhase.toggle()
        c.accept(Self.sample(i, c.samplePhase))
      }
    }
    select(group.id)
    switchTo(group.id)
  }
  static func sample(_ i: Int, _ changed: Bool) -> CGImage {
    let buffer = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 220, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    buffer.size = CGSize(width: 320, height: 110)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: buffer)
    let foreground: NSColor = i == 1 ? .black : .white
    let backgrounds: [NSColor] = [
      .init(srgbRed: 0.17, green: 0.19, blue: 0.31, alpha: 1), .init(white: 0.95, alpha: 1), ink,
    ]
    let tint = changed ? NSColor.systemGreen : NSColor.systemBlue
    (backgrounds[i].blended(withFraction: changed ? 0.45 : 0, of: tint) ?? ink).setFill()
    CGRect(x: 0, y: 0, width: 320, height: 110).fill()
    let titles = [tr("周会   /   正在共享屏幕"), tr("航班动态   /   MU 5137"), "Portal   ›   Release   ›   arm64"]
    let states =
      changed
      ? [tr("下一步计划"), tr("开始登机   ·   B12"), "Build Succeeded"]
      : [tr("每周活跃用户"), tr("上海虹桥   →   北京首都"), "Compiling  Capture.swift"]
    func line(_ text: String, _ y: CGFloat, _ size: CGFloat) {
      (text as NSString).draw(
        at: CGPoint(x: 16, y: y),
        withAttributes: [
          .font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: foreground,
        ])
    }
    line(titles[i], 79, 12)
    line(states[i], 46, 18)
    if i == 0 {
      for j in 0..<16 {
        NSColor.systemTeal.setFill()
        CGRect(x: 16 + j * 18, y: 10, width: 13, height: 8 + (j * (changed ? 11 : 7)) % 25).fill()
      }
    } else if i == 1 {
      line("14:30   T2                          16:50   T2", 15, 14)
    } else {
      tint.setFill()
      CGRect(x: 16, y: 22, width: changed ? 286 : 207, height: 6).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return buffer.cgImage!
  }
}

struct MirrorGroup: Identifiable {
  let id = UUID()
  let created = ProcessInfo.processInfo.systemUptime
  var name: String
}

final class Library: ObservableObject {
  unowned let owner: Portal
  @Published var groups = [MirrorGroup]()
  @Published var group: UUID?
  @Published var selected = Set<ObjectIdentifier>()
  @Published var query = ""
  @Published var onlySelected = false
  @Published var scope: UUID?
  @Published var folded = false
  @Published var hidden = Set<ObjectIdentifier>()
  static var windowLevel: NSWindow.Level {
    UserDefaults.standard.object(forKey: "pinned") as? Bool == false ? .normal : .floating
  }
  static var mirrorLevel: NSWindow.Level {
    UserDefaults.standard.object(forKey: "mirrorPinned") as? Bool == false ? .normal : .floating
  }
  @Published var mirrorPinned = Library.mirrorLevel == .floating {
    didSet {
      UserDefaults.standard.set(mirrorPinned, forKey: "mirrorPinned")
      applyLevel(Self.windowLevel)
    }
  }
  @Published var language = AppLanguage.selected {
    didSet {
      guard oldValue != language else { return }
      AppLanguage.selected = language
      UserDefaults.standard.set(language.rawValue, forKey: "interfaceLanguage")
      owner.installMainMenu()
      owner.capsule?.hidePreview()
      cards.forEach { $0.layoutMirror() }
      (back?.surface.subviews.first as? ActionButton)?.title = tr("  查看镜像")
    }
  }
  @Published var settings: SettingsPage?
  @Published var showTopCapsule = UserDefaults.standard.object(forKey: "showTopCapsule") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(showTopCapsule, forKey: "showTopCapsule")
      owner.capsule?.setTopVisible(showTopCapsule)
    }
  }
  @Published var pinned = Library.windowLevel == .floating {
    didSet {
      UserDefaults.standard.set(pinned, forKey: "pinned")
      applyLevel(Self.windowLevel)
    }
  }
  var manager: NSWindow?
  func applyLevel(_ level: NSWindow.Level, mirrors: NSWindow.Level = Library.mirrorLevel) {
    for window in NSApp.windows where window is FloatingPanel || window === manager {
      window.level = level
    }
    for card in cards where !card.docked { card.w.level = mirrors }
  }
  var rail: FloatingPanel?
  private var foldedOrigin: CGPoint?
  private var returnOrigin: CGPoint?
  var back: FloatingPanel?
  var layouts = [UUID: [ObjectIdentifier: CGRect]]()
  var offsets = [UUID: Int]()
  private let manual = UUID()
  var layoutID: UUID { scope ?? manual }
  var pagesize: Int {
    max(1, Int(((rail?.screen?.visibleFrame ?? visibleArea()).height - 90) / 188))
  }
  var offset: Int { min(offsets[layoutID] ?? 0, max(0, showing.count - pagesize)) }
  init(_ owner: Portal) { self.owner = owner }
  var cards: [Card] { owner.cards }
  var dockStack: [Card] { cards.filter { $0.onShelf && $0.group == nil && !$0.closed } }
  private var stackOrigin: CGPoint?
  func movedDock(_ card: Card, to origin: CGPoint) {
    if card.group == nil { stackOrigin = origin }
  }
  func refreshDock() {
    owner.capsule?.hidePreview()
    let stack = dockStack
    for card in cards where card.onShelf {
      let shared = card.group == nil
      if shared && card !== stack.first {
        card.w.orderOut(nil)
        continue
      }
      if shared {
        let origin = stackOrigin ?? card.w.frame.origin
        stackOrigin = origin
        let area = screenAtPointer(origin)?.visibleFrame ?? visibleArea()
        card.w.setFrameOrigin(fitted(CGRect(origin: origin, size: card.w.frame.size), in: area).origin)
      }
      card.layoutMirror()
      if !card.w.isVisible && owner.overlay == nil { card.w.orderFrontRegardless() }
    }
  }
  var members: [Card] { cards.filter { group == nil || $0.group == group } }
  var filtered: [Card] {
    members.filter {
      (!onlySelected || selected.contains(ObjectIdentifier($0)))
        && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
          || ($0.source.localizedName?.localizedCaseInsensitiveContains(query) ?? false))
    }
  }
  var showing: [Card] {
    cards.filter { c in
      let id = ObjectIdentifier(c)
      return scope == nil ? selected.contains(id) : c.group == scope && !hidden.contains(id)
    }
  }
  func changed() {
    let ids = Set(cards.map(ObjectIdentifier.init))
    selected.formIntersection(ids)
    hidden.formIntersection(ids)
    for key in Array(layouts.keys) { layouts[key] = layouts[key]?.filter { ids.contains($0.key) } }
    objectWillChange.send()
  }
  func host<V: View>(_ view: V, frame: CGRect, editable: Bool = false) -> FloatingPanel {
    let p = FloatingPanel(frame, editable: editable)
    p.isMovableByWindowBackground = editable
    let h = NSHostingView(rootView: view)
    h.sizingOptions = []
    h.frame = p.surface.bounds
    h.autoresizingMask = [.width, .height]
    p.surface.addSubview(h)
    return p
  }
  func manage() {
    back?.orderOut(nil)
    let area = visibleArea()
    let f = fitted(
      CGRect(x: area.midX - 365, y: area.maxY - 640, width: 730, height: 580), in: area)
    settings = nil
    if manager == nil {
      let window = NSWindow(contentRect: f,
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered, defer: false)
      window.title = "Portal"
      window.titleVisibility = .hidden
      window.titlebarAppearsTransparent = true
      window.isReleasedWhenClosed = false
      window.isMovableByWindowBackground = true
      window.collectionBehavior = [.canJoinAllSpaces, .fullScreenNone]
      window.level = Self.windowLevel
      window.minSize = CGSize(width: 710, height: 530)
      let content = NSHostingView(rootView: Manager(model: self).padding(.top, 24).ignoresSafeArea())
      content.sizingOptions = []
      content.autoresizingMask = [.width, .height]
      content.frame = CGRect(origin: .zero, size: f.size)
      window.backgroundColor = .clear
      window.isOpaque = false
      if #available(macOS 26.0, *) {
        let glass = NSGlassEffectView(frame: content.frame)
        glass.cornerRadius = 19
        glass.contentView = content
        window.contentView = glass
      } else {
        let blur = NSVisualEffectView(frame: content.frame)
        blur.material = .popover
        blur.state = .active
        blur.addSubview(content)
        window.contentView = blur
      }
      manager = window
    }
    if manager?.isMiniaturized == true { manager?.deminiaturize(nil) }
    if manager?.isVisible != true, let window = manager {
      window.setFrame(fitted(CGRect(origin: f.origin, size: window.frame.size), in: area), display: true)
    }
    NSApp.activate()
    manager?.makeKeyAndOrderFront(nil)
  }
  func hide(_ c: Card) {
    save()
    c.setHover(false)
    c.wantsDisplay = false
    owner.layoutChanged()
    c.w.orderOut(nil)
    if rail?.isVisible == true {
      if scope == nil {
        selected.remove(ObjectIdentifier(c))
      } else {
        hidden.insert(ObjectIdentifier(c))
      }
      present()
    }
  }
  func returnToSource(_ c: Card) {
    let app = c.source
    guard !app.isTerminated else { return }
    if app.processIdentifier == getpid() {
      manage()
      return
    }
    let area = c.w.screen?.visibleFrame ?? visibleArea()
    c.setHover(false)
    c.wantsDisplay = false
    owner.layoutChanged()
    c.w.orderOut(nil)
    app.activate(options: [])
    let origin = returnOrigin ?? CGPoint(x: area.maxX - 148, y: area.minY + 32)
    let panel = FloatingPanel(fitted(CGRect(origin: origin, size: CGSize(width: 124, height: 34)),
      in: screenAtPointer(origin)?.visibleFrame ?? area), radius: 17)
    panel.setCapsule(true)
    panel.onCapsuleMove = { [weak self] in self?.returnOrigin = $0.origin }
    let b = ActionButton(tr("  查看镜像")) { [weak self, weak c] in
      self?.back?.orderOut(nil)
      c?.reveal()
    }
    b.image = Portal.orbitIcon
    b.imagePosition = .imageLeading
    b.isBordered = false
    b.frame = panel.surface.bounds
    panel.surface.addSubview(b)
    back?.close()
    back = panel
    panel.orderFrontRegardless()
  }
  func save() {
    guard rail?.isVisible == true, !folded else { return }
    for c in showing where c.w.isVisible {
      layouts[layoutID, default: [:]][ObjectIdentifier(c)] = c.compactFrame
    }
  }
  func switchTo(_ id: UUID?) {
    save()
    scope = id
    hidden = []
    folded = false
    present()
  }
  func page(_ delta: Int) {
    owner.hub.pageChanged()
    save()
    offsets[layoutID] = min(max(0, offset + delta), max(0, showing.count - pagesize))
    present()
  }
  func toggle() {
    save()
    folded.toggle()
    present()
  }
  func present() {
    manager?.orderOut(nil)
    back?.orderOut(nil)
    let area = rail?.screen?.visibleFrame ?? visibleArea()
    let width: CGFloat = 204 + (showing.count > pagesize ? 52 : 0) + (hidden.isEmpty ? 0 : 84)
    var f = CGRect(x: area.maxX - width - 18, y: area.maxY - 51, width: width, height: 36)
    if folded {
      let origin = foldedOrigin ?? CGPoint(x: area.maxX - 174, y: area.maxY - 49)
      f = fitted(CGRect(origin: origin, size: CGSize(width: 204, height: 34)),
        in: screenAtPointer(origin)?.visibleFrame ?? area)
    }
    if rail == nil {
      rail = host(Rail(model: self), frame: f)
      rail?.onCapsuleMove = { [weak self] in self?.foldedOrigin = $0.origin }
      rail?.scrollPage = { [weak self] delta in
        guard let self, !self.folded, self.showing.count > self.pagesize else { return }
        self.page(delta)
      }
    }
    rail?.setFrame(f, display: true)
    rail?.setCapsule(folded)
    owner.capsule?.hidePreview()
    for c in cards {
      c.onShelf = false
      c.setHover(false)
      c.wantsDisplay = false
      owner.layoutChanged()
      c.w.orderOut(nil)
    }
    if !folded {
      for (i, c) in showing.dropFirst(offset).prefix(pagesize).enumerated() {
        if c.docked { c.dock() }
        let scale = min(340 / c.baseSize.width, 128 / c.baseSize.height)
        let w = c.baseSize.width * scale
        let h = c.baseSize.height * scale
        let base = CGRect(
          x: area.maxX - w - 18, y: f.minY - 14 - h - CGFloat(i) * 188, width: w, height: h)
        let pos = layouts[layoutID]?[ObjectIdentifier(c)] ?? base
        let screen = NSScreen.screens.first {
          $0.visibleFrame.contains(CGPoint(x: pos.midX, y: pos.midY))
        }
        c.w.setFrame(fitted(pos, in: screen?.visibleFrame ?? area), display: true)
        c.layoutMirror()
        c.reveal(direct: false)
      }
    }
    rail?.orderFrontRegardless()
    objectWillChange.send()
  }
  func prompt(_ title: String, _ value: String = "") -> String? {
    let a = NSAlert()
    a.messageText = title
    let input = NSTextField(frame: CGRect(x: 0, y: 0, width: 260, height: 26))
    input.stringValue = value
    a.accessoryView = input
    a.window.initialFirstResponder = input
    a.addButton(withTitle: tr("保存"))
    a.addButton(withTitle: tr("取消"))
    guard a.runModal() == .alertFirstButtonReturn else { return nil }
    let s = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    return s.isEmpty ? nil : s
  }
  func edit(_ id: UUID?) {
    let index = groups.firstIndex { $0.id == id }
    guard let name = prompt(index == nil ? tr("新建标签组") : tr("重命名标签组"), index.map { groups[$0].name } ?? "")
    else { return }
    guard !groups.contains(where: { $0.name == name && $0.id != id }) else {
      owner.notice(tr("已有同名标签组"))
      return
    }
    if let index {
      groups[index].name = name
    } else {
      let g = MirrorGroup(name: name)
      groups.append(g)
      select(g.id)
    }
  }
  func select(_ id: UUID?) {
    settings = nil
    group = id
    query = ""
    onlySelected = false
  }
  func move(_ id: UUID?) {
    for c in cards where selected.contains(ObjectIdentifier(c)) { c.group = id }
    refreshDock()
    select(id)
    changed()
  }
  func delete(_ card: Card?) {
    guard card != nil || group != nil else { return }
    let targets = card.map { [$0] } ?? members
    confirmDelete(targets, groupID: card == nil ? group : nil,
      title: card.map { tr("删除「%@」？", $0.title) } ?? tr("删除标签组和组内全部 %@ 个镜像？", targets.count))
  }
  var selectedCards: [Card] { cards.filter { selected.contains(ObjectIdentifier($0)) } }
  func deleteSelected() {
    let targets = selectedCards
    guard !targets.isEmpty else { return }
    confirmDelete(targets, groupID: nil, title: tr("删除已选的 %@ 个镜像？", targets.count))
  }
  private func confirmDelete(_ targets: [Card], groupID: UUID?, title: String) {
    let visible = Set(filtered.map(ObjectIdentifier.init))
    let outside = targets.filter { !visible.contains(ObjectIdentifier($0)) }.count
    let a = NSAlert()
    a.messageText = title
    a.informativeText = (outside > 0 ? tr("其中 %@ 个不在当前列表中。", outside) : "") +
      tr("删除后将停止捕获，无法撤销。不会关闭来源窗口。")
    a.addButton(withTitle: tr("取消"))
    a.addButton(withTitle: tr("删除")).hasDestructiveAction = true
    if a.runModal() == .alertSecondButtonReturn {
      erase(targets, groupID: groupID)
    }
  }
  func erase(_ targets: [Card], groupID: UUID?) {
    for c in targets { c.close() }
    if let id = groupID {
      groups.removeAll { $0.id == id }
      layouts[id] = nil
      offsets[id] = nil
      if scope == id {
        scope = nil
        rail?.orderOut(nil)
      }
      select(nil)
    }
    changed()
    if selected.isEmpty { onlySelected = false }
    if showing.isEmpty { rail?.orderOut(nil) }
  }
}

struct Manager: View {
  @ObservedObject var model: Library
  var body: some View {
    if model.settings != nil {
      PortalSettings(model: model)
    } else {
      libraryView
    }
  }
  var libraryView: some View {
    HStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 10) {
        tab(tr("全部镜像"), nil, model.cards.count)
        if !model.groups.isEmpty { Text(tr("标签组")).font(.caption).foregroundStyle(.secondary) }
        ScrollView {
          VStack(spacing: 5) {
            ForEach(model.groups) { g in
              tab(g.name, g.id, model.cards.filter { $0.group == g.id }.count)
            }
            Button(tr("＋ 新建标签组")) { model.edit(nil) }.frame(maxWidth: .infinity, alignment: .leading)
              .padding(8)
          }
        }
        if model.cards.contains(where: { $0.sourceID != nil }) {
          Text(tr("隐藏后监控仍会继续。冻结可停止此镜像的监控。")).font(.caption).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true
          ).padding(6)
        }
        Button {
          model.settings = .general
        } label: {
          HStack {
            Label(tr("设置"), systemImage: "gearshape")
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
          }.padding(9).background(model.settings != nil ? Color.accentColor.opacity(0.14) : .clear,
            in: RoundedRectangle(cornerRadius: 10))
        }
      }.frame(width: 150)
      Divider()
      mirrors
    }.buttonStyle(.plain).padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
      .onExitCommand { model.manager?.orderOut(nil) }
  }
  var mirrors: some View {
    let empty = model.members.isEmpty
    return VStack(spacing: 12) {
      if let group = model.groups.first(where: { $0.id == model.group }) {
        HStack {
          Text(group.name).font(.title3.bold()).lineLimit(1)
          Menu {
            Button(tr("改名")) { model.edit(group.id) }
            Button(tr("删除组"), role: .destructive) { model.delete(nil) }
          } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(tr("标签组操作"))
          Spacer()
          if !empty {
            Button(tr("整组同屏")) { model.switchTo(group.id) }.buttonStyle(.bordered)
          }
        }
      }
      if empty {
        VStack(spacing: 16) {
          Image(systemName: "viewfinder").font(.system(size: 34)).foregroundStyle(.secondary)
            .accessibilityHidden(true)
          Button { model.owner.selectRegion() } label: {
            HStack(spacing: 10) {
              Text(tr("新建镜像"))
              if model.owner.hotKeys[0] != nil {
                Text(model.owner.shortcuts[0].label).opacity(0.8)
              }
            }.padding(.horizontal, 6).padding(.vertical, 3)
          }.buttonStyle(.borderedProminent)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        mirrorList
      }
      if !model.selected.isEmpty {
        HStack(spacing: 8) {
          Text(tr("已选 %@ 项", model.selected.count)).foregroundStyle(.secondary)
          Button(tr("取消选择")) { model.selected.removeAll(); model.onlySelected = false }
          Button(tr("删除所选"), role: .destructive) { model.deleteSelected() }.foregroundStyle(.red)
          Menu(tr("移至分组")) {
            ForEach(model.groups) { g in Button(g.name) { model.move(g.id) } }
            Button(tr("未分组")) { model.move(nil) }
          }.fixedSize()
          Spacer()
          Button(tr("同屏查看")) { model.switchTo(nil) }.buttonStyle(.bordered)
        }.lineLimit(1).minimumScaleFactor(0.8)
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  var mirrorList: some View {
    let results = model.filtered
    let ids = Set(results.map(ObjectIdentifier.init))
    let all = !ids.isEmpty && ids.isSubset(of: model.selected)
    return VStack(spacing: 12) {
      HStack(spacing: 14) {
        HStack {
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
          TextField(tr("搜索镜像"), text: $model.query).textFieldStyle(.plain)
            .accessibilityLabel(tr("搜索镜像名称或来源"))
          if !model.query.isEmpty {
            Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }
              .accessibilityLabel(tr("清除搜索"))
          }
        }.padding(9).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        Button(tr("＋ 新建")) { model.owner.selectRegion() }
      }
      HStack {
        if !model.selected.isEmpty || model.onlySelected {
          Picker("", selection: $model.onlySelected) {
            Text(tr("全部")).tag(false)
            Text(tr("已选")).tag(true)
          }.labelsHidden().pickerStyle(.segmented).frame(width: 158)
        }
        Spacer()
        if !ids.isEmpty {
          Button(all ? tr("取消全选") : tr("全选")) {
            if all { model.selected.subtract(ids) } else { model.selected.formUnion(ids) }
            if model.selected.isEmpty { model.onlySelected = false }
          }
        }
      }
      ScrollView {
        LazyVStack(spacing: 6) {
          ForEach(results, id: \.self) { card in row(card) }
        }
      }.overlay {
        if results.isEmpty {
          Text(model.query.isEmpty ? tr("暂无已选镜像") : tr("没有匹配的镜像")).foregroundStyle(.secondary)
        }
      }
    }
  }
  func tab(_ title: String, _ id: UUID?, _ count: Int) -> some View {
    Button {
      model.select(id)
    } label: {
      HStack {
        Text(title).lineLimit(1)
        Spacer()
        if count > 0 { Text("\(count)").foregroundStyle(.secondary) }
      }
      .padding(9).background(
        model.settings == nil && model.group == id ? Color.accentColor.opacity(0.14) : .clear,
        in: RoundedRectangle(cornerRadius: 10))
    }
  }
  func row(_ c: Card) -> some View {
    let id = ObjectIdentifier(c)
    let on = model.selected.contains(id)
    return HStack {
      Button {
        model.manager?.orderOut(nil)
        c.reveal()
      } label: {
        HStack {
          TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            HStack {
              Group {
                if let image = c.frozen
                  ? c.image.image : c.last.map({ NSImage(cgImage: $0, size: .zero) })
                {
                  Image(nsImage: image).resizable().scaledToFit()
                } else {
                  ProgressView().controlSize(.small)
                }
              }.frame(width: 100, height: 42).clipShape(RoundedRectangle(cornerRadius: 6))
              VStack(alignment: .leading) {
                Text(c.title).bold().lineLimit(1)
                Text(c.stateText == c.title ? tr("实时") : c.stateText).foregroundStyle(.secondary).font(
                  .caption)
              }
            }
          }
          Spacer()
        }.contentShape(Rectangle())
      }.contextMenu {
        if c.sourceID != nil {
          if !c.stopped && (c.paused || c.waitStage == 2) {
            Button(tr("重试")) { model.owner.hub.retry(c) }
          }
          Button(tr("重新关联")) {
            model.owner.relinking = c
            model.owner.selectRegion()
            if model.owner.overlay == nil { model.owner.relinking = nil }
          }
        }
        Button(tr("重命名")) {
          if let s = model.prompt(tr("镜像名称"), c.title) {
            c.customTitle = s
            c.layoutMirror()
            model.changed()
          }
        }
      }
      Toggle(
        tr("选择"),
        isOn: Binding(
          get: { on },
          set: { checked in
            if checked {
              model.selected.insert(id)
            } else {
              model.selected.remove(id)
              if model.selected.isEmpty { model.onlySelected = false }
            }
          })
      ).labelsHidden().toggleStyle(.checkbox)
      Button(tr("删除镜像"), systemImage: "xmark") { model.delete(c) }.labelStyle(.iconOnly)
    }.padding(10).background(
      on ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.035),
      in: RoundedRectangle(cornerRadius: 11))
  }
}

struct Rail: View {
  @ObservedObject var model: Library
  var body: some View {
    HStack(spacing: 8) {
      if !model.folded {
        Button {
          model.select(model.scope)
          model.manage()
        } label: { Image(systemName: "sidebar.left").frame(width: 24, height: 28) }
          .accessibilityLabel(tr("管理镜像")).help(tr("管理镜像"))
        Menu {
          Button {
            model.switchTo(nil)
          } label: {
            Label(
              tr("手动选择  %@", model.selected.count),
              systemImage: model.scope == nil ? "checkmark" : "rectangle.stack")
          }
          ForEach(model.groups) { g in
            Button {
              model.switchTo(g.id)
            } label: {
              Label(
                "\(g.name)  \(model.cards.filter{$0.group==g.id}.count)",
                systemImage: model.scope == g.id ? "checkmark" : "folder")
            }
          }
        } label: {
          Text(model.groups.first { $0.id == model.scope }?.name ?? tr("手动选择")).lineLimit(1)
        }.menuStyle(.borderlessButton).frame(maxWidth: 104)
        Text("\(model.showing.count)").monospacedDigit().foregroundStyle(.secondary).fixedSize()
        if model.showing.count > model.pagesize {
          Button("↑") { model.page(-1) }.disabled(model.offset == 0)
          Button("↓") { model.page(1) }.disabled(
            model.offset + model.pagesize >= model.showing.count)
        }
        if !model.hidden.isEmpty {
          Button(tr("恢复")) {
            model.hidden = []
            model.present()
          }
        }
      }
      if model.folded {
        Button { model.toggle() } label: {
          HStack {
            Image(nsImage: Portal.orbitIcon).renderingMode(.template).accessibilityHidden(true)
            Text(tr("全部展开 · %@", model.showing.count)).fontWeight(.semibold)
          }.foregroundStyle(.primary).frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
      } else {
        Button { model.toggle() } label: {
          Image(systemName: "rectangle.compress.vertical").frame(width: 24, height: 28)
        }.accessibilityLabel(tr("全部收起")).help(tr("全部收起"))
      }
    }.buttonStyle(.plain).padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
