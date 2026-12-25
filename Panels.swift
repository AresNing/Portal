import AppKit
import SwiftUI

final class FloatingPanel: NSPanel {
  var capsuleDrag = false
  weak var attachedPreview: FloatingPanel?
  func positionPreview() {
    guard let preview = attachedPreview else { return }
    let area = screenAtPointer(CGPoint(x: frame.midX, y: frame.midY))?.visibleFrame ?? visibleArea()
    let size = preview.frame.size
    let left = frame.minX - size.width - 10
    let x = left >= area.minX ? left : frame.maxX + 10
    let rect = CGRect(x: x, y: frame.midY - size.height / 2, width: size.width, height: size.height)
    preview.setFrameOrigin(fitted(rect, in: area).origin)
  }
  var onCapsuleMove: ((CGRect) -> Void)?
  private(set) var trackingCapsule = false
  private let clip = NSView()
  func setCapsule(_ enabled: Bool, radius: CGFloat = 19) {
    capsuleDrag = enabled
    let r = enabled ? frame.height / 2 : radius
    clip.layer?.cornerRadius = r
    if #available(macOS 26.0, *) {
      (clip.subviews.first as? NSGlassEffectView)?.cornerRadius = r
    } else {
      (clip.subviews.first as? NSVisualEffectView)?.material = enabled ? .underWindowBackground : .popover
    }
  }

  // Decide before a button starts its own tracking loop. Leave a click's mouse-up
  // queued for AppKit/SwiftUI and consume the entire gesture only on a drag.
  func trackCapsule(pointer: () -> CGPoint = { NSEvent.mouseLocation }) -> Bool {
    let start = pointer()
    let initial = frame
    var dragged = false
    trackingCapsule = true
    defer { trackingCapsule = false }
    let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp]
    while let pending = nextEvent(matching: mask, until: .distantFuture,
      inMode: .eventTracking, dequeue: false) {
      if pending.type == .leftMouseUp && !dragged { return false }
      guard let event = nextEvent(matching: mask, until: .distantPast, inMode: .eventTracking, dequeue: true) else { continue }
      if event.type == .leftMouseUp { break }
      let point = pointer()
      let dx = point.x - start.x, dy = point.y - start.y
      guard dragged || hypot(dx, dy) >= 4 else { continue }
      dragged = true
      let area = screenAtPointer(point)?.visibleFrame ?? visibleArea()
      setFrameOrigin(fitted(initial.offsetBy(dx: dx, dy: dy), in: area).origin)
      onCapsuleMove?(frame)
      positionPreview()
    }
    return dragged
  }
  var editable = false
  var scrollPage: ((Int) -> Void)?
  private var lastScroll: TimeInterval = 0
  override func sendEvent(_ event: NSEvent) {
    if capsuleDrag, event.type == .leftMouseDown, trackCapsule() { return }
    if event.type == .scrollWheel, let scrollPage, abs(event.scrollingDeltaY) > 0.1 {
      if event.timestamp - lastScroll > 0.22 {
        lastScroll = event.timestamp
        scrollPage(event.scrollingDeltaY < 0 ? 1 : -1)
      }
      return
    }
    super.sendEvent(event)
  }
  override var canBecomeKey: Bool { editable }
  let surface = NSView()
  init(_ frame: CGRect, radius: CGFloat = 19, editable: Bool = false) {
    self.editable = editable
    super.init(
      contentRect: frame, styleMask: editable ? [.borderless] : [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    isFloatingPanel = true
    hidesOnDeactivate = false
    level = Library.windowLevel
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    backgroundColor = .clear
    isOpaque = false
    // Avoid a second rectangular window outline around the glass material.
    hasShadow = false
    surface.frame = CGRect(origin: .zero, size: frame.size)
    surface.autoresizingMask = [.width, .height]
    clip.frame = surface.frame
    clip.wantsLayer = true
    clip.layer?.cornerRadius = radius
    clip.layer?.cornerCurve = .continuous
    clip.layer?.masksToBounds = true
    contentView = clip
    if #available(macOS 26.0, *) {
      let glass = NSGlassEffectView(frame: surface.frame)
      glass.autoresizingMask = [.width, .height]
      glass.cornerRadius = radius
      glass.contentView = surface
      clip.addSubview(glass)
    } else {
      let blur = NSVisualEffectView(frame: surface.frame)
      blur.material = .popover
      blur.state = .active
      blur.autoresizingMask = [.width, .height]
      blur.addSubview(surface)
      clip.addSubview(blur)
    }
  }
}

func screenAtPointer(_ point: CGPoint = NSEvent.mouseLocation) -> NSScreen? {
  NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
}
func visibleArea() -> CGRect {
  screenAtPointer()!.visibleFrame
}
func fitted(_ frame: CGRect, in area: CGRect) -> CGRect {
  let w = min(frame.width, area.width)
  let h = min(frame.height, area.height)
  return CGRect(
    x: min(area.maxX - w, max(area.minX, frame.minX)),
    y: min(area.maxY - h, max(area.minY, frame.minY)), width: w, height: h)
}

final class ActionButton: NSButton {
  var performAction: (() -> Void)?
  init(_ title: String, action: @escaping () -> Void) {
    super.init(frame: .zero)
    self.title = title
    bezelStyle = .rounded
    performAction = action
    target = self
    self.action = #selector(runAction)
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc private func runAction() { performAction?() }
}

func symbol(_ b: NSButton, _ icon: String, _ name: String, help: Bool = false) {
  b.isBordered = false
  b.imagePosition = .imageOnly
  b.image = NSImage(systemSymbolName: icon, accessibilityDescription: name)
  b.setAccessibilityLabel(name)
  b.toolTip = help ? name : nil
}

final class Region: NSView {
  var finish: ((CGRect?) -> Void)?
  var box = CGRect.zero {
    didSet {
      needsDisplay = true
      updateBar()
    }
  }
  private var start = CGPoint.zero, original = CGRect.zero
  private var mode = ""
  private let bar = NSVisualEffectView()
  private let dimensions = label("", 13, .labelColor)
  override init(frame: NSRect) {
    super.init(frame: frame)
    bar.material = .popover
    bar.state = .active
    bar.wantsLayer = true
    bar.layer?.cornerRadius = 14
    bar.layer?.masksToBounds = true
    addSubview(bar)
    bar.isHidden = true
    let cancel = ActionButton(tr("取消")) { [weak self] in self?.finish?(nil) }
    let create = ActionButton(tr("创建镜像 ↵")) { [weak self] in self?.confirm() }
    create.bezelColor = .controlAccentColor
    dimensions.frame = CGRect(x: 12, y: 10, width: 102, height: 20)
    cancel.frame = CGRect(x: 112, y: 4, width: 110, height: 32)
    create.frame = CGRect(x: 224, y: 4, width: 150, height: 32)
    [dimensions, cancel, create].forEach { bar.addSubview($0) }
  }
  required init?(coder: NSCoder) { fatalError() }
  func updateBar() {
    bar.isHidden = box.width < 48 || box.height < 32
    dimensions.stringValue = "\(Int(box.width)) × \(Int(box.height))"
    let y = box.minY >= 52 ? box.minY - 51 : box.maxY + 11
    bar.frame = fitted(
      CGRect(x: box.minX, y: y, width: 380, height: 40), in: bounds.insetBy(dx: 5, dy: 5))
  }
  func confirm() {
    guard box.width >= 48, box.height >= 32 else { return }
    finish?(window?.convertToScreen(box))
  }
  func edge(_ p: CGPoint) -> String {
    guard !box.isEmpty, box.insetBy(dx: -7, dy: -7).contains(p) else { return "" }
    let x = abs(p.x - box.minX) <= 7 ? "l" : abs(p.x - box.maxX) <= 7 ? "r" : ""
    let y = abs(p.y - box.minY) <= 7 ? "b" : abs(p.y - box.maxY) <= 7 ? "t" : ""
    return x + y == "" ? "move" : x + y
  }
  func begin(_ p: CGPoint) {
    start = p
    original = box
    mode = edge(p)
    if mode.isEmpty { box = .zero }
  }
  func drag(_ q: CGPoint) {
    let p = CGPoint(x: min(bounds.maxX, max(0, q.x)), y: min(bounds.maxY, max(0, q.y)))
    let dx = p.x - start.x
    let dy = p.y - start.y
    if mode.isEmpty {
      box =
        CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(dx), height: abs(dy)).integral
    } else if mode == "move" {
      box = fitted(original.offsetBy(dx: dx.rounded(), dy: dy.rounded()), in: bounds)
    } else {
      var l = original.minX
      var r = original.maxX
      var b = original.minY
      var t = original.maxY
      if mode.contains("l") { l = min(r - 48, p.x) }
      if mode.contains("r") { r = max(l + 48, p.x) }
      if mode.contains("b") { b = min(t - 32, p.y) }
      if mode.contains("t") { t = max(b + 32, p.y) }
      box = CGRect(x: l, y: b, width: r - l, height: t - b).integral
    }
  }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
  override func mouseDown(with e: NSEvent) {
    window?.makeKey()
    begin(e.locationInWindow)
  }
  override func mouseDragged(with e: NSEvent) {
    drag(e.locationInWindow)
    bar.isHidden = true
  }
  override func mouseUp(with e: NSEvent) {
    drag(e.locationInWindow)
    if box.width < 48 || box.height < 32 { box = .zero }
    updateBar()
  }
  override func rightMouseDown(with e: NSEvent) { finish?(nil) }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.black.withAlphaComponent(0.4).setFill()
    bounds.fill()
    if box.isEmpty {
      let text = tr("拖选窗口区域，拖动边角调整大小   ·   回车创建   ·   Esc 取消") as NSString
      let attrs: [NSAttributedString.Key: Any] = [
        .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 15, weight: .medium),
      ]
      text.draw(
        at: CGPoint(x: bounds.midX - text.size(withAttributes: attrs).width / 2, y: bounds.midY),
        withAttributes: attrs)
      return
    }
    NSColor.clear.setFill()
    box.fill(using: .copy)
    NSColor.white.set()
    NSBezierPath(rect: box).stroke()
    for x in [box.minX, box.midX, box.maxX] {
      for y in [box.minY, box.midY, box.maxY] where x != box.midX || y != box.midY {
        NSBezierPath(ovalIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)).fill()
      }
    }
  }
}

final class Canvas: NSView {
  weak var card: Card?
  private var initial = CGRect.zero
  private var start = CGPoint.zero
  private var resizing = false
  var gripVisible = false {
    didSet { if oldValue != gripVisible { needsDisplay = true } }
  }
  // Keep the grip attached to the picture, independent of the toolbar below it.
  var grip: CGRect {
    CGRect(x: bounds.maxX - 26, y: card?.expanded == true ? 44 : 0, width: 26, height: 26)
  }
  override func resetCursorRects() {
    super.resetCursorRects()
    if #available(macOS 15, *) {
      addCursorRect(grip, cursor: .frameResize(position: .bottomRight, directions: .all))
    }
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with e: NSEvent) {
    guard let card else { return }
    if e.clickCount == 2 {
      card.zoom(1)
      return
    }
    resizing = grip.contains(convert(e.locationInWindow, from: nil))
    card.hoverStart = nil
    if resizing {
      card.setHover(false)
      gripVisible = true
    }
    initial = card.w.frame
    start = NSEvent.mouseLocation
    card.moving = true
  }
  override func mouseDragged(with e: NSEvent) {
    guard let card, card.moving else { return }
    let dx = NSEvent.mouseLocation.x - start.x
    let dy = NSEvent.mouseLocation.y - start.y
    if resizing {
      // Project pointer movement onto the aspect-ratio diagonal.
      let ratio = card.baseSize.height / card.baseSize.width
      card.zoom((initial.width + (dx - dy * ratio) / (1 + ratio * ratio)) / card.baseSize.width)
    } else {
      card.w.setFrameOrigin(CGPoint(x: initial.minX + dx, y: initial.minY + dy))
    }
  }
  override func mouseUp(with e: NSEvent) {
    guard let card, card.moving else { return }
    card.moving = false
    if resizing { card.resizeRelease = NSEvent.mouseLocation }
    resizing = false
    let area = (card.w.screen?.visibleFrame ?? visibleArea())
    card.w.setFrame(fitted(snapped(card.w.frame, in: area), in: area), display: true)
  }
  override func scrollWheel(with e: NSEvent) {
    if let c = card {
      c.zoom(
        c.w.frame.width / c.baseSize.width
          * exp(-e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.003 : 0.05)))
    }
  }
  override func magnify(with e: NSEvent) {
    if let c = card { c.zoom(c.w.frame.width / c.baseSize.width * (1 + e.magnification)) }
  }
  override func draw(_ dirtyRect: NSRect) {
    if gripVisible {
      NSColor.secondaryLabelColor.setStroke()
      let path = NSBezierPath()
      path.lineWidth = 2
      path.lineCapStyle = .round
      path.appendArc(withCenter: CGPoint(x: grip.maxX - 19, y: grip.minY + 19),
        radius: 12, startAngle: -83, endAngle: -7)
      path.stroke()
    }
  }
}

extension Card {
  var compactFrame: CGRect {
    var f = w.frame
    if expanded {
      f.origin.y += 44
      f.size.height -= 44
      f.origin.x += f.width - pictureWidth
      f.size.width = pictureWidth
    }
    return docked ? previous : f
  }
  var title: String { customTitle.isEmpty ? source.localizedName ?? tr("镜像") : customTitle }
  var stateText: String {
    if stopped { return tr("来源已断开") }
    if masked || paused || (recovering && waitStage == 2) { return tr("来源暂停") }
    if recovering {
      if waitStage == 1 { return tr("正在连接") }
      let age = Int(max(0, ProcessInfo.processInfo.systemUptime - frameTime))
      return last == nil ? tr("正在连接") : "◷ " + (age < 1 ? "" : "\(age)s")
    }
    if frozen { return tr("已冻结") }
    if watcher != nil { return tr("监控中") }
    if notification { return tr("画面已变化") }
    if last == nil { return tr("正在连接") }
    return title
  }
  func updateHover(at point: CGPoint, now: TimeInterval) {
    guard !moving, !docked, !closed else { return }
    let inside = w.frame.contains(point)
    let local = canvas.convert(w.convertPoint(fromScreen: point), from: nil)
    let corner = inside && canvas.grip.contains(local)
    canvas.gripVisible = corner
    if corner {
      hoverStart = nil
      resizeRelease = nil
      setHover(false)
      return
    }
    // The pointer can end up inside the picture after snapping or clamping.
    if let release = resizeRelease, inside, hypot(point.x - release.x, point.y - release.y) < 6 {
      return
    }
    resizeRelease = nil
    guard inside != expanded else {
      hoverStart = nil
      return
    }
    if hoverStart == nil { hoverStart = now }
    if now - (hoverStart ?? now) >= (inside ? 0.16 : 0.14) {
      setHover(inside)
      hoverStart = nil
    }
  }
  func setHover(_ on: Bool) {
    guard !closed, !docked, !moving, expanded != on else { return }
    var f = compactFrame
    expanded = on
    if on {
      pictureWidth = f.width
      f.origin.x -= max(0, 200 - f.width)
      f.size.width = max(f.width, 200)
      f.origin.y -= 44
      f.size.height += 44
    }
    w.setFrame(fitted(f, in: w.screen?.visibleFrame ?? visibleArea()), display: true)
    layoutMirror()
    if on && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      for view in buttons {
        view.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
          context.duration = 0.16
          view.animator().alphaValue = 1
        }
      }
    }
  }
  func zoom(_ scale: CGFloat) {
    guard !docked else { return }
    let area = w.screen?.visibleFrame ?? visibleArea()
    let factor = min(
      area.width / baseSize.width, (area.height - 44) / baseSize.height,
      max(210 / baseSize.width, min(scale, 4)))
    pictureWidth = round(baseSize.width * factor)
    let size = CGSize(
      width: expanded ? max(200, pictureWidth) : pictureWidth,
      height: round(baseSize.height * factor) + (expanded ? 44 : 0))
    w.setFrame(
      fitted(
        CGRect(
          x: w.frame.minX, y: w.frame.maxY - size.height, width: size.width, height: size.height),
        in: area), display: true)
    layoutMirror()
  }
  func layoutMirror() {
    guard !closed else { return }
    let size = w.frame.size
    let pad: CGFloat = expanded ? 44 : 0
    let width = expanded ? pictureWidth : size.width
    image.frame = CGRect(x: size.width - width, y: pad, width: width, height: max(1, size.height - pad))
    image.isHidden = docked
    canvas.frame = w.surface.bounds
    w.invalidateCursorRects(for: canvas)
    canvas.isHidden = docked
    canvas.needsDisplay = true
    status.textColor = .labelColor
    status.stringValue = stateText
    status.frame = CGRect(x: 14, y: 12, width: max(1, size.width - 204), height: 20)
    status.isHidden = docked || !expanded || size.width < 260
    let icons = [
      frozen ? "play.fill" : "pause.fill", watcher == nil ? "eye" : "eye.fill",
      "arrow.up.forward.square", "chevron.right", "xmark",
    ]
    let names = [
      frozen ? tr("恢复") : tr("冻结"), watcher == nil ? tr("监控变化") : tr("停止监控"), tr("返回来源"), docked ? tr("展开") : tr("收纳"), tr("关闭"),
    ]
    for (i, b) in buttons.enumerated() {
      b.isHidden = docked ? i != 3 : !expanded
      b.frame = CGRect(
        x: docked ? 0 : size.width - 190 + CGFloat(i) * 35, y: docked ? 0 : 8,
        width: docked ? size.width : 28, height: docked ? size.height : 28
      )
      symbol(b, icons[i], names[i], help: [1, 2, 3].contains(i))
      if i == 3 && docked {
        let count = group == nil ? owner?.library.dockStack.count ?? 1 : 1
        b.image = Portal.orbitIcon
        b.title = count > 1 ? " \(count)" : ""
        b.imageHugsTitle = true
        b.alignment = .center
        b.imagePosition = count > 1 ? .imageLeading : .imageOnly
        b.setAccessibilityLabel(count > 1 ? tr("查看收纳的 %@ 个镜像", count) : tr("展开镜像"))
        b.toolTip = count > 1 ? tr("选择镜像或全部展开") : tr("展开镜像")
      }
      b.contentTintColor = i == 1 && watcher != nil ? .controlAccentColor : .labelColor
    }
    let name =
      masked || paused || (recovering && waitStage == 2)
      ? "exclamationmark.triangle.fill"
      : recovering ? (waitStage == 0 ? "clock" : "arrow.clockwise") : frozen ? "pause.fill" : watcher != nil ? "eye.fill" : notification ? "bell.fill" : ""
    badge.isHidden = docked || name.isEmpty
    badge.frame = CGRect(x: size.width - 43, y: size.height - 39, width: 28, height: 24)
    badge.image = NSImage(systemSymbolName: name, accessibilityDescription: stateText)
  }
  func reveal(direct: Bool = true) {
    if direct { owner?.hub.promote(self) }
    wantsDisplay = true
    owner?.layoutChanged()
    guard !closed else { return }
    if docked { dock() }
    if !frozen, let last { show(last) }
    w.orderFrontRegardless()
  }
}

struct PreviewContent {
  let title: String
  let cards: [Card]
  var group: UUID?
  var isGroup = false

  static func recent(_ model: Library) -> Self {
    let last = model.cards.last
    if let group = model.groups.last, group.created > (last?.created ?? -1) {
      return Self(title: group.name, cards: model.cards.filter { $0.group == group.id },
        group: group.id, isGroup: true)
    }
    return Self(title: last?.title ?? "Portal", cards: last.map { [$0] } ?? [])
  }
}

struct GlassPreview: View {
  let content: PreviewContent
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Image(nsImage: Portal.orbitIcon).renderingMode(.template)
          .foregroundStyle(.primary).accessibilityHidden(true)
        Text(content.title).font(.headline).lineLimit(1)
        Spacer()
        if content.isGroup { Text(tr("%@ 项", content.cards.count)).foregroundStyle(.secondary) }
      }
      if content.cards.isEmpty {
        Label(content.isGroup ? tr("组内暂无镜像") : tr("框选窗口，创建第一个镜像"), systemImage: "viewfinder")
          .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
          HStack(spacing: 5) {
            ForEach(Array(content.cards.prefix(3)), id: \.self) { card in
              ZStack {
                Color.primary.opacity(0.08)
                if card.stopped || card.paused {
                  Text(card.stateText).font(.caption)
                } else if card.frozen, let held = card.image.image {
                  Image(nsImage: held).resizable().scaledToFit()
                } else if !card.masked, let frame = card.last {
                  Image(decorative: frame, scale: 1).resizable().scaledToFit()
                } else { ProgressView().controlSize(.small) }
              }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
          }
        }
      }
    }.padding(12)
  }
}

struct CapsuleFace: View {
  @ObservedObject var model: Library
  let open: Bool
  let dismiss: () -> Void
  var body: some View {
    if open {
      let preview = PreviewContent.recent(model)
      VStack(spacing: 0) {
        HStack(spacing: 12) {
          Button { dismiss(); model.manage() } label: {
            Label(tr("全部镜像"), systemImage: "square.grid.2x2").fontWeight(.semibold)
          }
          Spacer()
          Button { dismiss(); model.owner.selectRegion() } label: {
            Label(tr("新建"), systemImage: "plus")
          }
          Button { dismiss() } label: { Image(systemName: "chevron.up") }
            .accessibilityLabel(tr("收起"))
        }.padding(.horizontal, 14).frame(height: 38)
        Divider()
        Button {
          dismiss()
          if let id = preview.group {
            model.select(id)
            if preview.cards.isEmpty { model.manage() } else { model.switchTo(id) }
          } else if let card = preview.cards.first { card.reveal() }
          else { model.owner.selectRegion() }
        } label: { GlassPreview(content: preview).contentShape(Rectangle()) }
      }.buttonStyle(.plain)
    } else {
      Button { model.manage() } label: {
        HStack(spacing: 7) {
          Image(nsImage: Portal.orbitIcon).renderingMode(.template).accessibilityHidden(true)
          Text("\(model.cards.count)").font(.caption.bold()).monospacedDigit()
        }.foregroundStyle(.primary).frame(maxWidth: .infinity, maxHeight: .infinity)
          .contentShape(Rectangle())
      }.buttonStyle(.plain).accessibilityLabel(tr("Portal，全部镜像，%@ 项", model.cards.count))
    }
  }
}

final class Capsule {
  weak var owner: Portal?
  let panel = FloatingPanel(CGRect(x: 0, y: 0, width: 64, height: 30), radius: 15)
  private var moved = false
  var open = false
  var anchor = CGPoint.zero
  var changedAt: TimeInterval?
  var dismissed = false
  var preview: FloatingPanel?
  weak var previewSource: FloatingPanel?
  var previewCards = [Card]()
  init(_ owner: Portal) {
    self.owner = owner
    panel.onCapsuleMove = { [weak self] frame in
      self?.anchor = CGPoint(x: frame.midX, y: frame.maxY)
      self?.moved = true
      self?.dismissed = true
      self?.changedAt = nil
    }
    position()
    setTopVisible(owner.library.showTopCapsule)
  }
  func setTopVisible(_ visible: Bool) {
    if open { display(false) }
    changedAt = nil
    dismissed = false
    if visible { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
  }
  func position() {
    let s = NSScreen.main ?? NSScreen.screens[0]
    if !moved || !NSScreen.screens.contains(where: { $0.frame.contains(anchor) }) {
      anchor = CGPoint(x: s.frame.midX, y: s.visibleFrame.maxY - 8)
    }
    display(false)
  }
  func display(_ on: Bool) {
    guard let owner else { return }
    open = on
    changedAt = nil
    let width: CGFloat = on ? 312 : 64
    let height: CGFloat = on ? 202 : 30
    panel.surface.subviews.forEach { $0.removeFromSuperview() }
    let area = screenAtPointer(anchor)?.visibleFrame ?? visibleArea()
    let rect = CGRect(x: anchor.x - width / 2, y: anchor.y - height, width: width, height: height)
    panel.setFrame(fitted(rect, in: area), display: true)
    panel.setCapsule(!on)
    panel.capsuleDrag = true
    let view = NSHostingView(rootView: CapsuleFace(model: owner.library, open: on) { [weak self] in
      self?.dismissed = true
      self?.display(false)
    })
    view.sizingOptions = []
    view.frame = panel.surface.bounds
    panel.surface.addSubview(view)
    if on { panel.orderFrontRegardless() }
  }
  func hidePreview() {
    previewSource?.attachedPreview = nil
    preview?.close()
    preview = nil
    previewSource = nil
    previewCards = []
  }
  func tick(_ point: CGPoint, _ now: TimeInterval) {
    guard let owner else { return }
    defer {
      let cards = open ? PreviewContent.recent(owner.library).cards : previewCards
      owner.hub.preview(cards, at: now, dragging: panel.trackingCapsule || previewSource?.trackingCapsule == true)
    }
    guard !panel.trackingCapsule else { return }
    if let preview, preview.frame.contains(point) { return }
    let inside = panel.isVisible && panel.frame.contains(point)
    if !inside { dismissed = false }
    if inside == open || dismissed {
      changedAt = nil
    } else {
      if changedAt == nil { changedAt = now }
      if now - (changedAt ?? now) >= (inside ? 0.035 : 0.14) { display(inside) }
    }
    let model = owner.library
    if inside || open { hidePreview(); return }
    if let card = owner.cards.first(where: {
      $0.docked && $0.w.isVisible && $0.w.frame.contains(point)
    }) {
      let stack = card.group == nil ? model.dockStack : [card]
      showPreview(card.w, PreviewContent(title: stack.count > 1 ? tr("未分组镜像") : card.title,
        cards: stack, isGroup: stack.count > 1), model)
    } else if model.folded, let rail = model.rail, rail.isVisible, rail.frame.contains(point) {
      let name = model.groups.first { $0.id == model.scope }?.name ?? tr("同屏镜像")
      showPreview(rail, PreviewContent(title: name, cards: model.showing, isGroup: true), model)
    } else { hidePreview() }
  }
  func showPreview(_ source: FloatingPanel, _ content: PreviewContent, _ model: Library) {
    guard previewSource !== source else { return }
    hidePreview()
    let p = model.host(GlassPreview(content: content), frame: CGRect(x: 0, y: 0, width: 290, height: 160))
    p.ignoresMouseEvents = true
    source.attachedPreview = p
    source.positionPreview()
    previewCards = Array(content.cards.prefix(3))
    previewSource = source
    preview = p
    p.orderFrontRegardless()
  }
}
