import AppKit
import ScreenCaptureKit

// All ownership transitions run on the main queue. Async completions must still own their slot.
final class CaptureHub: NSObject {
  private final class Session {
    let router = FrameRouter()
    var lanes = [UUID: FrameLane]()
    var config: SCStreamConfiguration?
    var updating = false
    var lowerAt: TimeInterval?
    var rate = 12
    var lastActive = Set<UUID>()
    let key: UUID
    let id = UUID()
    let source: UUID
    var generation = 0
    var grace = Grace()
    var stream: SCStream?
    var output: Frames?
    var stopping = false
    var starting = false
    var retries = 0
    var retry: DispatchWorkItem?
    var consumers = [UUID: Subscription]()
    init(_ key: UUID, _ source: UUID) { self.key = key; self.source = source }
  }

  unowned let owner: Portal
  private var queue = StartupQueue()
  private var urgent = Set<UUID>()
  private var directory: Task<SCShareableContent, Error>?
  private var hover = HoverIntent()
  private var previews = Set<UUID>()
  private var reserved = 0
  private let cacheQueue = DispatchQueue(label: "portal.cache", qos: .utility)
  private var previous = Set<UUID>()
  private var sessions = [UUID: Session]()
  private var suspended = false
  private var denied = false
  private var checked: TimeInterval = 0
  private var epoch = 0
  init(_ owner: Portal) { self.owner = owner }
  private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

  func observe() {
    let center = NSWorkspace.shared.notificationCenter
    for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
      center.addObserver(self, selector: #selector(sleepNow), name: event, object: nil)
    }
    for event in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
      center.addObserver(self, selector: #selector(wake), name: event, object: nil)
    }
    center.addObserver(self, selector: #selector(terminated), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    DistributedNotificationCenter.default().addObserver(self, selector: #selector(sleepNow),
      name: Notification.Name("com.apple.screenIsLocked"), object: nil)
    DistributedNotificationCenter.default().addObserver(self, selector: #selector(wake),
      name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
  }

  @objc private func terminated(_ note: Notification) {
    for c in owner.cards where c.sourceID != nil && c.source.isTerminated { invalidate(c) }
  }
  @objc private func sleepNow(_ note: Notification) {
    suspended = true
    mask()
  }
  @objc private func wake(_ note: Notification) {
    suspended = false
    checked = 0
    checkAccess()
    if !denied { restore() }
  }
  func checkAccess() {
    guard now - checked >= 1, owner.cards.contains(where: { $0.sourceID != nil }) else { return }
    checked = now
    let revoked = !CGPreflightScreenCaptureAccess()
    guard revoked != denied else { return }
    denied = revoked
    if revoked {
      mask()
      owner.notice(tr("请在系统设置的「隐私与安全性 → 屏幕与系统音频录制」中允许 Portal，然后退出并重新打开。"))
    } else if !suspended { restore() }
  }
  private func mask() {
    epoch += 1
    owner.capsule?.hidePreview()
    for c in owner.cards where c.sourceID != nil {
      c.masked = true
      c.image.image = nil
      c.interrupt(.suspended)
      if denied { c.watcher = nil; c.buttons[1].title = tr("监控") }
      if !c.frozen { c.last = nil }
    }
    sync()
  }
  private func restore() {
    for c in owner.cards where c.sourceID != nil {
      c.masked = false
      if c.frozen, let held = c.last { c.show(held); c.buttons[0].isEnabled = true }
    }
    owner.layoutChanged()
  }
  private func invalidate(_ c: Card) {
    c.bindingRevision += 1
    c.interrupt(.stopped)
    if !c.frozen { c.last = nil; c.image.image = nil }
    owner.layoutChanged()
  }

  private func members(_ s: Session) -> [Card] {
    owner.cards.filter { !$0.closed && !$0.masked && !$0.stopped && $0.sourceID == s.source &&
      s.consumers[$0.mirrorID]?.demand.binding == $0.bindingRevision }
  }
  func sync() {
    let desired = suspended || denied ? [:] : owner.demands.sources
    let active = suspended || denied ? Set<UUID>() : Set(owner.demands.active.keys)
    for c in owner.cards where c.sourceID != nil {
      if previous.contains(c.mirrorID) && !active.contains(c.mirrorID) {
        c.recoveryID += 1
        c.recovering = false
        if !c.stopped && !c.frozen && !c.masked { store(c) }
        c.output = nil
        c.stream = nil
      } else if !previous.contains(c.mirrorID) && active.contains(c.mirrorID) {
        c.recoveryID += 1
        recover(c)
      }
    }
    previous = active
    for s in Array(sessions.values) {
      if desired[s.key]?.values.first?.demand.source != s.source {
        let ordinary = owner.cards.contains { c in
          s.lastActive.contains(c.mirrorID) && !c.closed && !c.frozen && !c.masked && !c.stopped && c.sourceID == s.source
        }
        s.consumers = [:]
        s.output?.enabled = false
        s.router.replace([:])
        s.lanes = [:]
        s.lowerAt = nil
        if ordinary && !s.starting && s.stream != nil && !s.stopping { sleep(s) }
        else { stop(s) }
      }
    }
    var scheduled = Set<UUID>()
    for card in owner.cards {
      guard let key = card.sourceID else { continue }
      guard let subs = desired[key], scheduled.insert(key).inserted else { continue }
      guard let source = subs.values.first?.demand.source else { continue }
      let s = sessions[key] ?? Session(key, source)
      guard !s.stopping && s.source == source else { continue }
      sessions[key] = s
      if s.grace.expired(at: now) { stop(s); continue }
      s.grace.resume()
      s.consumers = subs
      s.lastActive = Set(subs.keys)
      if s.stream != nil { route(s) }
      s.output?.enabled = true
      if s.stream == nil && !s.starting && s.retry == nil {
        let previewOnly = subs.values.allSatisfy { !$0.demand.visible && !$0.demand.watch }
        queue.request(key, !urgent.isDisjoint(with: subs.keys) ? .direct : previewOnly ? .preview : .normal)
      }
    }
    urgent = urgent.intersection(active).subtracting(sessions.values.filter { $0.stream != nil }.flatMap { $0.consumers.keys })
    drain()
  }

  private func valid(_ s: Session, _ generation: Int) -> Bool {
    sessions[s.key] === s && !s.stopping && s.generation == generation && !denied && !suspended
  }

  func promote(_ c: Card) {
    urgent.insert(c.mirrorID)
    owner.layoutChanged()
  }

  func preview(_ cards: [Card], at time: TimeInterval, dragging: Bool) {
    let ids = hover.update(cards.map { $0.mirrorID }, at: time, dragging: dragging)
    guard ids != previews else { return }
    previews = ids
    for c in owner.cards { c.previewing = ids.contains(c.mirrorID) }
    owner.layoutChanged()
  }

  @MainActor func catalog() async throws -> SCShareableContent {
    if let directory { return try await directory.value }
    let task = Task { try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) }
    directory = task
    defer { directory = nil }
    return try await task.value
  }

  private func drain() {
    while let id = queue.take() {
      guard let s = sessions[id], !s.stopping, !members(s).isEmpty else {
        queue.finish(id)
        continue
      }
      begin(s)
    }
  }

  private func begin(_ s: Session) {
    guard let c = members(s).first else { return }
    s.starting = true
    s.generation += 1
    let g = s.generation
    let app = c.source, window = c.windowID
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak s] in
      guard let self, let s, s.starting, self.valid(s, g) else { return }
      self.failure(s, g)
    }
    Task { @MainActor in
      do {
        let content = try await self.catalog()
        guard self.valid(s, g) else { return }
        guard !app.isTerminated, NSRunningApplication(processIdentifier: app.processIdentifier)?.isEqual(app) == true,
          let target = content.windows.first(where: {
            $0.windowID == window && $0.owningApplication?.processID == app.processIdentifier
          }), CGPreflightScreenCaptureAccess() else {
          self.failure(s, g)
          return
        }
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let config = SCStreamConfiguration()
        let size = target.frame.size
        let scale = min(CGFloat(filter.pointPixelScale), 2880 / max(size.width, size.height))
        config.width = max(2, Int(size.width * scale))
        config.height = max(2, Int(size.height * scale))
        config.ignoreShadowsSingleWindow = true
        config.showsCursor = false
        config.capturesAudio = false
        config.preservesAspectRatio = false
        config.scalesToFit = true
        config.queueDepth = 3
        s.rate = s.consumers.values.contains { $0.demand.visible || $0.demand.watch } ? 12 : 4
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(s.rate))
        s.config = config
        s.updating = false
        let out = Frames(c.region)
        let stream = SCStream(filter: filter, configuration: config, delegate: out)
        s.stream = stream
        s.output = out
        let router = s.router
        out.forward = { router.push($0) }
        self.route(s)
        out.state = { [weak self, weak s] state in
          guard let self, let s, self.valid(s, g) else { return }
          if state == .stopped { self.failure(s, g) }
          else {
            s.router.replace([:])
            s.lanes = [:]
            self.members(s).forEach { $0.interrupt(state) }
            self.route(s)
          }
        }
        try stream.addStreamOutput(out, type: .screen, sampleHandlerQueue: DispatchQueue(label: "portal.frames"))
        try await stream.startCapture()
      } catch { self.failure(s, g) }
    }
  }

  private func failure(_ s: Session, _ g: Int) {
    guard valid(s, g), s.retry == nil else { return }
    checked = 0
    checkAccess()
    guard valid(s, g) else { return }
    let cards = members(s)
    cards.forEach { $0.interrupt(.suspended) }
    if cards.contains(where: { $0.source.isTerminated }) {
      cards.forEach(invalidate)
      stop(s)
      return
    }
    stop(s, retry: true)
  }

  private func stop(_ s: Session, retry: Bool = false) {
    guard !s.stopping, sessions[s.key] === s else { return }
    queue.cancel(s.key)
    s.stopping = true
    s.generation += 1
    s.retry?.cancel()
    s.retry = nil
    s.router.replace([:])
    s.lanes = [:]
    s.output?.enabled = false
    s.output?.receive = nil
    s.output?.state = nil
    let stream = s.stream
    let finish: (Error?) -> Void = { [weak self] error in
      DispatchQueue.main.async {
        guard let self, self.sessions[s.key] === s else { return }
        if error != nil {
          // Keep ownership until the framework confirms cleanup.
          self.members(s).forEach { $0.interrupt(.suspended) }
          return
        }
        self.queue.finish(s.key)
        defer { self.drain() }
        s.stream = nil
        s.output = nil
        s.config = nil
        s.starting = false
        s.stopping = false
        if retry && !s.consumers.isEmpty && !self.denied && !self.suspended {
          guard s.retries < 3 else {
            self.members(s).forEach { self.invalidate($0) }
            self.sessions[s.key] = nil
            return
          }
          let delay = [0.5, 1.5, 3.0][s.retries] + Double.random(in: 0...0.08)
          s.retries += 1
          let generation = s.generation
          let job = DispatchWorkItem { [weak self, weak s] in
            guard let self, let s, self.valid(s, generation) else { return }
            s.retry = nil
            self.sync()
          }
          s.retry = job
          DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: job)
        } else {
          self.sessions[s.key] = nil
          self.owner.layoutChanged()
        }
      }
    }
    if let stream { stream.stopCapture(completionHandler: finish) } else { finish(nil) }
  }
}

extension CaptureHub {
  // Explicit selection only. No replacement is inferred from names or recycled PIDs.
  @MainActor func relink(_ anchor: Card, _ id: UInt32, _ pid: Int32, _ pick: CGRect) async {
    guard let old = anchor.sourceID, let app = NSRunningApplication(processIdentifier: pid),
      !denied, !suspended else { return }
    let permission = epoch
    let batch = owner.cards.filter { $0.sourceID == old && ($0.stopped || $0 === anchor) }
    let revisions = batch.map { $0.bindingRevision }
    do {
      let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
      guard let window = content.windows.first(where: {
        $0.windowID == id && $0.owningApplication?.processID == pid
      }), let rect = normalized(pick, in: window.frame), !app.isTerminated, permission == epoch else { return }
      let filter = SCContentFilter(desktopIndependentWindow: window)
      let config = SCStreamConfiguration()
      config.width = 480
      config.height = max(1, Int(480 * window.frame.height / window.frame.width))
      config.showsCursor = false
      config.capturesAudio = false
      let preview = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
      guard permission == epoch, !app.isTerminated, CGPreflightScreenCaptureAccess() else { return }
      let alert = NSAlert()
      alert.messageText = tr("重新关联")
      alert.addButton(withTitle: tr("保存"))
      alert.addButton(withTitle: tr("取消"))
      let stack = NSStackView()
      stack.orientation = .vertical
      stack.alignment = .leading
      let image = NSImageView()
      image.image = NSImage(cgImage: preview, size: .zero)
      image.imageScaling = .scaleProportionallyUpOrDown
      image.widthAnchor.constraint(equalToConstant: 320).isActive = true
      image.heightAnchor.constraint(equalToConstant: 150).isActive = true
      stack.addArrangedSubview(image)
      let checks = batch.map { c -> NSButton in
        let valid = c === anchor || BindingCheck(aspect: c.aspect, rect: c.region).fits(window.frame.size)
        let name = owner.library.groups.first { $0.id == c.group }?.name ?? tr("未分组镜像")
        let button = NSButton(checkboxWithTitle: name + " · " + c.title +
          (valid ? "" : " · " + tr("连接已断开 · 请重新框选")), target: nil, action: nil)
        button.isEnabled = valid
        button.state = valid && !c.frozen ? .on : .off
        stack.addArrangedSubview(button)
        return button
      }
      let watch = NSButton(checkboxWithTitle: tr("监控变化"), target: nil, action: nil)
      stack.addArrangedSubview(watch)
      stack.frame.size = stack.fittingSize
      let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 340, height: min(380, stack.frame.height)))
      scroll.documentView = stack
      scroll.hasVerticalScroller = true
      alert.accessoryView = scroll
      guard alert.runModal() == .alertFirstButtonReturn else { return }
      let current = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
      guard !app.isTerminated, permission == epoch, CGPreflightScreenCaptureAccess(),
        NSRunningApplication(processIdentifier: pid)?.isEqual(app) == true,
        current.windows.contains(where: {
          $0.windowID == id && $0.owningApplication?.processID == pid && $0.frame.size == window.frame.size
        }) else { return }
      let source = owner.cards.first {
        !$0.stopped && $0.source.isEqual(app) && $0.windowID == id
      }?.sourceID ?? UUID()
      for (i, c) in batch.enumerated() where checks[i].state == .on && checks[i].isEnabled {
        guard !c.closed, c.bindingRevision == revisions[i], c.sourceID == old else { continue }
        c.bindingRevision += 1
        c.source = app
        c.sourceID = source
        c.windowID = id
        c.aspect = window.frame.width / window.frame.height
        if c === anchor { c.region = rect }
        c.stopped = false
        c.paused = true
        c.notification = false
        c.watcher = watch.state == .on && !c.frozen ? Watch(base: nil) : nil
        if !c.frozen { c.last = nil; c.image.image = nil }
        c.buttons[0].isEnabled = c.frozen
        c.buttons[1].title = c.watcher == nil ? tr("监控") : tr("取消")
        c.layoutMirror()
      }
      owner.applyLayout()
    } catch { owner.notice(tr("窗口已移动或不可用，请重新框选。")) }
  }
}

extension CaptureHub {
  private func cached() -> [Card] {
    owner.cards.filter { $0.cached && !$0.frozen && !$0.closed }.sorted { $0.frameTime < $1.frameTime }
  }

  private func trim(_ severe: Bool = false) {
    let entries = cached()
    var used = entries.reduce(0) { $0 + $1.cacheBytes }
    for card in entries where severe || used > CachePolicy.soft {
      used -= card.cacheBytes
      card.last = nil
      card.cached = false
    }
  }

  private func store(_ c: Card, small: Bool = false) {
    guard let frame = c.last, !c.frozen, !c.masked else { return }
    let binding = c.bindingRevision
    c.image.image = nil
    c.last = nil
    c.cached = false
    let limit = CachePolicy.limit(age: now - c.frameTime, pressure: small)
    let scale = min(1, Double(limit) / Double(max(frame.width, frame.height)))
    let w = max(1, Int(Double(frame.width) * scale)), h = max(1, Int(Double(frame.height) * scale))
    let stride = ((w * 4 + 63) / 64) * 64
    let cost = stride * h
    let used = cached().reduce(reserved) { $0 + $1.cacheBytes }
    guard CachePolicy.fits(cost, used: used) else { return }
    reserved += cost
    let epoch = self.epoch
    let serial = c.frameTime
    cacheQueue.async { [weak self, weak c] in
      let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: stride,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      ctx?.draw(frame, in: CGRect(x: 0, y: 0, width: w, height: h))
      let copy = ctx?.makeImage()
      DispatchQueue.main.async {
        guard let self else { return }
        self.reserved -= cost
        guard let c, let copy, !c.closed, !c.frozen, !c.masked, !c.stopped,
          epoch == self.epoch, c.bindingRevision == binding, c.frameTime == serial,
          self.owner.demands.active[c.mirrorID] == nil else { return }
        c.last = copy
        c.cached = true
        self.trim()
        if limit == 1280 && max(w, h) > 640 {
          DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self, weak c] in
            guard let c, c.cached, c.frameTime == serial else { return }
            self?.store(c, small: true)
          }
        }
      }
    }
  }

  private func sleep(_ s: Session) {
    guard s.grace.deadline == nil else { return }
    s.grace.leave(at: now)
    let due = s.grace.deadline
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak s] in
      guard let self, let s, s.grace.deadline == due, s.consumers.isEmpty else { return }
      self.stop(s)
    }
  }

  private func recover(_ c: Card) {
    c.cached = false
    c.recovering = true
    c.waitStage = 0
    c.buttons[1].isEnabled = false
    if c.last == nil { c.image.image = c.source.icon }
    c.layoutMirror()
    let id = c.recoveryID
    for (delay, stage) in [(0.15, 1), (1.5, 2)] {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak c] in
        guard let c, c.recovering, c.recoveryID == id, !c.closed else { return }
        c.waitStage = stage
        c.layoutMirror()
      }
    }
  }
}

// The stream queue snapshots immutable consumer identities before any crop.
// Each lane has one render in flight, including delivery to the main queue.
private final class FrameLane {
  let token: Subscription
  let rect: CGRect
  let fps: Int
  let deliver: (CGImage?) -> Void
  private let lock = NSLock()
  private var clock = FrameClock()
  private var queued = [CIImage]()
  private var busy = false
  private var cancelled = false
  private var gap = false

  init(_ token: Subscription, rect: CGRect, fps: Int, deliver: @escaping (CGImage?) -> Void) {
    self.token = token
    self.rect = rect
    self.fps = fps
    self.deliver = deliver
  }
  func cancel() { lock.withLock { cancelled = true; queued.removeAll() } }

  func push(_ image: CIImage, time: Double, renderer: CIContext) {
    let start = lock.withLock { () -> Bool in
      guard !cancelled, token.demand.watch || clock.accept(time, fps: fps) else { return false }
      if queued.count >= (token.demand.watch ? 3 : 1) {
        gap = token.demand.watch
        queued.removeAll()
      }
      queued.append(image)
      guard !busy else { return false }
      busy = true
      return true
    }
    if start { render(renderer) }
  }

  private func render(_ renderer: CIContext) {
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      guard let self else { return }
      let frame = self.lock.withLock { () -> CIImage? in
        guard !self.cancelled, !self.queued.isEmpty else { self.busy = false; return nil }
        return self.queued.removeFirst()
      }
      guard let frame else { return }
      let crop = cropBox(self.rect, width: frame.extent.width, height: frame.extent.height)
        .intersection(frame.extent)
      let result = crop.isEmpty ? nil : renderer.createCGImage(frame, from: crop)
      DispatchQueue.main.async {
        let lost = self.lock.withLock { () -> Bool in
          defer { self.gap = false }
          return self.gap
        }
        guard !self.lock.withLock({ self.cancelled }) else { return }
        if lost { self.deliver(nil) } else { self.deliver(result) }
        self.render(renderer)
      }
    }
  }
}

private final class FrameRouter {
  private let lock = NSLock()
  private var lanes = [UUID: FrameLane]()
  private var latest: CIImage?
  private let renderer = CIContext(options: [.cacheIntermediates: false])
  func replace(_ next: [UUID: FrameLane]) {
    lock.withLock {
      for (id, lane) in lanes where next[id] !== lane { lane.cancel() }
      if let latest {
        for (id, lane) in next where lanes[id] == nil {
          lane.push(latest, time: ProcessInfo.processInfo.systemUptime, renderer: renderer)
        }
      }
      lanes = next
      if next.isEmpty { latest = nil }
    }
  }
  func push(_ image: CIImage) {
    let time = ProcessInfo.processInfo.systemUptime
    lock.withLock {
      guard !lanes.isEmpty else { return }
      latest = image
      for lane in lanes.values { lane.push(image, time: time, renderer: renderer) }
    }
  }
}

extension CaptureHub {
  private func route(_ s: Session) {
    let g = s.generation
    var next = [UUID: FrameLane]()
    for c in members(s) {
      let id = c.mirrorID
      guard let token = s.consumers[id] else { continue }
      let fps = token.demand.watch || token.demand.visible ? 12 : 4
      if let old = s.lanes[id], old.token == token && old.fps == fps {
        next[id] = old
        continue
      }
      next[id] = FrameLane(token, rect: c.region, fps: fps) { [weak self, weak s, weak c] image in
        guard let self, let s, let c, self.valid(s, g), s.consumers[id] == token,
          c.bindingRevision == token.demand.binding, !c.source.isTerminated,
          !c.closed, !c.masked, !c.frozen, !c.stopped else { return }
        guard let image else { c.interrupt(.suspended); return }
        if s.starting {
          s.starting = false
          self.queue.finish(s.key)
          self.drain()
        }
        s.retries = 0
        c.accept(image)
      }
    }
    s.lanes = next
    s.router.replace(next)
    adjust(s)
  }

  private func adjust(_ s: Session) {
    guard let stream = s.stream, let config = s.config, !s.stopping, !s.updating else { return }
    let fps = s.lanes.values.map { $0.fps }.max() ?? 0
    guard fps > 0, fps != s.rate else { s.lowerAt = nil; return }
    if fps < s.rate {
      if s.lowerAt == nil {
        s.lowerAt = now + 0.5
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak s] in
          if let s { self?.adjust(s) }
        }
        return
      }
      guard now >= (s.lowerAt ?? 0) else { return }
    }
    s.lowerAt = nil
    s.updating = true
    let generation = s.generation
    Task { @MainActor in
      config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
      do {
        try await stream.updateConfiguration(config)
        guard self.valid(s, generation) else { return }
        s.updating = false
        s.rate = fps
        self.adjust(s)
      } catch { self.failure(s, generation) }
    }
  }
}
