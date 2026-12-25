import Foundation

enum AppLanguage: String, CaseIterable {
  case system, simplified = "zh-Hans", traditional = "zh-Hant", hongKong = "zh-Hant-HK"
  case english = "en", japanese = "ja", korean = "ko", spanish = "es"

  static var selected = AppLanguage(rawValue: UserDefaults.standard.string(forKey: "interfaceLanguage") ?? "") ?? .system
  static let systemLanguage = resolve(Locale.preferredLanguages)

  static func resolve(_ preferences: [String]) -> AppLanguage {
    for identifier in preferences {
      let language = Locale.Language(identifier: identifier)
      switch language.languageCode?.identifier {
      case "zh":
        guard language.script?.identifier == "Hant" else { return .simplified }
        return language.region?.identifier == "HK" ? .hongKong : .traditional
      case "en": return .english
      case "ja": return .japanese
      case "ko": return .korean
      case "es": return .spanish
      default: continue
      }
    }
    return .english
  }

  var name: String {
    switch self {
    case .system: return tr("系统")
    case .simplified: return "中文（简体）"
    case .traditional: return "繁體中文（台灣）"
    case .hongKong: return "繁體中文（香港）"
    case .english: return "English"
    case .japanese: return "日本語"
    case .korean: return "한국어"
    case .spanish: return "Español"
    }
  }

  func matches(_ query: String) -> Bool {
    let locale = Locale(identifier: Self.selected == .system ? Self.systemLanguage.rawValue : Self.selected.rawValue)
    let local = locale.localizedString(forIdentifier: rawValue) ?? ""
    return query.isEmpty || "\(name) \(local) \(rawValue)".localizedStandardContains(query)
  }

  func translation(_ key: String) -> String {
    guard let values = translations[key] else {
      assertionFailure("Missing translation: \(key)")
      return key
    }
    switch self {
    case .system: return Self.systemLanguage.translation(key)
    case .simplified: return key
    case .traditional: return values[0]
    case .hongKong: return hongKongOverrides[key] ?? values[0]
    case .english: return values[1]
    case .japanese: return values[2]
    case .korean: return values[3]
    case .spanish: return values[4]
    }
  }

  static func test() {
    precondition(resolve(["zh-HK"]) == .hongKong && resolve(["zh-Hant-HK"]) == .hongKong)
    precondition(resolve(["zh-Hans-HK"]) == .simplified && resolve(["zh-TW"]) == .traditional)
    precondition(resolve(["zh-Hant"]) == .traditional && AppLanguage(rawValue: "zh-Hant") == .traditional)
    precondition(hongKong.matches("香港") && hongKong.translation("键盘快捷键") == "鍵盤快捷鍵")
    precondition(hongKongOverrides.keys.allSatisfy { translations[$0] != nil })
    precondition(resolve(["zh-CN"]) == .simplified && resolve(["zh-Hans-TW"]) == .simplified)
    precondition(resolve(["fr", "es-MX"]) == .spanish && resolve(["fr"]) == .english)
    precondition(resolve(["ja-JP"]) == .japanese && resolve(["ko-KR"]) == .korean)
    for (key, row) in translations {
      let hk = hongKong.translation(key)
      precondition(!hk.isEmpty && hk.components(separatedBy: "%@").count == key.components(separatedBy: "%@").count)
      precondition(row.count == 5 && row.allSatisfy { !$0.isEmpty && $0.components(separatedBy: "%@").count == key.components(separatedBy: "%@").count })
    }
    print("PASS language resolution and \(translations.count) translation rows")
  }
}

func tr(_ key: String, _ value: Any? = nil) -> String {
  let text = AppLanguage.selected.translation(key)
  guard let value else { return text }
  return text.replacingOccurrences(of: "%@", with: String(describing: value))
}

// Shared Traditional Chinese strings stay in the main table.
private let hongKongOverrides: [String: String] = [
  "键盘快捷键": "鍵盤快捷鍵",
  " 框选 重置 恢复默认": " 框選 重設 還原預設值",
  "返回应用": "返回App",
  "悬停查看最近创建的镜像或标签组。": "將指標移到上方，預覽最近建立的鏡像或群組。",
  "隐藏后仍可使用菜单栏和快捷键。已收纳的镜像和标签组不受影响。": "隱藏後仍可使用選單列和快捷鍵。已收起的鏡像和群組不受影響。",
  "全局快捷键": "全域快捷鍵",
  "恢复默认": "還原預設值",
  "点击按键后直接按下新组合，立即生效。支持修饰键搭配字母、数字或逗号，按 Esc 取消。": "按一下按鍵後輸入新組合，立即生效。請使用修飾鍵搭配字母、數字或逗號。按 Esc 取消。",
  "应用内快捷键": "App內快捷鍵",
  "请搭配 ⌃、⌥ 或 ⌘ 使用。⌘, 和 ⌘Q 保留给应用本身。": "請搭配 ⌃、⌥ 或 ⌘。⌘, 和 ⌘Q 為App保留。",
  "快捷键注册失败，可能已被占用。已保留原设置。": "快捷鍵註冊失敗，可能已被使用。已保留原設定。",
  "视频会议": "視像會議",
  "软件编译": "軟件編譯",
  "周会   /   正在共享屏幕": "周會 / 正在共享屏幕",
  "下一步计划": "下一步計劃",
  "每周活跃用户": "每周活躍用戶",
  "删除后将停止捕获，无法撤销。不会关闭来源窗口。": "刪除後會停止擷取，無法還原。來源視窗不會關閉。",
  "全部收起": "全部收起",
  "拖选窗口区域，拖动边角调整大小   ·   回车创建   ·   Esc 取消": "拖移選取範圍，拖動邊角調整大小 · Return 建立 · Esc 取消",
  "监控中": "監察中",
  "画面已变化": "畫面已更改",
  "监控变化": "監察變化",
  "停止监控": "停止監察",
  "收纳": "收起",
  "查看收纳的 %@ 个镜像": "查看收起的 %@ 個鏡像",
  "收起": "收起",
  "监控": "監察",
  "Ⅱ   已冻结 · 监控已取消": "Ⅱ   已凍結 · 監察已取消",
  "◉   监控中 · 画面明显变化时提醒": "◉   監察中 · 畫面明顯變化時提醒",
  "Ⅱ   来源暂停更新 · 监控已取消": "Ⅱ   來源暫停更新 · 監察已取消",
  "画面已变化 · 点击监控重新启用": "畫面已更改 · 點按監察重新啟用",
  "退出 Portal": "退出 Portal",
  "复制": "複製",
  "（快捷键不可用）": "（快捷鍵無法使用）",
  "请在系统设置的「隐私与安全性 → 屏幕与系统音频录制」中允许 Portal，然后退出并重新打开。": "請在系統設定的「私隱與保安 → 屏幕與系統音訊錄製」中允許 Portal，然後退出並重新開啟。",
]

// Simplified Chinese key → Traditional Chinese, English, Japanese, Korean, Spanish.
private let translations: [String: [String]] = [
  "已跳过 %@": ["已略過 %@", "Skipped %@", "スキップ済み %@", "건너뜀 %@", "Se omitió %@"],
  "仅当前镜像": ["僅目前鏡像", "Only this mirror", "このミラーのみ", "이 미러만", "Solo este espejo"],
  "重试": ["重試", "Retry", "再試行", "다시 시도", "Reintentar"],
  "重新关联": ["重新關聯", "Relink", "再関連付け", "다시 연결", "Volver a vincular"],
  "外观": ["外觀", "Appearance", "外観", "모양", "Apariencia"],
  "界面": ["介面", "Interface", "インターフェイス", "인터페이스", "Interfaz"],
  "语言": ["語言", "Language", "言語", "언어", "Idioma"],
  "系统": ["系統", "System", "システム", "시스템", "Sistema"],
  "搜索语言…": ["搜尋語言…", "Search languages…", "言語を検索…", "언어 검색…", "Buscar idioma…"],
  "无搜索结果": ["找不到結果", "No results", "該当なし", "결과 없음", "Sin resultados"],
  "通用": ["一般", "General", "一般", "일반", "General"],
  "胶囊": ["膠囊", "Capsule", "カプセル", "캡슐", "Cápsula"],
  "键盘快捷键": ["鍵盤快速鍵", "Keyboard shortcuts", "キーボードショートカット", "키보드 단축키", "Atajos de teclado"],
  "新建局部镜像": ["新增局部鏡像", "Mirror a region", "範囲をミラーリング", "영역 미러 만들기", "Duplicar una zona"],
  "全部镜像": ["全部鏡像", "All mirrors", "すべてのミラー", "모든 미러", "Todos los espejos"],
  "打开设置": ["開啟設定", "Open settings", "設定を開く", "설정 열기", "Abrir ajustes"],
  "窗口 镜像 管理 胶囊 置顶 始终置于最前 版本": ["視窗 鏡像 管理 膠囊 置頂 永遠在最上層 版本", "Window mirror manager capsule always on top version", "ウインドウ ミラー 管理 カプセル 最前面 バージョン", "창 미러 관리 캡슐 항상 위 버전", "Ventana espejo gestión cápsula siempre encima versión"],
  "顶部胶囊 显示 隐藏 悬停 预览": ["頂部膠囊 顯示 隱藏 暫留 預覽", "Top capsule show hide hover preview", "上部 カプセル 表示 非表示 プレビュー", "상단 캡슐 표시 숨기기 미리보기", "Cápsula superior mostrar ocultar vista previa"],
  " 框选 重置 恢复默认": [" 框選 重設 回復預設值", " Select region reset restore defaults", " 範囲選択 リセット デフォルト", " 영역 선택 재설정 기본값", " Seleccionar zona restablecer valores"],
  "返回应用": ["返回應用程式", "Back to app", "アプリに戻る", "앱으로 돌아가기", "Volver a la app"],
  "搜索设置": ["搜尋設定", "Search settings", "設定を検索", "설정 검색", "Buscar ajustes"],
  "设置": ["設定", "Settings", "設定", "설정", "Ajustes"],
  "搜索结果": ["搜尋結果", "Search results", "検索結果", "검색 결과", "Resultados"],
  "关闭设置": ["關閉設定", "Close settings", "設定を閉じる", "설정 닫기", "Cerrar ajustes"],
  "窗口": ["視窗", "Window", "ウインドウ", "창", "Ventana"],
  "镜像窗口始终置于最前": ["鏡像視窗永遠在最上層", "Keep mirrors on top", "ミラーを常に手前に表示", "미러 창을 항상 위에 표시", "Mantener espejos al frente"],
  "让镜像画面保持在其他普通窗口上方。": ["讓鏡像保持在其他一般視窗上方。", "Show mirrors above other standard windows.", "通常のウインドウより手前に表示します。", "일반 창보다 미러를 앞에 표시합니다.", "Muestra los espejos sobre las demás ventanas normales."],
  "管理窗口和胶囊置顶": ["管理視窗和膠囊置頂", "Keep manager and capsules on top", "管理画面とカプセルを手前に表示", "관리 창과 캡슐을 항상 위에 표시", "Mantener el gestor y las cápsulas al frente"],
  "单独控制管理窗口、胶囊和同屏工具条。": ["個別控制管理視窗、膠囊和並排工具列。", "Separately control the manager, capsules and tiled view toolbar.", "管理画面、カプセル、並べて表示用のツールバーを個別に制御します。", "관리 창, 캡슐, 타일 보기 도구 막대를 따로 제어합니다.", "Controla por separado el gestor, las cápsulas y la barra de mosaico."],
  "关于": ["關於", "About", "このアプリについて", "정보", "Acerca de"],
  "桌面": ["桌面", "Desktop", "デスクトップ", "데스크탑", "Escritorio"],
  "显示顶部胶囊": ["顯示頂部膠囊", "Show top capsule", "上部のカプセルを表示", "상단 캡슐 표시", "Mostrar cápsula superior"],
  "悬停查看最近创建的镜像或标签组。": ["將游標移到上方，預覽最近建立的鏡像或群組。", "Hover to preview the latest mirror or group.", "ポインタを合わせて最新のミラーやグループをプレビューします。", "포인터를 올려 최근 미러나 그룹을 미리 봅니다.", "Pasa el cursor para ver el último espejo o grupo."],
  "隐藏后仍可使用菜单栏和快捷键。已收纳的镜像和标签组不受影响。": ["隱藏後仍可使用選單列和快速鍵。已收合的鏡像和群組不受影響。", "The menu bar and shortcuts still work when hidden. Collapsed mirrors and groups are unaffected.", "非表示でもメニューバーとショートカットは使えます。折りたたんだミラーやグループには影響しません。", "숨겨도 메뉴 막대와 단축키는 작동합니다. 접힌 미러와 그룹에는 영향이 없습니다.", "Al ocultarla, el menú y los atajos siguen disponibles. Los espejos y grupos contraídos no cambian."],
  "全局快捷键": ["全域快速鍵", "Global shortcuts", "グローバルショートカット", "전역 단축키", "Atajos globales"],
  "恢复默认": ["回復預設值", "Restore defaults", "初期設定に戻す", "기본값 복원", "Restablecer"],
  "未注册": ["未註冊", "Unavailable", "未登録", "미등록", "No registrado"],
  "请按组合键…": ["請按組合鍵…", "Press keys…", "キーを押す…", "키 입력…", "Pulsa teclas…"],
  "修改": ["修改", "Change ", "変更 ", "변경 ", "Cambiar "],
  "点击按键后直接按下新组合，立即生效。支持修饰键搭配字母、数字或逗号，按 Esc 取消。": ["點按按鍵後輸入新組合，立即生效。請使用修飾鍵搭配字母、數字或逗號。按 Esc 取消。", "Click a shortcut and press a new combination to apply it immediately. Use a modifier with a letter, digit or comma. Esc cancels.", "クリックして新しいキーの組み合わせを押すとすぐに適用されます。修飾キーと英字、数字またはコンマを使います。Esc でキャンセル。", "단축키를 클릭하고 새 조합을 누르면 바로 적용됩니다. 보조 키와 영문자, 숫자 또는 쉼표를 사용하세요. Esc로 취소합니다.", "Haz clic en un atajo y pulsa la nueva combinación para aplicarla. Usa un modificador con una letra, un número o una coma. Esc cancela."],
  "应用内快捷键": ["應用程式內快速鍵", "In-app shortcuts", "アプリ内ショートカット", "앱 단축키", "Atajos de la app"],
  "请选择字母、数字或逗号。": ["請選擇字母、數字或逗號。", "Choose a letter, digit or comma.", "英字、数字またはコンマを選んでください。", "영문자, 숫자 또는 쉼표를 선택하세요.", "Elige una letra, un número o una coma."],
  "该组合已分配给其他操作。": ["此組合已指派給其他操作。", "This shortcut is already assigned.", "この組み合わせは使用中です。", "이미 할당된 단축키입니다.", "Este atajo ya está asignado."],
  "请搭配 ⌃、⌥ 或 ⌘ 使用。⌘, 和 ⌘Q 保留给应用本身。": ["請搭配 ⌃、⌥ 或 ⌘。⌘, 和 ⌘Q 為應用程式保留。", "Use ⌃, ⌥ or ⌘. The app reserves ⌘, and ⌘Q.", "⌃、⌥ または ⌘ を使ってください。⌘, と ⌘Q は予約済みです。", "⌃, ⌥ 또는 ⌘를 사용하세요. ⌘, 및 ⌘Q는 앱 전용입니다.", "Usa ⌃, ⌥ o ⌘. La app reserva ⌘, y ⌘Q."],
  "快捷键注册失败，可能已被占用。已保留原设置。": ["快速鍵註冊失敗，可能已被使用。已保留原設定。", "Shortcut unavailable. It may be in use. Previous settings retained.", "登録できません。使用中の可能性があります。元の設定を保持しました。", "등록할 수 없습니다. 이미 사용 중일 수 있어 기존 설정을 유지했습니다.", "No se pudo registrar el atajo. Puede estar en uso. Se conservan los ajustes anteriores."],
  "演示镜像": ["示範鏡像", "Demo mirrors", "デモミラー", "데모 미러", "Espejos de ejemplo"],
  "视频会议": ["視訊會議", "Video meeting", "ビデオ会議", "화상 회의", "Videollamada"],
  "浏览器": ["瀏覽器", "Browser", "ブラウザ", "브라우저", "Navegador"],
  "软件编译": ["軟體編譯", "Build", "ビルド", "빌드", "Compilación"],
  " · 演示": [" · 示範", " · Demo", " · デモ", " · 데모", " · Demo"],
  "周会   /   正在共享屏幕": ["週會 / 正在共享螢幕", "Weekly meeting / Sharing screen", "週次会議 / 画面共有中", "주간 회의 / 화면 공유 중", "Reunión semanal / Compartiendo pantalla"],
  "航班动态   /   MU 5137": ["航班動態 / MU 5137", "Flight status / MU 5137", "運航状況 / MU 5137", "항공편 / MU 5137", "Vuelo / MU 5137"],
  "下一步计划": ["下一步計畫", "Next steps", "次のステップ", "다음 단계", "Próximos pasos"],
  "开始登机   ·   B12": ["開始登機 · B12", "Boarding · B12", "搭乗開始 · B12", "탑승 중 · B12", "Embarque · B12"],
  "每周活跃用户": ["每週活躍使用者", "Weekly active users", "週間アクティブユーザー", "주간 활성 사용자", "Usuarios activos semanales"],
  "上海虹桥   →   北京首都": ["上海虹橋 → 北京首都", "Shanghai Hongqiao → Beijing Capital", "上海虹橋 → 北京首都", "상하이 훙차오 → 베이징 서우두", "Shanghái Hongqiao → Pekín Capital"],
  "  查看镜像": ["  查看鏡像", "  View mirror", "  ミラーを表示", "  미러 보기", "  Ver espejo"],
  "保存": ["儲存", "Save", "保存", "저장", "Guardar"],
  "取消": ["取消", "Cancel", "キャンセル", "취소", "Cancelar"],
  "新建标签组": ["新增群組", "New group", "新規グループ", "새 그룹", "Nuevo grupo"],
  "重命名标签组": ["重新命名群組", "Rename group", "グループ名を変更", "그룹 이름 변경", "Renombrar grupo"],
  "已有同名标签组": ["已有同名群組", "Group name already in use", "同じ名前のグループがあります", "이미 사용 중인 그룹 이름입니다", "Ya existe un grupo con ese nombre"],
  "删除「%@」？": ["刪除「%@」？", "Delete “%@”?", "「%@」を削除しますか？", "‘%@’을(를) 삭제할까요?", "¿Eliminar «%@»?"],
  "删除标签组和组内全部 %@ 个镜像？": ["刪除群組及其中全部 %@ 個鏡像？", "Delete group and all its mirrors (%@)?", "グループとすべてのミラー（%@ 件）を削除しますか？", "그룹과 미러 %@개를 모두 삭제할까요?", "¿Eliminar el grupo y todos sus espejos (%@)?"],
  "删除已选的 %@ 个镜像？": ["刪除所選的 %@ 個鏡像？", "Delete selection (%@)?", "選択したミラー（%@ 件）を削除しますか？", "선택한 미러 %@개를 삭제할까요?", "¿Eliminar la selección (%@)?"],
  "其中 %@ 个不在当前列表中。": ["其中 %@ 個不在目前列表中。", "Hidden by current filters: %@. ", "現在のリストにない項目は %@ 件です。", "현재 목록에 없는 항목이 %@개 있습니다. ", "Fuera de la lista actual: %@. "],
  "删除后将停止捕获，无法撤销。不会关闭来源窗口。": ["刪除後會停止擷取，無法復原。來源視窗不會關閉。", "Deletion stops capture and cannot be undone. Source windows stay open.", "削除するとキャプチャが停止し、取り消せません。元のウインドウは閉じません。", "삭제하면 캡처가 중지되며 되돌릴 수 없습니다. 원본 창은 열려 있습니다.", "La eliminación detiene la captura y no se puede deshacer. Las ventanas originales seguirán abiertas."],
  "删除": ["刪除", "Delete", "削除", "삭제", "Eliminar"],
  "标签组": ["群組", "Groups", "グループ", "그룹", "Grupos"],
  "＋ 新建标签组": ["＋ 新增群組", "＋ New group", "＋ 新規グループ", "＋ 새 그룹", "＋ Nuevo grupo"],
  "隐藏后监控仍会继续。冻结可停止此镜像的监控。": ["隱藏後仍會監看。凍結可停止此鏡像的監看。", "Watching continues while hidden. Freeze this mirror to stop watching.", "非表示にしても監視は続きます。静止すると監視を停止します。", "숨겨도 모니터링은 계속됩니다. 정지하면 이 미러의 모니터링이 중단됩니다.", "La vigilancia continúa al ocultar el espejo. Congélalo para detenerla."],
  "改名": ["改名", "Rename", "名前を変更", "이름 변경", "Renombrar"],
  "删除组": ["刪除群組", "Delete group", "グループを削除", "그룹 삭제", "Eliminar grupo"],
  "标签组操作": ["群組操作", "Group actions", "グループ操作", "그룹 작업", "Acciones del grupo"],
  "整组同屏": ["整組並排", "Tile group", "グループを並べる", "그룹 타일 보기", "Ver grupo en mosaico"],
  "新建镜像": ["新增鏡像", "New mirror", "新規ミラー", "새 미러", "Nuevo espejo"],
  "已选 %@ 项": ["已選 %@ 項", "Selected: %@", "%@ 件選択中", "%@개 선택", "Selección: %@"],
  "取消选择": ["取消選取", "Clear", "選択解除", "선택 해제", "Desmarcar"],
  "删除所选": ["刪除所選", "Delete", "選択を削除", "선택 삭제", "Eliminar"],
  "移至分组": ["移至群組", "Move to", "移動先", "이동", "Mover a"],
  "未分组": ["未分組", "Ungrouped", "未分類", "그룹 없음", "Sin grupo"],
  "同屏查看": ["並排查看", "Tile", "並べる", "타일 보기", "Mosaico"],
  "搜索镜像": ["搜尋鏡像", "Search mirrors", "ミラーを検索", "미러 검색", "Buscar espejos"],
  "搜索镜像名称或来源": ["搜尋鏡像名稱或來源", "Search by mirror name or source", "ミラー名またはソースを検索", "미러 이름 또는 원본 검색", "Buscar por nombre u origen"],
  "清除搜索": ["清除搜尋", "Clear search", "検索をクリア", "검색 지우기", "Borrar búsqueda"],
  "＋ 新建": ["＋ 新增", "＋ New", "＋ 新規", "＋ 새로 만들기", "＋ Nuevo"],
  "全部": ["全部", "All", "すべて", "전체", "Todos"],
  "已选": ["已選", "Selected", "選択中", "선택됨", "Selección"],
  "取消全选": ["取消全選", "Deselect all", "すべて解除", "전체 해제", "Desmarcar todo"],
  "全选": ["全選", "Select all", "すべて選択", "전체 선택", "Seleccionar todo"],
  "暂无已选镜像": ["尚未選取鏡像", "No mirrors selected", "未選択です", "선택한 미러 없음", "Sin espejos seleccionados"],
  "没有匹配的镜像": ["找不到相符的鏡像", "No matching mirrors", "一致するミラーがありません", "일치하는 미러 없음", "Sin coincidencias"],
  "实时": ["即時", "Live", "ライブ", "실시간", "En vivo"],
  "重命名": ["重新命名", "Rename", "名前を変更", "이름 변경", "Renombrar"],
  "镜像名称": ["鏡像名稱", "Mirror name", "ミラー名", "미러 이름", "Nombre del espejo"],
  "选择": ["選取", "Select", "選択", "선택", "Seleccionar"],
  "删除镜像": ["刪除鏡像", "Delete mirror", "ミラーを削除", "미러 삭제", "Eliminar espejo"],
  "管理镜像": ["管理鏡像", "Manage mirrors", "ミラーを管理", "미러 관리", "Gestionar espejos"],
  "手动选择  %@": ["手動選取  %@", "Selection  %@", "手動選択  %@", "직접 선택  %@", "Selección  %@"],
  "手动选择": ["手動選取", "Selection", "手動選択", "직접 선택", "Selección"],
  "恢复": ["繼續", "Resume", "再開", "재개", "Reanudar"],
  "全部展开 · %@": ["全部展開 · %@", "Expand all · %@", "すべて展開 · %@", "모두 펼치기 · %@", "Expandir todo · %@"],
  "全部收起": ["全部收合", "Collapse all", "すべて折りたたむ", "모두 접기", "Contraer todo"],
  "创建镜像 ↵": ["建立鏡像 ↵", "Create mirror ↵", "ミラーを作成 ↵", "미러 만들기 ↵", "Crear espejo ↵"],
  "拖选窗口区域，拖动边角调整大小   ·   回车创建   ·   Esc 取消": ["拖曳選取範圍，拖動邊角調整大小 · Return 建立 · Esc 取消", "Drag to select, resize at edges · Return to create · Esc to cancel", "ドラッグで選択、端でサイズ調整 · Return で作成 · Esc でキャンセル", "드래그하여 선택하고 가장자리로 크기 조절 · Return 생성 · Esc 취소", "Arrastra para seleccionar y ajusta los bordes · Intro para crear · Esc para cancelar"],
  "镜像": ["鏡像", "Mirror", "ミラー", "미러", "Espejo"],
  "来源已断开": ["來源已中斷", "Disconnected", "切断済み", "연결 끊김", "Desconectado"],
  "来源暂停": ["來源暫停", "Source paused", "一時停止中", "원본 일시 정지", "Origen en pausa"],
  "已冻结": ["已凍結", "Frozen", "停止中", "정지됨", "Congelado"],
  "监控中": ["監看中", "Watching", "監視中", "감시 중", "Vigilando"],
  "画面已变化": ["畫面已變更", "Change detected", "変化を検出", "변경 감지", "Cambio detectado"],
  "正在连接": ["正在連線", "Connecting", "接続中", "연결 중", "Conectando"],
  "冻结": ["凍結", "Freeze", "停止", "정지", "Congelar"],
  "监控变化": ["監看變化", "Watch for changes", "変化を監視", "변경 감시", "Vigilar cambios"],
  "停止监控": ["停止監看", "Stop watching", "監視を停止", "감시 중지", "Dejar de vigilar"],
  "返回来源": ["返回來源", "Go to source", "ソースに戻る", "원본으로 이동", "Ir al origen"],
  "展开": ["展開", "Expand", "展開", "펼치기", "Expandir"],
  "收纳": ["收合", "Collapse", "折りたたむ", "접기", "Contraer"],
  "关闭": ["關閉", "Close", "閉じる", "닫기", "Cerrar"],
  "查看收纳的 %@ 个镜像": ["查看收合的 %@ 個鏡像", "View %@ collapsed mirrors", "折りたたんだミラー %@ 件を表示", "접힌 미러 %@개 보기", "Ver %@ espejos contraídos"],
  "展开镜像": ["展開鏡像", "Expand mirror", "ミラーを展開", "미러 펼치기", "Expandir espejo"],
  "选择镜像或全部展开": ["選擇鏡像或全部展開", "Choose a mirror or expand all", "ミラーを選択またはすべて展開", "미러 선택 또는 모두 펼치기", "Elegir un espejo o expandir todo"],
  "%@ 项": ["%@ 項", "Total: %@", "%@ 件", "%@개", "Total: %@"],
  "组内暂无镜像": ["群組中尚無鏡像", "Empty group", "空のグループ", "빈 그룹", "Grupo vacío"],
  "框选窗口，创建第一个镜像": ["框選視窗，建立第一個鏡像", "Select a region to create a mirror", "範囲を選んでミラーを作成", "영역을 선택해 미러 만들기", "Selecciona una zona para crear un espejo"],
  "新建": ["新增", "New", "新規", "새로 만들기", "Nuevo"],
  "收起": ["收合", "Collapse", "折りたたむ", "접기", "Contraer"],
  "Portal，全部镜像，%@ 项": ["Portal，全部鏡像，%@ 項", "Portal, all mirrors, %@", "Portal、すべてのミラー、%@ 件", "Portal, 모든 미러, %@개", "Portal, todos los espejos, %@"],
  "未分组镜像": ["未分組鏡像", "Ungrouped mirrors", "未分類のミラー", "그룹 없는 미러", "Espejos sin grupo"],
  "同屏镜像": ["並排鏡像", "Tiled mirrors", "並べたミラー", "타일 미러", "Espejos en mosaico"],
  "监控": ["監看", "Watch", "監視", "감시", "Vigilar"],
  "返回": ["返回", "Back", "戻る", "뒤로", "Volver"],
  "◉   正在连接…": ["◉   正在連線…", "◉   Connecting…", "◉   接続中…", "◉   연결 중…", "◉   Conectando…"],
  "Ⅱ   已冻结 · 监控已取消": ["Ⅱ   已凍結 · 監看已取消", "Ⅱ   Frozen · Watch canceled", "Ⅱ   停止中 · 監視解除", "Ⅱ   정지됨 · 감시 취소", "Ⅱ   Congelado · Vigilancia cancelada"],
  "◉   实时": ["◉   即時", "◉   Live", "◉   ライブ", "◉   실시간", "◉   En vivo"],
  "◉   监控中 · 画面明显变化时提醒": ["◉   監看中 · 畫面明顯變化時提醒", "◉   Watching · Alerts on significant changes", "◉   監視中 · 大きな変化を通知", "◉   감시 중 · 큰 변화 알림", "◉   Vigilando · Avisos de cambios importantes"],
  "全部展开": ["全部展開", "Expand all", "すべて展開", "모두 펼치기", "Expandir todo"],
  "连接已断开 · 请重新框选": ["連線中斷 · 請重新框選", "Disconnected · Select again", "切断されました · 再選択してください", "연결 끊김 · 다시 선택하세요", "Desconectado · Vuelve a seleccionar"],
  "Ⅱ   来源暂停更新 · 监控已取消": ["Ⅱ   來源暫停更新 · 監看已取消", "Ⅱ   Source paused · Watch canceled", "Ⅱ   一時停止 · 監視解除", "Ⅱ   원본 일시 정지 · 감시 취소", "Ⅱ   Origen en pausa · Vigilancia cancelada"],
  "    ·    拖动顶部移动": ["    ·    拖動頂部移動", "    ·    Drag top to move", "    ·    上端をドラッグして移動", "    ·    상단을 끌어 이동", "    ·    Arrastra desde arriba para mover"],
  "画面已变化 · 点击监控重新启用": ["畫面已變更 · 點按監看重新啟用", "Change detected · Click Watch to restart", "変化を検出 · 監視をクリックして再開", "변경 감지 · 감시를 눌러 재개", "Cambio detectado · Pulsa Vigilar para reanudar"],
  "首选项…": ["偏好設定…", "Preferences…", "環境設定…", "환경설정…", "Preferencias…"],
  "退出 Portal": ["結束 Portal", "Quit Portal", "Portal を終了", "Portal 종료", "Salir de Portal"],
  "编辑": ["編輯", "Edit", "編集", "편집", "Edición"],
  "剪切": ["剪下", "Cut", "カット", "오리기", "Cortar"],
  "复制": ["拷貝", "Copy", "コピー", "복사", "Copiar"],
  "粘贴": ["貼上", "Paste", "ペースト", "붙여넣기", "Pegar"],
  "（快捷键不可用）": ["（快速鍵無法使用）", " (shortcut unavailable)", "（ショートカット無効）", " (단축키 사용 불가)", " (atajo no disponible)"],
  "新建标签组…": ["新增群組…", "New group…", "新規グループ…", "새 그룹…", "Nuevo grupo…"],
  "关闭全部镜像": ["關閉全部鏡像", "Close all mirrors", "すべてのミラーを閉じる", "모든 미러 닫기", "Cerrar todos los espejos"],
  "请在系统设置的「隐私与安全性 → 屏幕与系统音频录制」中允许 Portal，然后退出并重新打开。": ["請在系統設定的「隱私權與安全性 → 螢幕與系統音訊錄製」中允許 Portal，然後結束並重新開啟。", "Allow Portal in System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen Portal.", "システム設定 → プライバシーとセキュリティ → 画面収録とシステムオーディオ録音で Portal を許可し、アプリを再起動してください。", "시스템 설정 → 개인정보 보호 및 보안 → 화면 및 시스템 오디오 녹음에서 Portal을 허용한 후 앱을 종료하고 다시 여세요.", "Permite Portal en Ajustes del Sistema → Privacidad y seguridad → Grabación de pantalla y audio del sistema. Luego cierra y vuelve a abrir Portal."],
  "请在同一个可见的应用窗口内框选，至少 48 × 32 点。": ["請在同一個可見視窗內框選至少 48 × 32 點。", "Select at least 48 × 32 points inside one visible app window.", "表示中の同一ウインドウ内で 48 × 32 ポイント以上を選択してください。", "보이는 앱 창 하나에서 48 × 32포인트 이상 선택하세요.", "Selecciona al menos 48 × 32 puntos dentro de una única ventana visible."],
  "窗口已移动或不可用，请重新框选。": ["視窗已移動或無法使用，請重新框選。", "Window moved or unavailable. Select again.", "ウインドウが移動したか利用できません。再選択してください。", "창이 이동했거나 사용할 수 없습니다. 다시 선택하세요.", "La ventana se movió o no está disponible. Vuelve a seleccionar."],
  "无法启动镜像。": ["無法啟動鏡像。", "Could not start mirror. ", "ミラーを開始できません。", "미러를 시작할 수 없습니다. ", "No se pudo iniciar el espejo. "],
]
