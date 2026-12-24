import AppKit
import ScreenCaptureKit

// All ownership transitions run on the main queue. Async completions must still own their slot.
final class CaptureHub: NSObject {
  final class Session {
    let key: UUID
    let id = UUID()
    let source: UUID
    var generation = 0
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
    var desired = [UUID: [UUID: Subscription]]()
    if !suspended && !denied {
      for (id, sub) in owner.demands.active {
        desired[id, default: [:]][id] = sub
      }
    }
    for s in Array(sessions.values) {
      if desired[s.key]?.values.first?.demand.source != s.source {
        s.consumers = [:]
        stop(s)
      }
    }
    for (key, subs) in desired {
      guard let source = subs.values.first?.demand.source else { continue }
      let s = sessions[key] ?? Session(key, source)
      guard !s.stopping && s.source == source else { continue }
      sessions[key] = s
      s.consumers = subs
      if s.stream == nil && !s.starting && s.retry == nil { begin(s) }
    }
  }

  private func valid(_ s: Session, _ generation: Int) -> Bool {
    sessions[s.key] === s && !s.stopping && s.generation == generation && !denied && !suspended
  }

  private func begin(_ s: Session) {
    guard let c = members(s).first else { return }
    s.starting = true
    s.generation += 1
    let g = s.generation
    let app = c.source, window = c.windowID
    Task { @MainActor in
      do {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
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
        config.minimumFrameInterval = CMTime(value: 1, timescale: 12)
        let out = Frames(c.region)
        let stream = SCStream(filter: filter, configuration: config, delegate: out)
        s.stream = stream
        s.output = out
        c.output = out
        c.stream = stream
        out.receive = { [weak self, weak s] image in
          guard let self, let s, self.valid(s, g), !app.isTerminated else { return }
          s.starting = false
          s.retries = 0
          c.accept(image)
        }
        out.state = { [weak self, weak s] state in
          guard let self, let s, self.valid(s, g) else { return }
          if state == .stopped { self.failure(s, g) }
          else { self.members(s).forEach { $0.interrupt(state) } }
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
    s.stopping = true
    s.generation += 1
    s.retry?.cancel()
    s.retry = nil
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
        s.stream = nil
        s.output = nil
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
