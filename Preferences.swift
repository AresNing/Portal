import SwiftUI
import Carbon.HIToolbox

struct PortalShortcut: Codable, Equatable {
  func matches(_ event: NSEvent) -> Bool {
    guard let i = Self.keys.firstIndex(of: letter) else { return false }
    let flags = event.modifierFlags.intersection([.control, .option, .command, .shift])
    return flags == menuModifiers && UInt32(event.keyCode) == Self.codes[i]
  }
  var letter: String
  var modifiers = UInt32(controlKey | optionKey)
  static let defaults = [Self(letter: "P"), Self(letter: "A"), Self(letter: ",")]
  static var actions: [String] { [tr("新建局部镜像"), tr("全部镜像"), tr("打开设置")] }
  static let keys = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789,").map(String.init)
  static let codes: [UInt32] = [
    0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6,
    29,18,19,20,21,23,22,26,28,25,UInt32(kVK_ANSI_Comma)
  ]
  static let flags: [(UInt32, String, String)] = [
    (UInt32(controlKey),"⌃","Control"), (UInt32(optionKey),"⌥","Option"),
    (UInt32(shiftKey),"⇧","Shift"), (UInt32(cmdKey),"⌘","Command")
  ]
  var menuModifiers: NSEvent.ModifierFlags {
    var result: NSEvent.ModifierFlags = []
    if modifiers & UInt32(controlKey) != 0 { result.insert(.control) }
    if modifiers & UInt32(optionKey) != 0 { result.insert(.option) }
    if modifiers & UInt32(shiftKey) != 0 { result.insert(.shift) }
    if modifiers & UInt32(cmdKey) != 0 { result.insert(.command) }
    return result
  }
  var label: String {
    Self.flags.filter { modifiers & $0.0 != 0 }.map { $0.1 }.joined() + letter
  }
  static func valid(_ pair: [Self]) -> Bool {
    pair.count == actions.count && Set(pair.map(\.label)).count == pair.count && pair.allSatisfy {
      keys.contains($0.letter) && $0.label != "⌘," && $0.label != "⌘Q" && $0.modifiers & UInt32(cmdKey | controlKey | optionKey) != 0
    }
  }
  static func load(_ store: UserDefaults = .standard) -> [Self] {
    guard let data = store.data(forKey: "shortcuts"),
      var pair = try? JSONDecoder().decode([Self].self, from: data)
    else { return defaults }
    if pair.count == 2 { pair.append(defaults[2]) }
    return valid(pair) ? pair : defaults
  }
  func register(_ id: UInt32) -> EventHotKeyRef? {
    guard let index = Self.keys.firstIndex(of: letter) else { return nil }
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(Self.codes[index], modifiers,
      EventHotKeyID(signature: 0x5052_544c, id: id), GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
    return status == noErr ? ref : nil
  }
}

extension Portal {
  func registerShortcuts() {
    for i in shortcuts.indices where hotKeys[i] == nil {
      hotKeys[i] = shortcuts[i].register(UInt32(i + 1))
    }
  }
  func unregisterShortcuts() {
    for i in hotKeys.indices {
      if let ref = hotKeys[i] { UnregisterEventHotKey(ref) }
      hotKeys[i] = nil
    }
  }
  func applyShortcuts(_ pair: [PortalShortcut], store: UserDefaults = .standard) -> Bool {
    guard PortalShortcut.valid(pair) else { return false }
    let previous = shortcuts
    unregisterShortcuts()
    shortcuts = pair
    registerShortcuts()
    defer { library.changed() }
    guard !hotKeys.contains(nil) else {
      unregisterShortcuts()
      shortcuts = previous
      registerShortcuts()
      return false
    }
    store.set(try? JSONEncoder().encode(pair), forKey: "shortcuts")
    return true
  }
}

enum SettingsPage: String, CaseIterable {
  case general = "通用", appearance = "外观", capsule = "胶囊", shortcuts = "键盘快捷键"
  var icon: String {
    switch self {
    case .appearance: return "paintpalette"
    case .general: return "house"
    case .capsule: return "capsule"
    case .shortcuts: return "keyboard"
    }
  }
  func matches(_ query: String) -> Bool {
    let terms: String
    switch self {
    case .appearance: terms = [tr("界面"), tr("语言"), "语言 語言 language idioma 言語 언어", AppLanguage.selected.name].joined(separator: " ")
    case .general: terms = tr("窗口 镜像 管理 胶囊 置顶 始终置于最前 版本")
    case .capsule: terms = tr("顶部胶囊 显示 隐藏 悬停 预览")
    case .shortcuts: terms = PortalShortcut.actions.joined(separator: " ") + tr(" 框选 重置 恢复默认")
    }
    return query.isEmpty || (tr(rawValue) + " " + terms).localizedCaseInsensitiveContains(query)
  }
}

struct PortalSettings: View {
  @ObservedObject var model: Library
  @State private var query = ""
  @State private var recording: Int?
  @State private var monitor: Any?
  @State private var error = ""
  private var page: SettingsPage { model.settings ?? .general }
  private var results: [SettingsPage] {
    SettingsPage.allCases.filter { $0.matches(query.trimmingCharacters(in: .whitespaces)) }
  }

  var body: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 6) {
        Button { model.settings = nil } label: {
          Label(tr("返回应用"), systemImage: "arrow.left").foregroundStyle(.secondary)
        }.padding(8)
        HStack {
          Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
          TextField(tr("搜索设置"), text: $query).textFieldStyle(.plain)
          if !query.isEmpty {
            Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
          }
        }.padding(8).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
          .padding(.bottom, 12)
        ForEach(results, id: \.self) { section in
          Button { model.settings = section } label: {
            HStack {
              Image(systemName: section.icon).frame(width: 18)
              Text(tr(section.rawValue))
              Spacer()
            }.padding(9).background(page == section ? Color.primary.opacity(0.09) : .clear,
              in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
          }
        }
        Spacer()
      }.frame(width: 166).padding(.top, 6)
      VStack(spacing: 0) {
        HStack {
          Text(tr("设置")).foregroundStyle(.secondary)
          Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
          Text(results.isEmpty ? tr("搜索结果") : tr(page.rawValue))
          Spacer()
          Button { model.settings = nil } label: { Image(systemName: "xmark").padding(4) }
            .accessibilityLabel(tr("关闭设置"))
        }.padding(.horizontal, 16).frame(height: 44)
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if results.isEmpty {
              ContentUnavailableView(tr("无搜索结果"), systemImage: "magnifyingglass")
            } else {
              Text(tr(page.rawValue)).font(.system(size: 22, weight: .bold)).padding(.bottom, 8)
              switch page {
              case .appearance:
                Text(tr("界面")).font(.headline)
                card {
                  HStack {
                    Text(tr("语言")).fontWeight(.medium)
                    Spacer()
                    LanguagePicker(model: model) { query = "" }
                  }.padding(.vertical, 14)
                }
              case .general:
                Text(tr("窗口")).font(.headline)
                card {
                  setting(tr("镜像窗口始终置于最前"), tr("让镜像画面保持在其他普通窗口上方。"), $model.mirrorPinned)
                  Divider()
                  setting(tr("管理窗口和胶囊置顶"), tr("单独控制管理窗口、胶囊和同屏工具条。"), $model.pinned)
                }
                Text(tr("关于")).font(.headline).padding(.top, 8)
                card {
                  HStack {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 26, height: 26)
                    Text("Portal").fontWeight(.medium)
                    Spacer()
                    Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                      .foregroundStyle(.secondary)
                  }.padding(.vertical, 14)
                }
              case .capsule:
                Text(tr("桌面")).font(.headline)
                card {
                  setting(tr("显示顶部胶囊"), tr("悬停查看最近创建的镜像或标签组。"), $model.showTopCapsule)
                }
                Text(tr("隐藏后仍可使用菜单栏和快捷键。已收纳的镜像和标签组不受影响。"))
                  .foregroundStyle(.secondary)
              case .shortcuts:
                shortcutList
              }
            }
          }.frame(maxWidth: 660, alignment: .leading).padding(24).frame(maxWidth: .infinity)
        }.id(page)
      }.background(.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.09)))
    }.buttonStyle(.plain).padding(12)
      .onChange(of: query) { _, _ in
        stop()
        if !results.contains(page), let first = results.first { model.settings = first }
      }
      .onChange(of: page) { _, _ in stop(); error = "" }
      .onDisappear { stop() }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
        if (note.object as? NSWindow) === model.manager { stop() }
      }
      .onExitCommand {
        if recording != nil { stop() }
        else if !query.isEmpty { query = "" }
        else { model.settings = nil }
      }
  }

  func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    VStack(spacing: 0) { content() }.padding(.horizontal, 16)
      .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 13))
      .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.08)))
  }
  func setting(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
    HStack {
      VStack(alignment: .leading, spacing: 5) {
        Text(title).fontWeight(.medium)
        Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Spacer()
      Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch)
    }.padding(.vertical, 16)
  }
  var shortcutList: some View {
    Group {
      HStack {
        Text(tr("全局快捷键")).font(.headline)
        Spacer()
        Button(tr("恢复默认")) { save(PortalShortcut.defaults) }.buttonStyle(.bordered)
      }
      card {
        ForEach(PortalShortcut.actions.indices, id: \.self) { i in
          if i > 0 { Divider() }
          HStack {
            Text(PortalShortcut.actions[i]).fontWeight(.medium)
            if model.owner.hotKeys[i] == nil { Text(tr("未注册")).foregroundStyle(.orange).font(.caption) }
            Spacer()
            Button { record(i) } label: {
              HStack(spacing: 4) {
                if recording == i { Text(tr("请按组合键…")).foregroundStyle(Color.accentColor) }
                else {
                  ForEach(Array(model.owner.shortcuts[i].label), id: \.self) { key in
                    Text(String(key)).font(.system(size: 14, weight: .medium))
                      .frame(minWidth: 24, minHeight: 24)
                      .background(.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 6))
                      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.12)))
                  }
                }
              }.frame(minHeight: 28).contentShape(Rectangle())
            }.accessibilityLabel(tr("修改") + PortalShortcut.actions[i])
             .accessibilityValue(model.owner.shortcuts[i].label)
          }.padding(.vertical, 12)
        }
      }
      Text(tr("点击按键后直接按下新组合，立即生效。支持修饰键搭配字母、数字或逗号，按 Esc 取消。"))
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if !error.isEmpty { Text(error).foregroundStyle(.red) }
      Text(tr("应用内快捷键")).font(.headline).padding(.top, 6)
      card {
        HStack { Text(tr("打开设置")); Spacer(); Text("⌘ ,").foregroundStyle(.secondary) }
          .padding(.vertical, 14)
      }
    }
  }
  func stop() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    recording = nil
    model.owner.recordingShortcut = nil
  }
  func record(_ i: Int) {
    let wasRecording = recording == i
    stop()
    guard !wasRecording else { return }
    error = ""
    recording = i
    let accept: (PortalShortcut) -> Void = { shortcut in
      var next = model.owner.shortcuts
      next[i] = shortcut
      save(next)
    }
    model.owner.recordingShortcut = accept
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      guard event.window === model.manager else { return event }
      if event.keyCode == 53 { stop(); return nil }
      guard let index = PortalShortcut.codes.firstIndex(of: UInt32(event.keyCode)) else {
        error = tr("请选择字母、数字或逗号。"); return nil
      }
      var flags: UInt32 = 0
      if event.modifierFlags.contains(.command) { flags |= UInt32(cmdKey) }
      if event.modifierFlags.contains(.option) { flags |= UInt32(optionKey) }
      if event.modifierFlags.contains(.control) { flags |= UInt32(controlKey) }
      if event.modifierFlags.contains(.shift) { flags |= UInt32(shiftKey) }
      accept(PortalShortcut(letter: PortalShortcut.keys[index], modifiers: flags))
      return nil
    }
  }
  func save(_ next: [PortalShortcut]) {
    stop()
    if Set(next.map(\.label)).count != next.count { error = tr("该组合已分配给其他操作。"); return }
    guard PortalShortcut.valid(next) else {
      error = tr("请搭配 ⌃、⌥ 或 ⌘ 使用。⌘, 和 ⌘Q 保留给应用本身。"); return
    }
    error = model.owner.applyShortcuts(next) ? "" : tr("快捷键注册失败，可能已被占用。已保留原设置。")
  }
}

private struct LanguagePicker: View {
  @ObservedObject var model: Library
  let onSelect: () -> Void
  @State private var open = false
  @State private var search = ""
  @FocusState private var focused: Bool

  var body: some View {
    Button {
      search = ""
      open = true
    } label: {
      HStack {
        Text(model.language.name)
        Spacer()
        Image(systemName: "chevron.up.chevron.down").font(.caption)
      }.padding(.horizontal, 10).frame(width: 180, height: 28)
        .background(.background, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.12)))
    }.accessibilityLabel(tr("语言")).accessibilityValue(model.language.name)
      .popover(isPresented: $open, arrowEdge: .bottom) {
        VStack(spacing: 3) {
          HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(tr("搜索语言…"), text: $search).textFieldStyle(.plain).focused($focused)
              .onSubmit { if let first = matches.first { choose(first) } }
          }.padding(8)
          Divider()
          if matches.isEmpty { Text(tr("无搜索结果")).foregroundStyle(.secondary).padding() }
          ForEach(matches, id: \.self) { option in
            Button { choose(option) } label: {
              HStack {
                Text(option.name)
                Spacer()
                if option == model.language { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
              }.padding(7).contentShape(Rectangle())
                .background(option == model.language ? Color.accentColor.opacity(0.1) : .clear,
                  in: RoundedRectangle(cornerRadius: 6))
            }.buttonStyle(.plain)
          }
        }.padding(8).frame(width: 220).onAppear { focused = true }
          .onExitCommand { open = false }
      }
  }

  private var matches: [AppLanguage] {
    AppLanguage.allCases.filter { $0.matches(search.trimmingCharacters(in: .whitespaces)) }
  }

  private func choose(_ option: AppLanguage) {
    open = false
    onSelect()
    model.language = option
  }
}
