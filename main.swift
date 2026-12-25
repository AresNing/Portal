import AppKit
import Carbon.HIToolbox
import CoreImage
import ScreenCaptureKit

func normalized(_ selection: CGRect, in window: CGRect) -> CGRect? {
  guard window.width > 0, window.height > 0, window.contains(selection),
    selection.width >= 48, selection.height >= 32
  else { return nil }
  return CGRect(
    x: (selection.minX - window.minX) / window.width,
    y: (selection.minY - window.minY) / window.height,
    width: selection.width / window.width, height: selection.height / window.height)
}
func cropBox(_ rect: CGRect, width: CGFloat, height: CGFloat) -> CGRect {
  CGRect(
    x: rect.minX * width, y: (1 - rect.maxY) * height, width: rect.width * width,
    height: rect.height * height
  ).integral
}
func screenRect(_ r: CGRect, top: CGFloat) -> CGRect {
  CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
}
let mint = NSColor(srgbRed: 0.44, green: 0.97, blue: 0.78, alpha: 1)
let ink = NSColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 1)
func label(_ text: String, _ size: CGFloat, _ color: NSColor = .white) -> NSTextField {
  let v = NSTextField(labelWithString: text)
  v.font = .systemFont(ofSize: size, weight: .medium)
  v.textColor = color
  v.lineBreakMode = .byTruncatingTail
  return v
}
func button(_ title: String, _ target: AnyObject, _ action: Selector) -> NSButton {
  let b = NSButton(title: title, target: target, action: action)
  b.bezelStyle = .rounded
  b.font = .systemFont(ofSize: 13, weight: .medium)
  return b
}
final class Overlay: NSWindow { override var canBecomeKey: Bool { true } }
final class Frames: NSObject, SCStreamOutput, SCStreamDelegate {
  private let lock = NSLock()
  private var running = true
  var enabled: Bool {
    get { lock.withLock { running } }
    set { lock.withLock { running = newValue } }
  }
  let rect: CGRect
  var forward: ((CIImage) -> Void)?
  lazy var renderer = CIContext(options: [.cacheIntermediates: false])
  var receive: ((CGImage) -> Void)?
  var state: ((SCFrameStatus) -> Void)?
  private var paused = false
  init(_ rect: CGRect) { self.rect = rect }
  func stream(_ stream: SCStream, didStopWithError error: Error) {
    DispatchQueue.main.async { self.state?(.stopped) }
  }
  func stream(
    _ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType
  ) {
    guard type == .screen,
      let att = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
        as? [[SCStreamFrameInfo: Any]],
      let value = att.first?[.status] as? Int, let status = SCFrameStatus(rawValue: value)
    else { return }
    if status == .blank || status == .suspended || status == .stopped {
      if !paused || status == .stopped { DispatchQueue.main.async { self.state?(status) } }
      paused = true
      return
    }
    guard status == .complete || status == .started, let pb = buffer.imageBuffer else { return }
    guard enabled else { return }
    if let forward {
      paused = false
      forward(CIImage(cvPixelBuffer: pb))
    } else { render(CIImage(cvPixelBuffer: pb)) }
  }
  func render(_ im: CIImage) {
    guard enabled else { return }
    let crop = cropBox(rect, width: im.extent.width, height: im.extent.height).intersection(
      im.extent)
    if let image = renderer.createCGImage(im, from: crop) {
      paused = false
      DispatchQueue.main.async { self.receive?(image) }
    }
  }
}
func fingerprint(_ image: CGImage) -> [UInt8] {
  var bytes = [UInt8](repeating: 0, count: 32 * 18)
  bytes.withUnsafeMutableBytes { buf in
    let ctx = CGContext(
      data: buf.baseAddress, width: 32, height: 18, bitsPerComponent: 8, bytesPerRow: 32,
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
    ctx?.interpolationQuality = .medium
    ctx?.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 18))
  }
  return bytes
}
func snapped(_ frame: CGRect, in area: CGRect) -> CGRect {
  var result = frame
  if abs(frame.minX - area.minX) <= 16 {
    result.origin.x = area.minX
  } else if abs(frame.maxX - area.maxX) <= 16 {
    result.origin.x = area.maxX - frame.width
  }
  if abs(frame.minY - area.minY) <= 16 {
    result.origin.y = area.minY
  } else if abs(frame.maxY - area.maxY) <= 16 {
    result.origin.y = area.maxY - frame.height
  }
  return result
}
final class Card: NSObject {
  let mirrorID = UUID()
  var sourceID: UUID?
  var bindingRevision = 1
  var region = CGRect.zero
  var windowID: UInt32 = 0
  var aspect: CGFloat = 1
  var candidate = Candidate()
  var masked = false
  var retryRequired = false
  var thawing = false
  var previewing = false
  var wantsDisplay = true
  let w: FloatingPanel
  let canvas = Canvas(), badge = NSImageView()
  var expanded = false { didSet { if sourceID != nil && oldValue != expanded { owner?.layoutChanged() } } }
  var moving = false { didSet { if sourceID != nil && oldValue != moving { owner?.layoutChanged() } } }
  var notification = false
  var samplePhase = false
  var hoverStart: TimeInterval?
  var resizeRelease: CGPoint?
  var baseSize: CGSize
  var pictureWidth: CGFloat = 0
  let created = ProcessInfo.processInfo.systemUptime
  var group: UUID?
  var customTitle = ""
  weak var owner: Portal?
  let status = label("", 12, mint)
  let image = NSImageView()
  var buttons = [NSButton]()
  var pending: Timer?
  var stopped = false
  var paused = false
  var alertCount = 0
  var watcher: Watch? {
    didSet {
      owner?.layoutChanged()
      candidate.cancel()
      pending?.invalidate()
      pending = nil
    }
  }
  var frozen = false, docked = false, closed = false
  var onShelf = false
  private var dockOrigin: CGPoint?
  var previous = CGRect.zero
  var cached = false, recovering = false
  var waitStage = 0, recoveryID = 0
  var frameTime: TimeInterval = 0
  var cacheBytes: Int { last.map { $0.bytesPerRow * $0.height } ?? 0 }
  var last: CGImage?
  #if CAPTURE_E2E
    var countFrame: (() -> Void)?
  #endif
  var output: Frames?
  var sampleTimer: Timer?
  var source: NSRunningApplication
  var remove: (() -> Void)?
  init(frame: CGRect, source: NSRunningApplication) {
    w = FloatingPanel(frame, radius: 10)
    w.level = Library.mirrorLevel
    self.source = source
    baseSize = frame.size
    super.init()
    w.onCapsuleMove = { [weak self] frame in
      guard let self else { return }
      dockOrigin = frame.origin
      owner?.library.movedDock(self, to: frame.origin)
    }
    let v = w.surface
    let size = v.bounds.size
    status.frame = CGRect(x: 15, y: size.height - 30, width: size.width - 25, height: 21)
    v.addSubview(status)
    image.frame = CGRect(x: 0, y: 46, width: size.width, height: max(1, size.height - 84))
    image.imageScaling = .scaleAxesIndependently
    v.addSubview(image)
    image.wantsLayer = true
    v.addSubview(badge)
    badge.wantsLayer = true
    badge.layer?.backgroundColor = ink.cgColor
    badge.layer?.cornerRadius = 10
    badge.contentTintColor = .white
    canvas.card = self
    v.addSubview(canvas)
    let titles = [tr("冻结"), tr("监控"), tr("返回"), tr("收纳"), tr("关闭")]
    for (i, t) in titles.enumerated() {
      let b = button(t, self, #selector(act(_:)))
      b.tag = i
      let unit = (size.width - 20) / CGFloat(titles.count)
      b.frame = CGRect(x: 10 + CGFloat(i) * unit, y: 9, width: unit, height: 29)
      buttons.append(b)
      v.addSubview(b)
    }
    status.stringValue = tr("◉   正在连接…")
    buttons.prefix(2).forEach { $0.isEnabled = false }
    layoutMirror()
    w.orderFrontRegardless()
  }
  @objc func act(_ b: NSButton) {
    guard !closed, b.isEnabled else { return }
    if b === buttons.last {
      if let owner { owner.library.hide(self) } else { close() }
      return
    }
    if b === buttons[buttons.count - 2] {
      if docked, group == nil, let library = owner?.library, library.dockStack.count > 1 {
        owner?.capsule?.hidePreview()
        dockMenu(library.dockStack).popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: b)
        return
      }
      dock()
      return
    }
    notification = false
    defer { layoutMirror() }
    switch b.tag {
    case 0:
      guard last != nil, !masked else { return }
      if sourceID != nil {
        thawing = frozen
        if thawing { buttons[0].isEnabled = false }
      }
      frozen.toggle()
      owner?.layoutChanged()
      b.title = frozen ? tr("恢复") : tr("冻结")
      watcher = nil
      buttons[1].title = tr("监控")
      buttons[1].isEnabled = !frozen && !thawing
      if !frozen, let frame = last { show(frame) }
      if !frozen { owner?.hub.promote(self) }
      status.stringValue = frozen ? tr("Ⅱ   已冻结 · 监控已取消") : tr("◉   实时")
    case 1:
      if watcher != nil {
        watcher = nil
        b.title = tr("监控")
        status.stringValue = tr("◉   实时")
      } else if let frame = last {
        watcher = Watch(base: fingerprint(frame))
        b.title = tr("取消")
        status.stringValue = tr("◉   监控中 · 画面明显变化时提醒")
      }
    default:
      if let owner { owner.library.returnToSource(self) } else { source.activate(options: []) }
    }
  }
  func dockMenu(_ stack: [Card]) -> NSMenu {
    let menu = NSMenu()
    for (index, card) in stack.enumerated() {
      let item = menu.addItem(withTitle: "\(index + 1)   \(card.title)", action: #selector(restoreDockItem), keyEquivalent: "")
      item.target = card
      if let preview = card.frozen ? card.image.image?.copy() as? NSImage :
        card.last.map({ NSImage(cgImage: $0, size: .zero) }) {
        let scale = min(56 / preview.size.width, 32 / preview.size.height)
        preview.size = CGSize(width: preview.size.width * scale, height: preview.size.height * scale)
        item.image = preview
      }
    }
    menu.addItem(.separator())
    menu.addItem(withTitle: tr("全部展开"), action: #selector(restoreDockStack), keyEquivalent: "").target = self
    return menu
  }
  @objc func restoreDockItem() { reveal() }
  @objc func restoreDockStack() {
    for card in owner?.library.dockStack ?? [] { card.reveal(direct: false) }
  }
  func dock() {
    owner?.layoutChanged()
    setHover(false)
    let area = w.screen?.visibleFrame ?? visibleArea()
    if docked {
      docked = false
      if wantsDisplay { owner?.hub.promote(self) }
      let center = CGPoint(x: previous.midX, y: previous.midY)
      w.setFrame(fitted(previous, in: screenAtPointer(center)?.visibleFrame ?? area), display: true)
      if !frozen, let last { show(last) }
    } else {
      previous = w.frame
      docked = true
      var chip = CGRect(x: area.maxX - 72, y: previous.midY, width: 64, height: 36)
      let others = owner?.cards.filter { $0 !== self && $0.docked && $0.w.isVisible } ?? []
      chip = fitted(chip, in: area)
      for _ in others where others.contains(where: { $0.w.frame.intersects(chip) }) {
        chip.origin.y -= 42
        if chip.minY < area.minY {
          chip.origin.y = area.maxY - 38
          chip.origin.x -= 70
        }
      }
      if let dockOrigin { chip.origin = dockOrigin }
      w.setFrame(fitted(chip, in: screenAtPointer(chip.origin)?.visibleFrame ?? area), display: true)
    }
    onShelf = docked
    w.level = docked ? Library.windowLevel : Library.mirrorLevel
    w.setCapsule(docked, radius: 10)
    layoutMirror()
    owner?.library.refreshDock()
  }
  func alert(_ text: String) {
    if let last, !frozen { show(last) }
    alertCount += 1
    wantsDisplay = true
    owner?.hub.promote(self)
    notification = true
    defer { layoutMirror() }
    if docked { dock() }
    status.stringValue = "●   " + text
    w.orderFrontRegardless()
    NSSound.beep()
  }
  func show(_ frame: CGImage) {
    guard !masked else { return }
    image.image = NSImage(cgImage: frame, size: .zero)
  }
  func interrupt(_ state: SCFrameStatus) {
    guard !closed, !stopped else { return }
    defer { layoutMirror() }
    stopped = state == .stopped
    paused = true
    candidate.cancel()
    pending?.invalidate()
    pending = nil
    buttons[0].isEnabled = false
    buttons[1].isEnabled = watcher != nil
    status.stringValue = tr("来源暂停")
    if stopped {
      if thawing { frozen = true; thawing = false }
      watcher = nil
      buttons[1].title = tr("监控")
      buttons[1].isEnabled = false
      status.stringValue = tr("连接已断开 · 请重新框选")
    }
  }
  func accept(_ frame: CGImage, comparison: [UInt8]? = nil) {
    guard !closed, !stopped, !masked, !frozen || sourceID == nil else { return }
    let first = last == nil
    thawing = false
    #if CAPTURE_E2E
    countFrame?()
    #endif
    frameTime = ProcessInfo.processInfo.systemUptime
    cached = false
    if first || paused || recovering {
      recovering = false
      waitStage = 0
      paused = false
      defer { layoutMirror() }
      buttons[0].isEnabled = true
      buttons[1].isEnabled = !frozen
      status.stringValue =
        frozen ? tr("Ⅱ   已冻结 · 监控已取消") : "◉   " + (source.localizedName ?? tr("实时")) + tr("    ·    拖动顶部移动")
    }
    last = frame
    if !frozen && !docked && wantsDisplay && w.isVisible {
      show(frame)
      if first && sourceID == nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        let lift = CABasicAnimation(keyPath: "transform.scale")
        lift.fromValue = 0.96
        lift.toValue = 1
        lift.duration = 0.18
        lift.timingFunction = CAMediaTimingFunction(name: .easeOut)
        image.wantsLayer = true
        image.layer?.add(lift, forKey: "lift")
      }
    }
    guard var watcher else { return }
    if watcher.base == nil {
      watcher.base = comparison ?? fingerprint(frame)
      self.watcher = watcher
      return
    }
    // 静态窗口可能只产生一次新帧，回到基准时立即取消待发提醒。
    guard watcher.changed(comparison ?? fingerprint(frame)) else {
      candidate.cancel()
      pending?.invalidate()
      pending = nil
      return
    }
    if pending == nil {
      let token = candidate.start(ProcessInfo.processInfo.systemUptime)
      pending = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
        guard let self, self.watcher != nil else { return }
        let confirm = { [weak self] in
          guard let self, !self.closed, !self.paused, !self.masked, !self.frozen,
            self.watcher != nil, self.candidate.valid(token, at: ProcessInfo.processInfo.systemUptime),
            self.sourceID == nil || (!self.source.isTerminated && CGPreflightScreenCaptureAccess())
          else { return }
          self.watcher = nil
          self.buttons[1].title = tr("监控")
          self.alert(tr("画面已变化 · 点击监控重新启用"))
        }
        if self.sourceID == nil { confirm() }
        else { self.owner?.hub.afterPending(self, action: confirm) }
      }
    }
  }
  func close() {
    guard !closed else { return }
    closed = true
    owner?.layoutChanged()
    sampleTimer?.invalidate()
    watcher = nil
    if sourceID == nil {
      output?.state = nil
      output?.receive = nil
    }
    output = nil
    last = nil
    image.image = nil
    w.close()
    remove?()
  }
}
private func orbitMenuIcon() -> NSImage {
  // Widen the gap between the two Orbit rings for menu-bar sizes.
  let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
    guard let context = NSGraphicsContext.current?.cgContext else { return false }
    context.saveGState()
    defer { context.restoreGState() }
    context.translateBy(x: rect.midX, y: rect.midY)
    context.rotate(by: -28 * .pi / 180)
    context.setStrokeColor(NSColor.black.cgColor)
    context.setLineWidth(1.65)
    for offset: CGFloat in [-1.85, 1.85] {
      context.strokeEllipse(in: CGRect(x: offset - 4.5, y: -7, width: 9, height: 14))
    }
    return true
  }
  icon.isTemplate = true
  icon.accessibilityDescription = "Portal"
  return icon
}

final class Portal: NSObject, NSApplicationDelegate, NSMenuDelegate {
  static let orbitIcon = orbitMenuIcon()
  var item: NSStatusItem!
  var cards = [Card]()
  lazy var hub = CaptureHub(self)
  weak var relinking: Card?
  var demands = DemandBook()
  var layoutPending = false
  func layoutChanged() {
    guard !layoutPending else { return }
    layoutPending = true
    DispatchQueue.main.async { [weak self] in self?.applyLayout() }
  }
  func applyLayout() {
    layoutPending = false
    var snapshot = [UUID: MirrorDemand]()
    for c in cards where !c.closed && !c.frozen && !c.stopped && !c.retryRequired {
      guard let source = c.sourceID else { continue }
      snapshot[c.mirrorID] = MirrorDemand(source: source, binding: c.bindingRevision,
        visible: c.wantsDisplay && !c.docked, watch: c.watcher != nil, preview: c.previewing && hub.previewsEnabled)
    }
    let next = demands.version + 1
    _ = demands.apply(snapshot, version: next)
    hub.sync()
  }
  var overlay: Overlay?
  var escape: Any?
  var shortcuts = PortalShortcut.load()
  var hotKeys = [EventHotKeyRef?](repeating: nil, count: PortalShortcut.actions.count)
  var settingsKeyMonitor: Any?
  var recordingShortcut: ((PortalShortcut) -> Void)?
  lazy var library = Library(self)
  var capsule: Capsule?
  var hoverTimer: Timer?
  var captureGroup: UUID?
  var restoreWindows = [NSWindow]()
  func installMainMenu() {
    let mainMenu = NSMenu()
    let header = NSMenuItem()
    mainMenu.addItem(header)
    header.submenu = NSMenu()
    header.submenu?.addItem(withTitle: tr("首选项…"), action: #selector(preferences), keyEquivalent: ",").target = self
    header.submenu?.addItem(.separator())
    header.submenu?.addItem(
      withTitle: tr("退出 Portal"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    NSApp.mainMenu = mainMenu
    let edit = NSMenuItem()
    mainMenu.addItem(edit)
    edit.submenu = NSMenu(title: tr("编辑"))
    for (name, selector, k) in [
      (tr("剪切"), "cut:", "x"), (tr("复制"), "copy:", "c"), (tr("粘贴"), "paste:", "v"), (tr("全选"), "selectAll:", "a"),
    ] {
      edit.submenu?.addItem(
        withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: k)
    }
  }
  func applicationDidFinishLaunching(_ n: Notification) {
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = Portal.orbitIcon
    let menu = NSMenu()
    menu.delegate = self
    item.menu = menu
    installMainMenu()
    var kind = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        var key = EventHotKeyID()
        guard let event,
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == 0x5052_544c
        else { return OSStatus(eventNotHandledErr) }
        let id = key.id
        DispatchQueue.main.async {
          guard let portal = NSApp.delegate as? Portal, portal.overlay == nil else { return }
          portal.handleShortcut(id)
        }
        return noErr
      }, 1, &kind, nil, nil)
    registerShortcuts()
    // Directly delivered window events may bypass Carbon's global hot key dispatch.
    settingsKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, self.recordingShortcut == nil, self.overlay == nil,
        self.hotKeys[2] != nil, event.window === self.library.manager,
        self.shortcuts[2].matches(event) else { return event }
      if !event.isARepeat { self.preferences() }
      return nil
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(retryShortcuts(_:)),
      name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    hub.observe()
    capsule = Capsule(self)
    hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
      self?.hover()
    }
    welcome()
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    welcome()
    return true
  }
  func handleShortcut(_ id: UInt32) {
    let index = Int(id) - 1
    guard shortcuts.indices.contains(index) else { return }
    if let recordingShortcut, library.manager?.isKeyWindow == true {
      recordingShortcut(shortcuts[index])
      return
    }
    switch id {
    case 1: selectRegion()
    case 2: showAll()
    case 3: preferences()
    default: break
    }
  }
  @objc func retryShortcuts(_ note: Notification) {
    if hotKeys.contains(nil) {
      registerShortcuts()
      library.changed()
    }
  }

  func applicationDidChangeScreenParameters(_ notification: Notification) { capsule?.position() }
  func hover() {
    hub.checkAccess()
    hub.tick(ProcessInfo.processInfo.systemUptime)
    guard overlay == nil else { return }
    let point = NSEvent.mouseLocation
    let now = ProcessInfo.processInfo.systemUptime
    capsule?.tick(point, now)
    for c in cards where c.w.isVisible && !c.docked && !c.moving {
      c.updateHover(at: point, now: now)
    }
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    menu.autoenablesItems = false
    @discardableResult func add(_ title: String, _ action: Selector, _ shortcut: Int? = nil) -> NSMenuItem {
      let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
      entry.target = self
      if let i = shortcut {
        let binding = shortcuts[i]
        if hotKeys[i] != nil {
          entry.keyEquivalent = binding.letter.lowercased()
          entry.keyEquivalentModifierMask = binding.menuModifiers
        } else { entry.title += tr("（快捷键不可用）") }
      }
      return entry
    }
    add(tr("新建局部镜像"), #selector(selectRegion), 0)
    add(tr("全部镜像"), #selector(showAll), 1)
    menu.addItem(.separator())
    let groups = NSMenu(title: tr("标签组"))
    let root = menu.addItem(withTitle: groups.title, action: nil, keyEquivalent: "")
    root.submenu = groups
    let counts = Dictionary(grouping: cards, by: \.group).mapValues(\.count)
    for group in library.groups {
      let name = "\(group.name)    \(counts[group.id] ?? 0)"
      let row = groups.addItem(withTitle: name, action: #selector(openGroup(_:)), keyEquivalent: "")
      row.representedObject = group.id
      row.target = self
      row.state = library.group == group.id ? .on : .off
    }
    if !library.groups.isEmpty { groups.addItem(.separator()) }
    groups.addItem(withTitle: tr("新建标签组…"), action: #selector(newGroup), keyEquivalent: "").target = self
    add(tr("关闭全部镜像"), #selector(clear)).isEnabled = !cards.isEmpty
    menu.addItem(.separator())
    add(tr("首选项…"), #selector(preferences), 2)
    menu.addItem(.separator())
    add(tr("退出 Portal"), #selector(exitApp)).keyEquivalent = "q"
  }
  @objc func showAll() {
    library.select(nil)
    welcome()
  }
  @objc func openGroup(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? UUID, library.groups.contains(where: { $0.id == id }) else { return }
    library.select(id)
    if library.members.isEmpty { welcome() } else { library.switchTo(id) }
  }
  @objc func newGroup() {
    welcome()
    library.edit(nil)
  }
  @objc func preferences() {
    welcome()
    library.settings = .general
  }
  @objc func welcome() { library.manage() }
  @objc func clear() {
    library.back?.orderOut(nil)
    library.rail?.orderOut(nil)
    for c in Array(cards) { c.close() }
  }
  @objc func exitApp() { NSApp.terminate(nil) }
  func applicationWillTerminate(_ notification: Notification) {
    if let settingsKeyMonitor { NSEvent.removeMonitor(settingsKeyMonitor) }
    unregisterShortcuts()
    clear()
  }
  func add(_ card: Card) {
    card.owner = self
    cards.append(card)
    library.changed()
    card.remove = { [weak self, weak card] in
      self?.cards.removeAll { $0 === card }
      if card?.onShelf == true { self?.library.refreshDock() }
      self?.library.changed()
    }
  }
  func notice(_ s: String) {
    #if CAPTURE_E2E
      print("Capture error:", s)
      return
    #else
    NSApp.activate()
    let a = NSAlert()
    a.messageText = "Portal"
    a.informativeText = s
    a.runModal()
    #endif
  }
  @objc func selectRegion() {
    guard overlay == nil, let screen = screenAtPointer() else { return }
    guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
      notice(tr("请在系统设置的「隐私与安全性 → 屏幕与系统音频录制」中允许 Portal，然后退出并重新打开。"))
      return
    }
    showSelection(on: screen)
  }
  func showSelection(on screen: NSScreen) {
    capsule?.hidePreview()
    if capsule?.open == true { capsule?.display(false) }
    captureGroup = library.group
    restoreWindows = NSApp.windows.filter {
      $0.isVisible && $0 is FloatingPanel && $0 !== library.manager && $0.frame.intersects(screen.frame)
    }
    if library.manager?.frame.intersects(screen.frame) == true { library.manager?.orderOut(nil) }
    restoreWindows.forEach { $0.orderOut(nil) }
    NSApp.activate()
    let w = Overlay(
      contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.backgroundColor = .clear
    w.isOpaque = false
    w.level = .screenSaver
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    let view = Region(frame: CGRect(origin: .zero, size: screen.frame.size))
    view.finish = { [weak self] r in self?.finish(r) }
    w.contentView = view
    overlay = w
    w.makeKeyAndOrderFront(nil)
    escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak view] e in
      if e.keyCode == 36 || e.keyCode == 76 {
        view?.confirm()
        return nil
      }
      if e.keyCode == 53 {
        self?.finish(nil)
        return nil
      }
      return e
    }
  }
  func finish(_ r: CGRect?) {
    let replacement = relinking
    relinking = nil
    if let escape {
      NSEvent.removeMonitor(escape)
      self.escape = nil
    }
    overlay?.orderOut(nil)
    overlay = nil
    for c in cards where restoreWindows.contains(c.w) && !c.docked && !c.frozen {
      if let frame = c.last { c.show(frame) }
    }
    restoreWindows.forEach { $0.orderFrontRegardless() }
    restoreWindows = []
    if r == nil {
      welcome()
      return
    }
    guard let r, let first = NSScreen.screens.first else { return }
    let pick = screenRect(r, top: first.frame.maxY)
    let list =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    for info in list {
      guard let pid = info[kCGWindowOwnerPID as String] as? Int32, pid != getpid(),
        (info[kCGWindowLayer as String] as? Int) == 0,
        let id = info[kCGWindowNumber as String] as? UInt32,
        let raw = info[kCGWindowBounds as String] as? NSDictionary,
        let frame = CGRect(dictionaryRepresentation: raw),
        frame.contains(CGPoint(x: pick.midX, y: pick.midY))
      else { continue }
      guard normalized(pick, in: frame) != nil else { break }
      if let replacement {
        Task { @MainActor in await self.hub.relink(replacement, id, pid, pick) }
        return
      }
      let group = captureGroup
      Task { @MainActor in await self.start(id, pid, pick, r, group: group) }
      return
    }
    notice(tr("请在同一个可见的应用窗口内框选，至少 48 × 32 点。"))
  }
  @MainActor func start(_ id: UInt32, _ pid: Int32, _ pick: CGRect, _ r: CGRect, group: UUID?) async
  {
    do {
      guard let instance = NSRunningApplication(processIdentifier: pid), !instance.isTerminated else { return }
      let content = try await hub.catalog()
      guard
        let window = content.windows.first(where: {
          $0.windowID == id && $0.owningApplication?.processID == pid
        }),
        let rect = normalized(pick, in: window.frame),
        let app = NSRunningApplication(processIdentifier: pid)
      else {
        notice(tr("窗口已移动或不可用，请重新框选。"))
        return
      }
      guard !app.isTerminated, app.isEqual(instance), CGPreflightScreenCaptureAccess() else { return }
      let f =
        (NSScreen.screens.first { $0.frame.contains(CGPoint(x: r.midX, y: r.midY)) } ?? NSScreen
        .main!).visibleFrame
      let width = min(f.width, 720, max(240, r.width), f.height * 0.72 * r.width / r.height)
      let height = width * r.height / r.width
      let target = CGRect(
        x: min(f.maxX - width, max(f.minX, r.midX - width / 2 + 18)),
        y: min(f.maxY - height, max(f.minY, r.midY - height / 2 - 18)), width: width, height: height
      )
      let card = Card(frame: target, source: app)
      card.sourceID = cards.first {
        $0.windowID == id && !$0.stopped && !$0.source.isTerminated && $0.source.isEqual(app)
      }?.sourceID ?? UUID()
      card.windowID = id
      card.region = rect
      card.aspect = window.frame.width / window.frame.height
      layoutChanged()
      card.group = library.groups.first { $0.id == group }?.id
      card.customTitle = app.localizedName ?? tr("窗口")
      add(card)
      library.selected.insert(ObjectIdentifier(card))
      library.changed()
      applyLayout()
    } catch { notice(tr("无法启动镜像。") + error.localizedDescription) }
  }
}
#if CAPTURE_E2E
  let testApplication = NSApplication.shared
  Task { @MainActor in await captureTest() }
  testApplication.run()
#else
if CommandLine.arguments.contains("--test") {
  AppLanguage.test()
  let frame = CGRect(x: -300, y: 80, width: 400, height: 200)
  let r = CGRect(x: -200, y: 80, width: 100, height: 100)
  precondition(normalized(r, in: frame) == CGRect(x: 0.25, y: 0, width: 0.25, height: 0.5))
  precondition(
    cropBox(normalized(r, in: frame)!, width: 800, height: 400)
      == CGRect(x: 200, y: 200, width: 200, height: 200))
  precondition(normalized(r.offsetBy(dx: -101, dy: 0), in: frame) == nil)
  precondition(screenRect(screenRect(r, top: 1080), top: 1080) == r)
  let area = CGRect(x: -1600, y: -500, width: 1600, height: 900)
  precondition(
    snapped(CGRect(x: -1590, y: -494, width: 370, height: 180), in: area).origin == area.origin)
  let watch = Watch(base: Array(repeating: 0, count: 100))
  precondition(!watch.changed(Array(repeating: 32, count: 100)))
  precondition(!watch.changed(Array(repeating: 33, count: 8) + Array(repeating: 0, count: 92)))
  precondition(watch.changed(Array(repeating: 33, count: 9) + Array(repeating: 0, count: 91)))
  let buf = CGContext(
    data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  let bounds = CGRect(x: 0, y: 0, width: 64, height: 36)
  buf.setFillColor(gray: 0, alpha: 1)
  buf.fill(bounds)
  let test = Watch(base: fingerprint(buf.makeImage()!))
  buf.setFillColor(gray: 1, alpha: 1)
  buf.fill(bounds)
  let changed = fingerprint(buf.makeImage()!)
  precondition(test.changed(changed))
  print("PASS geometry, clipping, display coordinates, snap and change thresholds")
} else if CommandLine.arguments.contains("--smoke") {
  _ = NSApplication.shared
  print(
    "Screen recording granted:", CGPreflightScreenCaptureAccess(), "Displays:",
    NSScreen.screens.count)
  fflush(stdout)
  func checkCapsule(_ passed: Bool, _ reason: String) {
    guard passed else {
      fputs("FAIL capsule: \(reason)\n", stderr)
      exit(1)
    }
  }
  func dragCapsule(_ panel: FloatingPanel) {
    let before = panel.frame
    let area = panel.screen?.visibleFrame ?? visibleArea()
    let dx: CGFloat = before.midX >= area.midX ? -54 : 54
    let dy: CGFloat = before.midY >= area.midY ? -48 : 48
    func event(_ kind: NSEvent.EventType) -> NSEvent {
      let point = CGPoint(x: before.width / 2, y: before.height / 2)
      return NSEvent.mouseEvent(with: kind,
        location: kind == .leftMouseDown ? point : CGPoint(x: point.x + dx, y: point.y + dy),
        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    checkCapsule(panel.capsuleDrag, "drag disabled")
    NSApp.postEvent(event(.leftMouseUp), atStart: true)
    NSApp.postEvent(event(.leftMouseDragged), atStart: true)
    let center = CGPoint(x: before.midX, y: before.midY)
    var pointer = center
    let dragged = panel.trackCapsule {
      defer { pointer = CGPoint(x: center.x + dx, y: center.y + dy) }
      return pointer
    }
    checkCapsule(dragged, "drag treated as click")
    let expected = fitted(before.offsetBy(dx: dx, dy: dy), in: area)
    checkCapsule(abs(panel.frame.minX - expected.minX) <= 1 &&
      abs(panel.frame.minY - expected.minY) <= 1 && !panel.trackingCapsule,
      "expected \(expected), got \(panel.frame)")
  }
  func solid(_ gray: CGFloat) -> CGImage {
    let ctx = CGContext(
      data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
    ctx.setFillColor(gray: gray, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
    return ctx.makeImage()!
  }
  let black = solid(0)
  let white = solid(1)
  let surface = CGRect(x: 0, y: 0, width: 200, height: 120)
  let background = CIImage(color: .black).cropped(to: surface)
  let patch = CIImage(color: .white).cropped(to: CGRect(x: 100, y: 60, width: 100, height: 60))
  let scene = patch.composited(over: background)
  for y in 0...1 {
    for x in 0...1 {
      let output = Frames(CGRect(x: CGFloat(x) / 2, y: CGFloat(y) / 2, width: 0.5, height: 0.5))
      var received = false
      output.receive = { image in
        precondition(image.width == 100 && image.height == 60)
        precondition(fingerprint(image).allSatisfy { x == 1 && y == 0 ? $0 > 245 : $0 < 10 })
        received = true
      }
      output.render(scene)
      waitFor(0.05)
      precondition(received)
    }
  }
  print("PASS Core Image quadrant crops")
  fflush(stdout)
  let card = Card(frame: CGRect(x: 100, y: 100, width: 370, height: 240), source: .current)
  func waitFor(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
  precondition(!card.buttons[1].isEnabled)
  card.accept(black)
  card.act(card.buttons[1])
  card.dock()
  waitFor(10)
  precondition(card.docked && card.alertCount == 0)
  card.accept(white)
  waitFor(0.1)
  card.accept(black)
  waitFor(0.4)
  precondition(card.alertCount == 0 && card.pending == nil)
  for (i, frame) in [white, black].enumerated() {
    if i == 1 {
      card.act(card.buttons[1])
      card.dock()
    }
    let start = ProcessInfo.processInfo.systemUptime
    card.accept(frame)
    while card.alertCount == i && ProcessInfo.processInfo.systemUptime - start < 2 { waitFor(0.01) }
    print("Synthetic alert through expansion (s)", ProcessInfo.processInfo.systemUptime - start)
    card.accept(frame)
    waitFor(0.45)
    precondition(!card.docked && card.watcher == nil && card.alertCount == i + 1)
  }
  card.act(card.buttons[1])
  card.accept(white)
  card.act(card.buttons[0])
  let held = card.image.image
  card.accept(black)
  waitFor(0.4)
  precondition(card.image.image === held && card.alertCount == 2 && card.watcher == nil)
  card.act(card.buttons[0])
  precondition(card.image.image !== held && card.last === black)
  card.act(card.buttons[1])
  card.accept(white)
  card.interrupt(.suspended)
  precondition(card.watcher != nil && card.pending == nil)
  card.accept(black)
  precondition(card.buttons[1].isEnabled && card.watcher != nil)
  card.interrupt(.stopped)
  card.interrupt(.stopped)
  card.accept(white)
  precondition(card.alertCount == 2 && card.last === black)
  card.close()
  precondition(card.last == nil)
  print(
    "PASS synthetic 10s idle, transient, forward/reverse, freeze, resume, interruption and cleanup")
  fflush(stdout)
  let region = Region(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
  region.begin(CGPoint(x: 450, y: 250))
  region.drag(CGPoint(x: 100, y: 100))
  precondition(region.box == CGRect(x: 100, y: 100, width: 350, height: 150))
  region.begin(CGPoint(x: 100, y: 100))
  region.drag(CGPoint(x: 460, y: 260))
  precondition(region.box.size == CGSize(width: 48, height: 32))
  region.begin(CGPoint(x: 426, y: 234))
  region.drag(CGPoint(x: 900, y: 900))
  precondition(region.box.maxX == 600 && region.box.maxY == 400)
  let app = Portal()
  let library = app.library
  func snapshot(_ view: NSView?, _ name: String) {
    guard CommandLine.arguments.contains("--preview"), let window = view?.window,
      window.isVisible, window.windowNumber > 0 else { return }
    let capture = Process()
    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    capture.arguments = ["-x", "-o", "-l\(window.windowNumber)", "/private/tmp/portal-\(name).png"]
    do { try capture.run(); capture.waitUntilExit() }
    catch { print("Preview unavailable", error) }
  }
  for screen in NSScreen.screens {
    let center = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
    guard let target = screenAtPointer(center) else { fatalError("No target display") }
    app.showSelection(on: target)
    precondition(app.overlay?.frame == screen.frame)
    precondition(NSApp.windows.filter { $0 is Overlay && $0.isVisible }.count == 1)
    app.finish(nil)
    precondition(app.overlay == nil)
  }
  print("PASS single selection overlay on each display")
  let shelfCards = (0..<3).map { index in
    let c = Card(frame: CGRect(x: 120, y: 180 + 140 * index, width: 320, height: 110), source: .current)
    app.add(c)
    c.customTitle = "同名来源"
    c.accept(Library.sample(index, false))
    checkCapsule(c.image.frame == c.w.surface.bounds, "inset in mirror")
    c.dock()
    return c
  }
  let leader = shelfCards[0]
  checkCapsule(library.dockStack.count == 3 && shelfCards.filter { $0.w.isVisible } == [leader],
    "multiple ungrouped capsules")
  checkCapsule(leader.buttons[3].title.contains("3"), "missing count")
  waitFor(0.1)
  snapshot(leader.w.contentView, "shelf")
  dragCapsule(leader.w)
  let shelfFrame = leader.w.frame
  let choices = leader.dockMenu(library.dockStack)
  checkCapsule(choices.items.count == 5 && choices.items[1].target === shelfCards[1], "wrong restore target")
  shelfCards[1].restoreDockItem()
  checkCapsule(library.dockStack.count == 2 && !shelfCards[1].docked, "single restore")
  library.selected = [ObjectIdentifier(leader)]
  library.erase(library.selectedCards, groupID: nil)
  checkCapsule(shelfCards[2].w.isVisible && shelfCards[2].w.frame == shelfFrame, "lost shelf after deletion")
  shelfCards[1].dock()
  shelfCards[2].restoreDockStack()
  checkCapsule(library.dockStack.isEmpty && app.cards.allSatisfy { !$0.docked && $0.w.isVisible }, "restore all")
  library.selected = Set(app.cards.map(ObjectIdentifier.init))
  library.query = "无匹配"
  library.erase(library.selectedCards, groupID: nil)
  checkCapsule(app.cards.isEmpty && library.selected.isEmpty && shelfCards.allSatisfy { $0.closed }, "batch delete")
  library.query = ""
  print("PASS borderless mirror, shared shelf, individual and full restore, selected deletion")
  let group = MirrorGroup(name: "开发测试")
  library.groups = [group]
  let capsule = Capsule(app)
  precondition(PreviewContent.recent(library).group == group.id)
  let tip = CGPoint(x: capsule.anchor.x, y: capsule.anchor.y - 12)
  capsule.setTopVisible(false)
  capsule.tick(tip, -2)
  capsule.tick(tip, -1)
  checkCapsule(!capsule.panel.isVisible && !capsule.open, "hidden top capsule responded")
  capsule.setTopVisible(true)
  capsule.tick(tip, 0)
  capsule.tick(tip, 0.2)
  precondition(capsule.open && capsule.panel.frame.width == 312)
  capsule.tick(.zero, 1)
  capsule.tick(.zero, 1.3)
  precondition(!capsule.open && capsule.panel.frame.width == 64)
  dragCapsule(capsule.panel)
  let movedFrame = capsule.panel.frame
  capsule.display(true)
  capsule.display(false)
  checkCapsule(capsule.panel.frame == movedFrame, "position lost after hover")
  capsule.display(true)
  dragCapsule(capsule.panel)
  capsule.display(false)
  checkCapsule(capsule.panel.frame.midX == capsule.anchor.x, "expanded drag lost")
  let edge = capsule.panel.screen?.visibleFrame ?? visibleArea()
  capsule.anchor = CGPoint(x: edge.minX + 32, y: edge.minY + 30)
  capsule.display(true)
  checkCapsule(edge.contains(capsule.panel.frame), "preview off screen")
  capsule.display(false)
  checkCapsule(capsule.panel.frame.minX == edge.minX && capsule.panel.frame.minY == edge.minY, "edge position lost")
  print("PASS compact and expanded capsule drag")
  for i in 0..<6 {
    let mirror = Card(frame: CGRect(x: 90, y: 90, width: 340, height: 130), source: .current)
    app.add(mirror)
    mirror.customTitle = "测试窗口 \(i)"
    mirror.accept(i % 2 == 0 ? black : white)
    if i < 5 { mirror.group = group.id }
  }
  let first = app.cards[0]
  let last = app.cards[5]
  precondition(PreviewContent.recent(library).cards.first === last)
  let menu = NSMenu()
  app.menuNeedsUpdate(menu)
  precondition(menu.items.filter { $0.isSeparatorItem }.count == 3)
  let submenu = menu.item(withTitle: tr("标签组"))!.submenu!
  precondition(submenu.items.first?.title == "开发测试    5")
  precondition(menu.items.contains { $0.action == #selector(Portal.preferences) })
  app.openGroup(submenu.items.first!)
  precondition(library.scope == group.id && library.showing.count == 5)
  app.showAll()
  precondition(library.group == nil && library.members.count == 6)
  last.reveal()
  app.handleShortcut(3)
  precondition(library.settings == .general)
  library.settings = .capsule
  waitFor(0.2)
  library.settings = nil
  print("PASS menu sections, group count, preferences and top capsule visibility")
  last.dock()
  precondition(Portal.orbitIcon.isTemplate && last.buttons[3].image === Portal.orbitIcon)
  dragCapsule(last.w)
  let movedChip = last.w.frame
  last.dock()
  last.dock()
  checkCapsule(last.w.frame == movedChip && last.docked, "mirror position lost")
  capsule.setTopVisible(false)
  capsule.tick(CGPoint(x: last.w.frame.midX, y: last.w.frame.midY), 2)
  func dragWithPreview(_ source: FloatingPanel) {
    guard let preview = capsule.preview, preview.isVisible else { fatalError("Missing preview") }
    let x = preview.frame.minX
    let initial = source.frame.minX
    dragCapsule(source)
    checkCapsule(abs(preview.frame.minX - x - (source.frame.minX - initial)) < 1,
      "preview did not move with capsule")
    checkCapsule(preview.isVisible && !preview.frame.intersects(source.frame), "preview overlaps capsule")
  }
  dragWithPreview(last.w)
  capsule.tick(.zero, 3)
  precondition(capsule.preview == nil)
  let chip = last.w
  func chipEvent(_ type: NSEvent.EventType) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: CGPoint(x: 32, y: 18), modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: chip.windowNumber,
      context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
  }
  NSApp.postEvent(chipEvent(.leftMouseUp), atStart: true)
  chip.sendEvent(chipEvent(.leftMouseDown))
  checkCapsule(!last.docked, "click did not expand mirror")
  print("PASS click after capsule drag")
  library.selected.insert(ObjectIdentifier(last))
  library.manage()
  waitFor(0.6)
  precondition(library.manager?.isVisible == true)
  for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
    precondition(library.manager?.standardWindowButton(kind)?.isEnabled == true)
  }
  let pair = ["J", "K", ","].map { PortalShortcut(letter: $0, modifiers: UInt32(cmdKey | controlKey | optionKey | shiftKey)) }
  let testStore = UserDefaults(suiteName: "Portal.Tests." + UUID().uuidString)!
  testStore.set(try! JSONEncoder().encode(Array(pair.prefix(2))), forKey: "shortcuts")
  precondition(PortalShortcut.load(testStore) == Array(pair.prefix(2)) + [PortalShortcut.defaults[2]])
  precondition(app.applyShortcuts(pair, store: testStore))
  app.menuNeedsUpdate(menu)
  let settingsItem = menu.item(withTitle: tr("首选项…"))!
  precondition(settingsItem.keyEquivalent == "," && settingsItem.keyEquivalentModifierMask == pair[2].menuModifiers)
  print("PASS settings shortcut, menu and legacy migration")
  precondition(!app.applyShortcuts([pair[0], pair[1], pair[0]], store: testStore))
  precondition(app.shortcuts == pair && PortalShortcut.load(testStore) == pair)
  let taken = PortalShortcut(letter: "L", modifiers: pair[0].modifiers)
  if let occupied = taken.register(4) {
    precondition(!app.applyShortcuts([pair[0], pair[1], taken], store: testStore))
    precondition(!app.hotKeys.contains(nil) && app.shortcuts == pair)
    UnregisterEventHotKey(occupied)
    print("PASS conflict rollback")
  }
  app.unregisterShortcuts()
  testStore.removeObject(forKey: "shortcuts")
  precondition(PortalShortcut.load(testStore) == PortalShortcut.defaults)
  library.applyLevel(.normal, mirrors: .floating)
  precondition(library.manager?.level == .normal && first.w.level == .floating && capsule.panel.level == .normal)
  library.applyLevel(.floating, mirrors: .normal)
  precondition(first.w.level == .normal && capsule.panel.level == .floating)
  library.applyLevel(Library.windowLevel)
  precondition(first.w.level == Library.mirrorLevel)
  let manager = library.manager!
  let beforeZoom = manager.frame
  manager.performZoom(nil)
  waitFor(0.5)
  precondition(manager.frame != beforeZoom)
  manager.performZoom(nil)
  waitFor(0.5)
  manager.miniaturize(nil)
  waitFor(0.8)
  precondition(manager.isMiniaturized)
  library.manage()
  waitFor(0.8)
  precondition(!manager.isMiniaturized && manager.isVisible)
  manager.performClose(nil)
  precondition(!manager.isVisible)
  library.manage()
  print("PASS level changes, zoom, minimize, close and reopen")
  library.settings = .general
  waitFor(0.2)
  library.settings = .shortcuts
  waitFor(0.2)
  library.settings = nil
  print("PASS window controls, shortcut registration, duplicate rejection, recent and docked previews")
  library.switchTo(group.id)
  waitFor(0.3)
  precondition(library.showing.count == 5 && first.w.isVisible && !last.w.isVisible)
  if library.pagesize < 5 {
    library.page(1)
    precondition(!first.w.isVisible)
    library.switchTo(nil)
    library.switchTo(group.id)
    precondition(library.offset == 1 && !first.w.isVisible)
    library.page(-1)
    precondition(first.w.isVisible)
  }
  let top = first.w.frame.maxY
  let compact = first.w.frame
  let corner = CGPoint(x: compact.maxX - 12, y: compact.minY + 12)
  let center = CGPoint(x: compact.midX, y: compact.midY)
  first.updateHover(at: center, now: 0)
  first.updateHover(at: corner, now: 0.1)
  first.updateHover(at: corner, now: 1)
  precondition(first.canvas.gripVisible && !first.expanded && first.w.frame == compact)
  first.updateHover(at: center, now: 2)
  first.updateHover(at: center, now: 2.2)
  precondition(first.w.frame.maxY == top && !first.buttons[4].isHidden)
  let closeButton = first.buttons[4].frame
  let closePoint = first.w.convertPoint(toScreen: CGPoint(x: closeButton.midX, y: closeButton.midY))
  first.updateHover(at: closePoint, now: 2.3)
  precondition(first.expanded && !first.canvas.gripVisible)
  first.updateHover(at: corner, now: 2.4)
  precondition(first.canvas.gripVisible && !first.expanded && first.w.frame == compact)
  first.moving = true
  first.updateHover(at: center, now: 3)
  first.updateHover(at: center, now: 4)
  precondition(!first.expanded && first.canvas.gripVisible)
  first.moving = false
  first.resizeRelease = center
  first.updateHover(at: center, now: 5)
  first.updateHover(at: center, now: 6)
  precondition(!first.expanded)
  print("PASS resize corner, toolbar exclusion, drag and release")
  first.zoom(1.2)
  precondition(first.buttons[4].isHidden && first.w.frame.width == 408)
  let saved = first.w.frame
  library.toggle()
  precondition(!first.w.isVisible)
  guard let foldedRail = library.rail else { fputs("FAIL missing group rail\n", stderr); exit(1) }
  capsule.tick(CGPoint(x: foldedRail.frame.midX, y: foldedRail.frame.midY), 5)
  dragWithPreview(foldedRail)
  capsule.tick(.zero, 6)
  let movedRail = foldedRail.frame
  library.toggle()
  library.toggle()
  checkCapsule(library.folded && library.rail?.frame == movedRail, "folded position lost")
  print("PASS mirror and folded group capsule drag and position restoration")
  library.toggle()
  precondition(first.w.frame == saved)
  library.hide(first)
  precondition(!first.w.isVisible && library.showing.count == 4)
  library.switchTo(nil)
  precondition(library.showing == [last] && last.w.isVisible)
  library.switchTo(group.id)
  precondition(first.w.frame == saved)
  library.erase(library.showing, groupID: group.id)
  precondition(app.cards == [last] && first.closed && library.groups.isEmpty)
  app.clear()
  capsule.panel.close()
  print("PASS selection, capsule, manager, hover, zoom, group layout, fold, switch and delete")
  if CommandLine.arguments.contains("--preview") {
    library.select(nil)
    library.manage()
    waitFor(0.4)
    snapshot(library.manager?.contentView, "empty")
  }
  library.examples()
  waitFor(0.35)
  snapshot(library.rail?.contentView, "rail")
  snapshot(app.cards.first?.w.contentView, "mirror")
  precondition(library.showing.count == 3 && library.showing.allSatisfy { $0.last?.width == 640 })
  library.select(library.scope)
  library.selected = Set(app.cards.map(ObjectIdentifier.init))
  library.manage()
  waitFor(0.5)
  snapshot(library.manager?.contentView, "02-preview")
  app.clear()
  print("PASS offline examples")
} else {
  let app = NSApplication.shared
  let portal = Portal()
  app.delegate = portal
  app.run()
}
#endif
