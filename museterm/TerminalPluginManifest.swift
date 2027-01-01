import Foundation

/// Reads a plugin package.json without executing it. The rules match `@niuwoai/museterm-plugin`.
enum TerminalPluginManifest {
    static let schemaVersion = 1
    static let permissions = [
        "palette", "terminal.fill", "ai.suggest", "recording.observe",
        "agent.screen.read", "agent.auto_respond", "agent.key_remap", "attention.hook",
        "sidecar.panel", "ai.chat", "terminal.tabs", "terminal.inspect", "terminal.read_context", "playbook.draft", "storage", "paste.history",
        "ui.modal", "ui.stage", "app.guide",
    ]
    private static let lifecycleScripts = ["preinstall", "install", "postinstall", "prepare"]
    private static let dependencyFields = ["dependencies", "devDependencies", "optionalDependencies"]
    private static let remoteDependencyPrefixes = ["file:", "link:", "git+", "git:", "github:", "gitlab:", "bitbucket:"]
    private static let commandID = try! NSRegularExpression(pattern: "^[a-z][a-z0-9]{0,30}(?:-[a-z0-9]{1,31}){0,3}$")
    private static let exportName = try! NSRegularExpression(pattern: "^[A-Za-z][A-Za-z0-9]{0,62}$")
    private static let executableName = try! NSRegularExpression(pattern: "^[a-z0-9][a-z0-9_-]{0,63}$")
    private static let packageName = try! NSRegularExpression(pattern: "^(?:@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*$")
    private static let versionPattern = try! NSRegularExpression(pattern: "^(\\d+)\\.(\\d+)\\.(\\d+)(?:-rc(\\d+))?$")
    private static let maximumScreenProviders = 8
    private static let maximumAutoRespondProviders = 8
    private static let maximumKeyRemaps = 8
    private static let maximumAttentionHooks = 8
    private static let screenKinds: Set<String> = ["claude", "codex", "agy", "willdeep"]
    private static let attentionKindValues: Set<String> = [
        "approval", "question", "blocked", "completed", "failed",
        "bell", "commandCompleted", "commandFailed", "processExited",
    ]
    private static let attentionChannelValues: Set<String> = ["notification", "pet"]
    private static let reservedExecutables: Set<String> = [
        "claude", "codex", "agy", "willdeep",
        "claude-code", "codex-cli", "agy-cli", "antigravity", "antigravity-cli", "willdeep-cli"
    ]

    static func read(packageData: Data, appVersion: String = AppVersion.value) -> Result<PluginDraft, TerminalPluginManifestFailure> {
        guard let value = try? JSONSerialization.jsonObject(with: packageData) as? [String: Any] else {
            return .failure(TerminalPluginManifestFailure(issues: [issue("", "package.json \u{5fc5}\u{987b}\u{662f}\u{5bf9}\u{8c61}")]))
        }
        return read(package: value, appVersion: appVersion)
    }

    static func read(package value: [String: Any], appVersion: String) -> Result<PluginDraft, TerminalPluginManifestFailure> {
        var issues: [TerminalPluginIssue] = []
        let name = string(value["name"])
        if !matches(packageName, name) {
            issues.append(issue("/name", "\u{5305}\u{540d}\u{5fc5}\u{987b}\u{662f}\u{5408}\u{6cd5}\u{7684} npm \u{5305}\u{540d}"))
        }
        let version = string(value["version"])
        if version.isEmpty {
            issues.append(issue("/version", "\u{5fc5}\u{987b}\u{6709}\u{7248}\u{672c}\u{53f7}"))
        }
        if let scripts = value["scripts"] as? [String: Any],
           lifecycleScripts.contains(where: { scripts[$0] != nil }) {
            issues.append(issue("/scripts", "\u{4e0d}\u{80fd}\u{5e26} preinstall\u{3001}install\u{3001}postinstall \u{6216} prepare"))
        }
        issues.append(contentsOf: dependencyIssues(value))

        guard let manifest = value["museterm"] as? [String: Any] else {
            issues.append(issue("/museterm", "\u{7f3a}\u{5c11} museterm"))
            return .failure(TerminalPluginManifestFailure(issues: issues))
        }
        let manifestIssues = validate(manifest, appVersion: appVersion)
        issues.append(contentsOf: manifestIssues)
        guard manifestIssues.isEmpty, issues.isEmpty else {
            return .failure(TerminalPluginManifestFailure(issues: issues))
        }

        let commands = ((manifest["commands"] as? [[String: Any]]) ?? []).compactMap(command)
        let preferences = ((manifest["preferences"] as? [[String: Any]]) ?? []).compactMap(preference)
        let screenProviders = ((manifest["screenProviders"] as? [[String: Any]]) ?? []).compactMap(screenProvider)
        let autoRespondProviders = ((manifest["autoRespondProviders"] as? [[String: Any]]) ?? [])
            .compactMap(autoRespondProvider)
        let keyRemaps = ((manifest["keyRemaps"] as? [[String: Any]]) ?? [])
            .compactMap(keyRemap)
        let attentionHooks = ((manifest["attentionHooks"] as? [[String: Any]]) ?? [])
            .compactMap(attentionHook)
        let sidecarPanels = ((manifest["sidecarPanels"] as? [[String: Any]]) ?? [])
            .compactMap(sidecarPanel)
        let modalSurfaces = ((manifest["modalSurfaces"] as? [[String: Any]]) ?? [])
            .compactMap(modalSurface)
        let stageWidgets = ((manifest["stageWidgets"] as? [[String: Any]]) ?? [])
            .compactMap(stageWidget)
        let defaultEnabled = (manifest["defaultEnabled"] as? Bool) ?? false
        let runtime = TerminalPluginRuntimePreference(
            rawValue: string(manifest["runtime"]).lowercased()
        ) ?? .auto
        let description = localized(manifest["description"])
            ?? (value["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
        let ai = manifest["ai"] as? [String: Any]
        let recording = manifest["recording"] as? [String: Any]
        return .success(PluginDraft(
            id: name,
            version: version,
            displayName: localized(manifest["displayName"]) ?? name,
            description: description,
            runtime: runtime,
            permissions: (manifest["permissions"] as? [String]) ?? [],
            commands: commands,
            preferences: preferences,
            screenProviders: screenProviders,
            autoRespondProviders: autoRespondProviders,
            keyRemaps: keyRemaps,
            attentionHooks: attentionHooks,
            sidecarPanels: sidecarPanels,
            modalSurfaces: modalSurfaces,
            stageWidgets: stageWidgets,
            defaultEnabled: defaultEnabled,
            suggestExport: string(ai?["suggest"]),
            recordingExport: string(recording?["onFinished"]),
            entry: string(manifest["entry"])
        ))
    }

    static func validate(_ manifest: [String: Any], appVersion: String) -> [TerminalPluginIssue] {
        var issues: [TerminalPluginIssue] = []
        let root = "/museterm"
        if manifest["schemaVersion"] as? Int != schemaVersion {
            issues.append(issue("\(root)/schemaVersion", "schemaVersion \u{5fc5}\u{987b}\u{662f} 1"))
        }
        let allowed = Set([
            "schemaVersion", "engines", "entry", "runtime", "displayName", "description", "permissions",
            "commands", "preferences", "ai", "recording", "screenProviders", "autoRespondProviders",
            "keyRemaps", "attentionHooks", "sidecarPanels", "modalSurfaces", "stageWidgets", "defaultEnabled",
        ])
        for key in manifest.keys where !allowed.contains(key) {
            issues.append(issue(root, "\u{4e0d}\u{80fd}\u{6709}\u{989d}\u{5916}\u{5b57}\u{6bb5} \(key)"))
        }
        if let rawDefaultEnabled = manifest["defaultEnabled"], !(rawDefaultEnabled is Bool) {
            issues.append(issue("\(root)/defaultEnabled", "defaultEnabled 必须是布尔值"))
        }
        if let rawRuntime = manifest["runtime"] {
            guard let text = rawRuntime as? String,
                  TerminalPluginRuntimePreference(rawValue: text.lowercased()) != nil else {
                issues.append(issue("\(root)/runtime", "runtime 必须是 auto、bun 或 node"))
                return issues
            }
        }

        let engines = manifest["engines"] as? [String: Any]
        let range = string(engines?["museterm"])
        if range.isEmpty || range.count > 64 {
            issues.append(issue("\(root)/engines/museterm", "\u{5fc5}\u{987b}\u{58f0}\u{660e} engines.museterm"))
        } else if let covered = versionRangeCovers(range, appVersion) {
            if !covered {
                issues.append(issue("\(root)/engines/museterm", "\(range) 不覆盖应用版本 \(appVersion)"))
            }
        } else {
            issues.append(issue("\(root)/engines/museterm", "支持 *、精确版本、>=下限、>=下限 <上限，多个版本范围可用 || 连接"))
        }

        let commands = manifest["commands"] as? [[String: Any]] ?? []
        let sidecarPanels = manifest["sidecarPanels"] as? [[String: Any]] ?? []
        let hasSidecars = !sidecarPanels.isEmpty
        let hasWorkerSidecars = sidecarPanels.contains { panel in
            let kind = string(panel["kind"])
            let export = string(panel["export"])
            return kind == "chat" || !export.isEmpty
        }
        let attentionHookEntries = manifest["attentionHooks"] as? [[String: Any]] ?? []
        let hasAttentionHooks = !attentionHookEntries.isEmpty
        let hasWorkerAttentionHooks = attentionHookEntries.contains { !string($0["export"]).isEmpty }
        let hasModals = (manifest["modalSurfaces"] as? [[String: Any]])?.isEmpty == false
        let hasStages = (manifest["stageWidgets"] as? [[String: Any]])?.isEmpty == false
        let requiresWorkerEntry = !commands.isEmpty
            || hasWorkerSidecars
            || hasWorkerAttentionHooks
            || manifest["ai"] != nil
            || manifest["recording"] != nil
            || manifest["screenProviders"] != nil
            || manifest["autoRespondProviders"] != nil

        let entry = string(manifest["entry"])
        if entry.isEmpty {
            if requiresWorkerEntry || (!hasModals && !hasStages && !hasSidecars && !hasAttentionHooks) {
                issues.append(issue("\(root)/entry", "entry \u{5fc5}\u{987b}\u{662f}\u{63d2}\u{4ef6}\u{76ee}\u{5f55}\u{5185}\u{7684}\u{76f8}\u{5bf9}\u{8def}\u{5f84}"))
            }
        } else if entry.count > 200 || entry.contains("..") || entry.hasPrefix("/") {
            issues.append(issue("\(root)/entry", "entry \u{5fc5}\u{987b}\u{662f}\u{63d2}\u{4ef6}\u{76ee}\u{5f55}\u{5185}\u{7684}\u{76f8}\u{5bf9}\u{8def}\u{5f84}"))
        }
        if localized(manifest["displayName"]) == nil {
            issues.append(issue("\(root)/displayName", "\u{663e}\u{793a}\u{540d}\u{5fc5}\u{987b}\u{540c}\u{65f6}\u{6709} en \u{548c} zh-Hans"))
        }

        let declared = manifest["permissions"] as? [String] ?? []
        if declared.isEmpty {
            issues.append(issue("\(root)/permissions", "\u{81f3}\u{5c11}\u{58f0}\u{660e}\u{4e00}\u{9879}\u{6743}\u{9650}"))
        }
        if declared.count != Set(declared).count {
            issues.append(issue("\(root)/permissions", "\u{6743}\u{9650}\u{6709}\u{91cd}\u{590d}\u{9879}"))
        }
        for (offset, permission) in declared.enumerated() where !permissions.contains(permission) {
            issues.append(issue("\(root)/permissions/\(offset)", "\u{6743}\u{9650}\u{4e0d}\u{5728}\u{5141}\u{8bb8}\u{8303}\u{56f4}\u{5185}"))
        }

        if (commands.isEmpty && !hasSidecars && !hasModals && !hasStages && !hasAttentionHooks) || commands.count > 24 {
            issues.append(issue("\(root)/commands", "\u{547d}\u{4ee4}\u{6570}\u{91cf}\u{5fc5}\u{987b}\u{5728} 1 \u{5230} 24 \u{4e4b}\u{95f4}"))
        }
        if !declared.contains("palette") && !commands.isEmpty {
            issues.append(issue("\(root)/permissions", "\u{58f0}\u{660e}\u{4e86}\u{547d}\u{4ee4}\u{5c31}\u{5fc5}\u{987b}\u{6709} palette \u{6743}\u{9650}"))
        }
        issues.append(contentsOf: commandIssues(commands))
        issues.append(contentsOf: preferenceIssues(manifest["preferences"]))

        if manifest["ai"] != nil && !declared.contains("ai.suggest") {
            issues.append(issue("\(root)/ai", "\u{58f0}\u{660e}\u{4e86} AI \u{5019}\u{9009}\u{5c31}\u{5fc5}\u{987b}\u{6709} ai.suggest \u{6743}\u{9650}"))
        }
        if manifest["recording"] != nil && !declared.contains("recording.observe") {
            issues.append(issue("\(root)/recording", "\u{58f0}\u{660e}\u{4e86}\u{5f55}\u{5236}\u{89c2}\u{5bdf}\u{5c31}\u{5fc5}\u{987b}\u{6709} recording.observe \u{6743}\u{9650}"))
        }
        if let ai = manifest["ai"] as? [String: Any], !matches(exportName, string(ai["suggest"])) {
            issues.append(issue("\(root)/ai/suggest", "\u{5bfc}\u{51fa}\u{51fd}\u{6570}\u{540d}\u{683c}\u{5f0f}\u{4e0d}\u{5bf9}"))
        }
        if let recording = manifest["recording"] as? [String: Any],
           !matches(exportName, string(recording["onFinished"])) {
            issues.append(issue("\(root)/recording/onFinished", "\u{5bfc}\u{51fa}\u{51fd}\u{6570}\u{540d}\u{683c}\u{5f0f}\u{4e0d}\u{5bf9}"))
        }
        if manifest["screenProviders"] != nil && !declared.contains("agent.screen.read") {
            issues.append(issue("\(root)/permissions", "\u{58f0}\u{660e}\u{4e86}\u{5c4f}\u{5e55}\u{5206}\u{7c7b}\u{5c31}\u{5fc5}\u{987b}\u{6709} agent.screen.read \u{6743}\u{9650}"))
        }
        if manifest["autoRespondProviders"] != nil && !declared.contains("agent.auto_respond") {
            issues.append(issue("\(root)/permissions", "声明了自动应答就必须有 agent.auto_respond 权限"))
        }
        if manifest["keyRemaps"] != nil && !declared.contains("agent.key_remap") {
            issues.append(issue("\(root)/permissions", "声明了按键映射就必须有 agent.key_remap 权限"))
        }
        if manifest["attentionHooks"] != nil && !declared.contains("attention.hook") {
            issues.append(issue("\(root)/permissions", "声明了提醒钩子就必须有 attention.hook 权限"))
        }
        if manifest["sidecarPanels"] != nil && !declared.contains("sidecar.panel") {
            issues.append(issue("\(root)/permissions", "声明了侧边面板就必须有 sidecar.panel 权限"))
        }
        if manifest["modalSurfaces"] != nil && !declared.contains("ui.modal") {
            issues.append(issue("\(root)/permissions", "声明了浮层界面就必须有 ui.modal 权限"))
        }
        if manifest["stageWidgets"] != nil && !declared.contains("ui.stage") {
            issues.append(issue("\(root)/permissions", "声明了桌面舞台挂件就必须有 ui.stage 权限"))
        }
        issues.append(contentsOf: screenProviderIssues(manifest["screenProviders"]))
        issues.append(contentsOf: autoRespondProviderIssues(manifest["autoRespondProviders"]))
        issues.append(contentsOf: keyRemapIssues(manifest["keyRemaps"], preferencesValue: manifest["preferences"]))
        issues.append(contentsOf: attentionHookIssues(manifest["attentionHooks"], preferencesValue: manifest["preferences"]))
        issues.append(contentsOf: sidecarPanelIssues(manifest["sidecarPanels"]))
        issues.append(contentsOf: modalSurfaceIssues(manifest["modalSurfaces"]))
        issues.append(contentsOf: stageWidgetIssues(manifest["stageWidgets"]))
        return issues
    }

    /// A release is newer than a release candidate of the same number, so `>=1.262.0` does not cover `1.262.0-rc2`.
    static func versionRangeCovers(_ range: String, _ appVersion: String) -> Bool? {
        guard let current = parseVersion(appVersion) else { return nil }
        if range == "*" { return true }
        // Validate every branch, even if an earlier clause already matched.
        var covered = false
        for clause in range.components(separatedBy: "||") {
            guard let matched = versionClauseCovers(clause, current) else { return nil }
            covered = covered || matched
        }
        return covered
    }

    private static func versionClauseCovers(_ clause: String, _ current: ParsedVersion) -> Bool? {
        let terms = clause.split(whereSeparator: \.isWhitespace)
        guard let lower = terms.first, terms.count <= 2 else { return nil }
        if !lower.hasPrefix(">=") {
            guard terms.count == 1, let exact = parseVersion(String(lower)) else { return nil }
            return compare(current, exact) == 0
        }
        guard let minimum = parseVersion(String(lower.dropFirst(2))) else { return nil }
        let meetsMinimum = compare(current, minimum) >= 0
        guard terms.count == 2 else { return meetsMinimum }
        let upper = terms[1]
        guard upper.hasPrefix("<"), let maximum = parseVersion(String(upper.dropFirst())),
              compare(minimum, maximum) < 0 else { return nil }
        return meetsMinimum && compare(current, maximum) < 0
    }

    struct PluginDraft: Equatable {
        let id: String
        let version: String
        let displayName: String
        var description: String = ""
        var runtime: TerminalPluginRuntimePreference = .auto
        let permissions: [String]
        let commands: [TerminalPluginCommand]
        let preferences: [TerminalPluginPreference]
        let screenProviders: [TerminalPluginScreenProvider]
        let autoRespondProviders: [TerminalPluginAutoRespondProvider]
        let keyRemaps: [TerminalPluginKeyRemap]
        var attentionHooks: [TerminalPluginAttentionHook] = []
        var sidecarPanels: [TerminalPluginSidecarPanel] = []
        var modalSurfaces: [TerminalPluginModalSurface] = []
        var stageWidgets: [TerminalPluginStageWidget] = []
        var defaultEnabled: Bool = false
        let suggestExport: String
        let recordingExport: String
        let entry: String
    }

    private static func sidecarPanelIssues(_ value: Any?) -> [TerminalPluginIssue] {
        guard let value else { return [] }
        guard let panels = value as? [[String: Any]] else {
            return [issue("/museterm/sidecarPanels", "侧边面板必须是数组")]
        }
        if panels.isEmpty || panels.count > 4 {
            return [issue("/museterm/sidecarPanels", "侧边面板数量必须在 1 到 4 之间")]
        }
        var issues: [TerminalPluginIssue] = []
        var ids = Set<String>()
        let allowed = Set(["id", "title", "symbol", "kind", "export", "webEntry", "priority", "minWidth", "defaultWidth", "maxWidth", "sidebarEntry"])
        for (offset, panel) in panels.enumerated() {
            let path = "/museterm/sidecarPanels/\(offset)"
            for key in panel.keys where !allowed.contains(key) {
                issues.append(issue(path, "不能有额外字段 \(key)"))
            }
            let id = string(panel["id"])
            if !matches(commandID, id) {
                issues.append(issue("\(path)/id", "侧边面板 id 格式不对"))
            } else if !ids.insert(id).inserted {
                issues.append(issue(path, "侧边面板 id 重复：\(id)"))
            }
            if localized(panel["title"]) == nil {
                issues.append(issue("\(path)/title", "标题必须同时有 en 和 zh-Hans"))
            }
            let rawKind = string(panel["kind"])
            guard let kind = TerminalPluginSidecarPanel.Kind(rawValue: rawKind) else {
                issues.append(issue("\(path)/kind", "kind 必须是 chat 或 webview"))
                continue
            }
            let exportValue = string(panel["export"])
            if kind == .chat {
                if !matches(exportName, exportValue) {
                    issues.append(issue("\(path)/export", "导出函数名格式不对"))
                }
            } else if !exportValue.isEmpty && !matches(exportName, exportValue) {
                issues.append(issue("\(path)/export", "导出函数名格式不对"))
            }
            if kind == .webview {
                let webEntry = string(panel["webEntry"])
                let lower = webEntry.lowercased()
                if webEntry.isEmpty || webEntry.count > 200 || webEntry.contains("..") || webEntry.hasPrefix("/")
                    || (!lower.hasSuffix(".html") && !lower.hasSuffix(".htm")) {
                    issues.append(issue("\(path)/webEntry", "webview 面板必须声明插件目录内的相对 .html 文件路径"))
                }
            }
            var parsedMinWidth: Double?
            if let rawMinWidth = panel["minWidth"] {
                if let number = doubleNumber(rawMinWidth), (280...900).contains(number) {
                    parsedMinWidth = number
                } else {
                    issues.append(issue("\(path)/minWidth", "最小宽度必须在 280 到 900 之间"))
                }
            }
            var parsedDefaultWidth: Double?
            if let rawDefaultWidth = panel["defaultWidth"] {
                if let number = doubleNumber(rawDefaultWidth), (280...960).contains(number) {
                    parsedDefaultWidth = number
                } else {
                    issues.append(issue("\(path)/defaultWidth", "默认宽度必须在 280 到 960 之间"))
                }
            }
            var parsedMaxWidth: Double?
            if let rawMaxWidth = panel["maxWidth"] {
                if let number = doubleNumber(rawMaxWidth), (280...1200).contains(number) {
                    parsedMaxWidth = number
                } else {
                    issues.append(issue("\(path)/maxWidth", "最大宽度必须在 280 到 1200 之间"))
                }
            }
            if let minW = parsedMinWidth, let maxW = parsedMaxWidth, minW > maxW {
                issues.append(issue("\(path)/maxWidth", "最大宽度不能小于最小宽度"))
            }
            if let minW = parsedMinWidth, let defW = parsedDefaultWidth, defW < minW {
                issues.append(issue("\(path)/defaultWidth", "默认宽度不能小于最小宽度"))
            }
            if let maxW = parsedMaxWidth, let defW = parsedDefaultWidth, defW > maxW {
                issues.append(issue("\(path)/defaultWidth", "默认宽度不能大于最大宽度"))
            }
            if let rawSidebarEntry = panel["sidebarEntry"], jsonBoolean(rawSidebarEntry) == nil {
                issues.append(issue("\(path)/sidebarEntry", "sidebarEntry 必须是布尔值"))
            }
            if let priority = panel["priority"] {
                guard let number = priority as? Int, (0...TerminalPluginCommand.maximumPriority).contains(number) else {
                    issues.append(issue("\(path)/priority", "优先级必须在 0 到 \(TerminalPluginCommand.maximumPriority)"))
                    continue
                }
            }
        }
        return issues
    }

    private static func sidecarPanel(_ value: [String: Any]) -> TerminalPluginSidecarPanel? {
        guard let id = value["id"] as? String,
              let title = localized(value["title"]),
              let rawKind = value["kind"] as? String,
              let kind = TerminalPluginSidecarPanel.Kind(rawValue: rawKind) else { return nil }
        let export = string(value["export"])
        if kind == .chat && export.isEmpty { return nil }
        let symbol = (value["symbol"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSymbol = (symbol?.isEmpty == false) ? symbol! : "sidebar.right"
        let webEntry = (value["webEntry"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let priority = min(max(value["priority"] as? Int ?? 100, 0), TerminalPluginCommand.maximumPriority)
        let minWidth = doubleNumber(value["minWidth"])
        let defaultWidth = doubleNumber(value["defaultWidth"])
        let maxWidth = doubleNumber(value["maxWidth"])
        let sidebarEntry = jsonBoolean(value["sidebarEntry"]) ?? true
        return TerminalPluginSidecarPanel(
            id: id,
            title: title,
            symbol: resolvedSymbol,
            kind: kind,
            exportName: export,
            webEntry: (webEntry?.isEmpty == false) ? webEntry : nil,
            priority: priority,
            minWidth: minWidth,
            defaultWidth: defaultWidth,
            maxWidth: maxWidth,
            sidebarEntry: sidebarEntry
        )
    }

    private static func modalSurfaceIssues(_ value: Any?) -> [TerminalPluginIssue] {
        guard let value else { return [] }
        guard let surfaces = value as? [[String: Any]] else {
            return [issue("/museterm/modalSurfaces", "浮层界面必须是数组")]
        }
        if surfaces.isEmpty || surfaces.count > 4 {
            return [issue("/museterm/modalSurfaces", "浮层界面数量必须在 1 到 4 之间")]
        }
        var issues: [TerminalPluginIssue] = []
        var ids = Set<String>()
        let allowed = Set(["id", "title", "symbol", "webEntry", "width", "height", "autoOpenOnFirstLaunch", "priority"])
        for (offset, item) in surfaces.enumerated() {
            let path = "/museterm/modalSurfaces/\(offset)"
            for key in item.keys where !allowed.contains(key) {
                issues.append(issue(path, "不能有额外字段 \(key)"))
            }
            let id = string(item["id"])
            if !matches(commandID, id) {
                issues.append(issue("\(path)/id", "浮层界面 id 格式不对"))
            } else if !ids.insert(id).inserted {
                issues.append(issue(path, "浮层界面 id 重复：\(id)"))
            }
            if localized(item["title"]) == nil {
                issues.append(issue("\(path)/title", "标题必须同时有 en 和 zh-Hans"))
            }
            let webEntry = string(item["webEntry"])
            let lower = webEntry.lowercased()
            if webEntry.isEmpty || webEntry.count > 200 || webEntry.contains("..") || webEntry.hasPrefix("/")
                || (!lower.hasSuffix(".html") && !lower.hasSuffix(".htm")) {
                issues.append(issue("\(path)/webEntry", "浮层界面必须声明插件目录内的相对 .html 文件路径"))
            }
            if let width = item["width"] {
                guard let number = doubleNumber(width), (420...1040).contains(number) else {
                    issues.append(issue("\(path)/width", "width 必须在 420 到 1040 之间"))
                    continue
                }
            }
            if let height = item["height"] {
                guard let number = doubleNumber(height), (320...760).contains(number) else {
                    issues.append(issue("\(path)/height", "height 必须在 320 到 760 之间"))
                    continue
                }
            }
            if let autoOpen = item["autoOpenOnFirstLaunch"], !(autoOpen is Bool) {
                issues.append(issue("\(path)/autoOpenOnFirstLaunch", "autoOpenOnFirstLaunch 必须是布尔值"))
            }
            if let priority = item["priority"] {
                guard let number = priority as? Int, (0...TerminalPluginCommand.maximumPriority).contains(number) else {
                    issues.append(issue("\(path)/priority", "优先级必须在 0 到 \(TerminalPluginCommand.maximumPriority)"))
                    continue
                }
            }
        }
        return issues
    }

    private static func modalSurface(_ value: [String: Any]) -> TerminalPluginModalSurface? {
        guard let id = value["id"] as? String,
              let title = localized(value["title"]),
              let webEntry = value["webEntry"] as? String else { return nil }
        let symbol = (value["symbol"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSymbol = (symbol?.isEmpty == false) ? symbol! : "sparkles.rectangle.stack"
        let width = min(max(doubleNumber(value["width"]) ?? 760, 420), 1040)
        let height = min(max(doubleNumber(value["height"]) ?? 490, 320), 760)
        let autoOpen = (value["autoOpenOnFirstLaunch"] as? Bool) ?? false
        let priority = min(max(value["priority"] as? Int ?? 100, 0), TerminalPluginCommand.maximumPriority)
        return TerminalPluginModalSurface(
            id: id,
            title: title,
            symbol: resolvedSymbol,
            webEntry: webEntry.trimmingCharacters(in: .whitespacesAndNewlines),
            width: width,
            height: height,
            autoOpenOnFirstLaunch: autoOpen,
            priority: priority
        )
    }

    private static func stageWidgetIssues(_ value: Any?) -> [TerminalPluginIssue] {
        guard let value else { return [] }
        guard let widgets = value as? [[String: Any]] else {
            return [issue("/museterm/stageWidgets", "桌面舞台挂件必须是数组")]
        }
        if widgets.isEmpty || widgets.count > 4 {
            return [issue("/museterm/stageWidgets", "桌面舞台挂件数量必须在 1 到 4 之间")]
        }
        var issues: [TerminalPluginIssue] = []
        var ids = Set<String>()
        let allowed = Set(["id", "title", "symbol", "webEntry", "defaultCorner", "width", "height", "priority"])
        for (offset, item) in widgets.enumerated() {
            let path = "/museterm/stageWidgets/\(offset)"
            for key in item.keys where !allowed.contains(key) {
                issues.append(issue(path, "不能有额外字段 \(key)"))
            }
            let id = string(item["id"])
            if !matches(commandID, id) {
                issues.append(issue("\(path)/id", "桌面舞台挂件 id 格式不对"))
            } else if !ids.insert(id).inserted {
                issues.append(issue(path, "桌面舞台挂件 id 重复：\(id)"))
            }
            if localized(item["title"]) == nil {
                issues.append(issue("\(path)/title", "标题必须同时有 en 和 zh-Hans"))
            }
            let webEntry = string(item["webEntry"])
            let lower = webEntry.lowercased()
            if webEntry.isEmpty || webEntry.count > 200 || webEntry.contains("..") || webEntry.hasPrefix("/")
                || (!lower.hasSuffix(".html") && !lower.hasSuffix(".htm")) {
                issues.append(issue("\(path)/webEntry", "桌面舞台挂件必须声明插件目录内的相对 .html 文件路径"))
            }
            if let cornerRaw = item["defaultCorner"] {
                guard let text = cornerRaw as? String,
                      TerminalPluginStageWidget.Corner(rawValue: text) != nil else {
                    issues.append(issue("\(path)/defaultCorner", "defaultCorner 必须是 bottomRight、bottomLeft、topRight 或 topLeft"))
                    continue
                }
            }
            if let width = item["width"] {
                guard let number = doubleNumber(width), (120...460).contains(number) else {
                    issues.append(issue("\(path)/width", "width 必须在 120 到 460 之间"))
                    continue
                }
            }
            if let height = item["height"] {
                guard let number = doubleNumber(height), (120...580).contains(number) else {
                    issues.append(issue("\(path)/height", "height 必须在 120 到 580 之间"))
                    continue
                }
            }
            if let priority = item["priority"] {
                guard let number = priority as? Int, (0...TerminalPluginCommand.maximumPriority).contains(number) else {
                    issues.append(issue("\(path)/priority", "优先级必须在 0 到 \(TerminalPluginCommand.maximumPriority)"))
                    continue
                }
            }
        }
        return issues
    }

    private static func stageWidget(_ value: [String: Any]) -> TerminalPluginStageWidget? {
        guard let id = value["id"] as? String,
              let title = localized(value["title"]),
              let webEntry = value["webEntry"] as? String else { return nil }
        let symbol = (value["symbol"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSymbol = (symbol?.isEmpty == false) ? symbol! : "hare"
        let corner = (value["defaultCorner"] as? String)
            .flatMap(TerminalPluginStageWidget.Corner.init(rawValue:)) ?? .bottomRight
        let width = min(max(doubleNumber(value["width"]) ?? 390, 120), 460)
        let height = min(max(doubleNumber(value["height"]) ?? 540, 120), 580)
        let priority = min(max(value["priority"] as? Int ?? 100, 0), TerminalPluginCommand.maximumPriority)
        return TerminalPluginStageWidget(
            id: id,
            title: title,
            symbol: resolvedSymbol,
            webEntry: webEntry.trimmingCharacters(in: .whitespacesAndNewlines),
            defaultCorner: corner,
            width: width,
            height: height,
            priority: priority
        )
    }

    private static func doubleNumber(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let resolved = number.doubleValue
        return resolved.isFinite ? resolved : nil
    }

    private static func screenProviderIssues(_ value: Any?) -> [TerminalPluginIssue] {
        guard let value else { return [] }
        guard let providers = value as? [[String: Any]] else {
            return [issue("/museterm/screenProviders", "屏幕分类器必须是数组")]
        }
        if providers.isEmpty || providers.count > maximumScreenProviders {
            return [issue("/museterm/screenProviders", "屏幕分类器数量必须在 1 到 \(maximumScreenProviders) 之间")]
        }
        var issues: [TerminalPluginIssue] = []
        var ids = Set<String>()
        let allowed = Set(["id", "kinds", "executables", "export", "ruleVersion", "priority"])
        for (offset, provider) in providers.enumerated() {
            let path = "/museterm/screenProviders/\(offset)"
            for key in provider.keys where !allowed.contains(key) {
                issues.append(issue(path, "不能有额外字段 \(key)"))
            }
            let id = string(provider["id"])
            if !matches(commandID, id) {
                issues.append(issue("\(path)/id", "屏幕分类器 id 格式不对"))
            } else if !ids.insert(id).inserted {
                issues.append(issue(path, "屏幕分类器 id 重复：\(id)"))
            }
            let kinds = provider["kinds"] as? [String] ?? []
            if kinds.isEmpty || kinds.count > screenKinds.count {
                issues.append(issue("\(path)/kinds", "kinds 必须有 1 到 \(screenKinds.count) 项"))
            } else if Set(kinds).count != kinds.count {
                issues.append(issue("\(path)/kinds", "kinds 有重复项"))
            } else if let unknown = kinds.first(where: { !screenKinds.contains($0) }) {
                issues.append(issue("\(path)/kinds", "不支持的 Agent 种类：\(unknown)"))
            }
            if let executablesValue = provider["executables"] {
                guard let executables = executablesValue as? [String] else {
                    issues.append(issue("\(path)/executables", "executables 必须是字符串数组"))
                    continue
                }
                if executables.count > 8 {
                    issues.append(issue("\(path)/executables", "executables 不能超过 8 项"))
                }
                if Set(executables).count != executables.count {
                    issues.append(issue("\(path)/executables", "executables 有重复项"))
                }
                if !executables.isEmpty, kinds.count != 1 {
                    issues.append(issue("\(path)/kinds", "声明 executables 时 kinds 只能有一项"))
                }
                for (index, executable) in executables.enumerated() {
                    let itemPath = "\(path)/executables/\(index)"
                    if !matches(executableName, executable) {
                        issues.append(issue(itemPath, "可执行名格式不对"))
                    } else if reservedExecutables.contains(executable) || executable.hasPrefix("willdeep-") {
                        issues.append(issue(itemPath, "不能覆盖内置 Agent 的可执行名"))
                    }
                }
            }
            if !matches(exportName, string(provider["export"])) {
                issues.append(issue("\(path)/export", "导出函数名格式不对"))
            }
            if let ruleVersion = provider["ruleVersion"] {
                guard let number = ruleVersion as? Int, (1...999).contains(number) else {
                    issues.append(issue("\(path)/ruleVersion", "ruleVersion 必须是 1 到 999 的整数"))
                    continue
                }
            }
            if let priority = provider["priority"] {
                guard let number = priority as? Int, (0...TerminalPluginCommand.maximumPriority).contains(number) else {
                    issues.append(issue("\(path)/priority", "优先级必须在 0 到 \(TerminalPluginCommand.maximumPriority)"))
                    continue
                }
            }
        }
        return issues
    }

    private static func screenProvider(_ value: [String: Any]) -> TerminalPluginScreenProvider? {
        guard let id = value["id"] as? String,
              let export = value["export"] as? String,
              let rawKinds = value["kinds"] as? [String],
              !rawKinds.isEmpty else { return nil }
        let kinds = rawKinds.compactMap { TerminalAgentKind(rawValue: $0) }
        guard kinds.count == rawKinds.count else { return nil }
        let executables = (value["executables"] as? [String]) ?? []
        let ruleVersion = value["ruleVersion"] as? Int ?? 1
        let priority = min(max(value["priority"] as? Int ?? 0, 0), TerminalPluginCommand.maximumPriority)
        return TerminalPluginScreenProvider(
            id: id,
            kinds: kinds,
            executables: executables,
            exportName: export,
            ruleVersion: ruleVersion,
            priority: priority
        )
    }

    private static func autoRespondProviderIssues(_ value: Any?) -> [TerminalPluginIssue] {
        guard let value else { return [] }
        guard let providers = value as? [[String: Any]] else {
            return [issue("/museterm/autoRespondProviders", "自动应答器必须是数组")]
        }
        if providers.isEmpty || providers.count > maximumAutoRespondProviders {
            return [issue("/museterm/autoRespondProviders", "自动应答器数量必须在 1 到 \(maximumAutoRespondProviders) 之间")]
        }
        var issues: [TerminalPluginIssue] = []
        var ids = Set<String>()
        let allowed = Set(["id", "kinds", "export", "priority"])
        for (offset, provider) in providers.enumerated() {
            let path = "/museterm/autoRespondProviders/\(offset)"
            for key in provider.keys where !allowed.contains(key) {
                issues.append(issue(path, "不能有额外字段 \(key)"))
            }
            let id = string(provider["id"])
            if !matches(commandID, id) {
                issues.append(issue("\(path)/id", "id 格式不对"))
            } else if !ids.insert(id).inserted {
                issues.append(issue(path, "id 重复：\(id)"))
            }
            let export = string(provider["export"])
            if !matches(exportName, export) {
                issues.append(issue("\(path)/export", "导出函数名格式不对"))
            }
            guard let rawKinds = provider["kinds"] as? [String], !rawKinds.isEmpty else {
                issues.append(issue("\(path)/kinds", "kinds 至少要有一项"))
                continue
            }
            if Set(rawKinds).count != rawKinds.count {
                issues.append(issue("\(path)/kinds", "kinds 有重复项"))
            }
            if let unknown = rawKinds.first(where: { !screenKinds.contains($0) }) {
                issues.append(issue("\(path)/kinds", "不支持的 Agent 种类：\(unknown)"))
            }
            if let priority = provider["priority"] {
                guard let number = priority as? Int, (0...TerminalPluginCommand.maximumPriority).contains(number) else {
                    issues.append(issue("\(path)/priority", "优先级必须在 0 到 \(TerminalPluginCommand.maximumPriority)"))
                    continue
                }
            }
        }
        return issues
    }

    private static func autoRespondProvider(_ value: [String: Any]) -> TerminalPluginAutoRespondProvider? {
        guard let id = value["id"] as? String,
              let export = value["export"] as? String,
              let rawKinds = value["kinds"] as? [String],
              !rawKinds.isEmpty else { return nil }
        let kinds = rawKinds.compactMap { TerminalAgentKind(rawValue: $0) }
        guard kinds.count == rawKinds.count else { return nil }
        let priority = min(max(value["priority"] as? Int ?? 0, 0), TerminalPluginCommand.maximumPriority)
        return TerminalPluginAutoRespondProvider(
            id: id,
            kinds: kinds,
            exportName: export,
            priority: priority
        )
    }

    /// JSONSerialization bridges numeric 0 and 1 to Bool as well as actual JSON booleans.
    private static func jsonBoolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func keyRemapIssues(_ value: Any?, preferencesValue: Any?) -> [TerminalPluginIssue] {
        guard let value else { return [] }
        guard let remaps = value as? [[String: Any]] else {
            return [issue("/museterm/keyRemaps", "按键映射必须是数组")]
        }
        if remaps.isEmpty || remaps.count > maximumKeyRemaps {
            return [issue("/museterm/keyRemaps", "按键映射数量必须在 1 到 \(maximumKeyRemaps) 之间")]
        }
        let booleanPreferences: Set<String> = Set(
            ((preferencesValue as? [[String: Any]]) ?? []).compactMap { preference in
                guard string(preference["type"]) == "boolean" else { return nil }
                let name = string(preference["name"])
                return name.isEmpty ? nil : name
            }
        )
        var issues: [TerminalPluginIssue] = []
        var ids = Set<String>()
        let allowed = Set(["id", "kinds", "from", "to", "when", "preference", "priority", "galleryUploadPreview"])
        for (offset, remap) in remaps.enumerated() {
            let path = "/museterm/keyRemaps/\(offset)"
            for key in remap.keys where !allowed.contains(key) {
                issues.append(issue(path, "不能有额外字段 \(key)"))
            }
            let id = string(remap["id"])
            if !matches(commandID, id) {
                issues.append(issue("\(path)/id", "id 格式不对"))
            } else if !ids.insert(id).inserted {
                issues.append(issue(path, "id 重复：\(id)"))
            }
            guard let rawKinds = remap["kinds"] as? [String], !rawKinds.isEmpty else {
                issues.append(issue("\(path)/kinds", "kinds 至少要有一项"))
                continue
            }
            if Set(rawKinds).count != rawKinds.count {
                issues.append(issue("\(path)/kinds", "kinds 有重复项"))
            }
            if let unknown = rawKinds.first(where: { !screenKinds.contains($0) }) {
                issues.append(issue("\(path)/kinds", "不支持的 Agent 种类：\(unknown)"))
            }
            let when: TerminalPluginKeyRemapCondition
            if let whenValue = remap["when"] {
                guard let whenText = whenValue as? String,
                      let parsed = TerminalPluginKeyRemapCondition(rawValue: whenText) else {
                    issues.append(issue("\(path)/when", "when 只能是 always 或 clipboard_image"))
                    continue
                }
                when = parsed
            } else {
                when = .always
            }
            let fromText = string(remap["from"])
            let toText = string(remap["to"])
            let fromChord = TerminalPluginKeyChord(storageValue: fromText)
            let toChord = TerminalPluginKeyChord(storageValue: toText)
            if fromChord == nil || fromChord?.isAllowedSource(when: when) != true {
                issues.append(issue("\(path)/from", "按键必须包含 control 或 option 且只能是小写字母（仅 clipboard_image 允许 command+char:v）"))
            }
            if toChord == nil || toChord?.isAllowedTarget != true {
                issues.append(issue("\(path)/to", "目标按键必须包含 control 或 option 且只能是小写字母"))
            } else if fromChord == toChord {
                issues.append(issue("\(path)/to", "目标按键不能与源按键相同"))
            }
            if let preferenceValue = remap["preference"] {
                guard let prefName = preferenceValue as? String,
                      matches(commandID, prefName),
                      booleanPreferences.contains(prefName) else {
                    issues.append(issue("\(path)/preference", "preference 必须引用已声明的 boolean 偏好"))
                    continue
                }
            }
            if let priority = remap["priority"] {
                guard let number = priority as? Int, (0...TerminalPluginCommand.maximumPriority).contains(number) else {
                    issues.append(issue("\(path)/priority", "优先级必须在 0 到 \(TerminalPluginCommand.maximumPriority)"))
                    continue
                }
            }
            if let previewValue = remap["galleryUploadPreview"] {
                guard let preview = jsonBoolean(previewValue) else {
                    issues.append(issue("\(path)/galleryUploadPreview", "galleryUploadPreview 必须是布尔值"))
                    continue
                }
                if preview && (when != .clipboardImage || toChord?.isControlPaste != true) {
                    issues.append(issue("\(path)/galleryUploadPreview", "开启 galleryUploadPreview 需要 when 为 clipboard_image 且目标为 control+char:v"))
                }
            }
        }
        return issues
    }

    private static func keyRemap(_ value: [String: Any]) -> TerminalPluginKeyRemap? {
        let when: TerminalPluginKeyRemapCondition
        if let rawWhen = value["when"] as? String {
            guard let parsed = TerminalPluginKeyRemapCondition(rawValue: rawWhen) else { return nil }
            when = parsed
        } else {
            when = .always
        }
        guard let id = value["id"] as? String,
              let rawKinds = value["kinds"] as? [String],
              !rawKinds.isEmpty,
              let from = TerminalPluginKeyChord(storageValue: string(value["from"])),
              let to = TerminalPluginKeyChord(storageValue: string(value["to"])),
              from.isAllowedSource(when: when),
              to.isAllowedTarget,
              from != to else { return nil }
        let kinds = rawKinds.compactMap { TerminalAgentKind(rawValue: $0) }
        guard kinds.count == rawKinds.count else { return nil }
        let preferenceName = (value["preference"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let priority = min(max(value["priority"] as? Int ?? 0, 0), TerminalPluginCommand.maximumPriority)
        let galleryUploadPreview = jsonBoolean(value["galleryUploadPreview"]) ?? false
        if galleryUploadPreview && (when != .clipboardImage || !to.isControlPaste) { return nil }
        return TerminalPluginKeyRemap(
            id: id,
            kinds: kinds,
            from: from,
            to: to,
            when: when,
            preferenceName: preferenceName,
            priority: priority,
            galleryUploadPreview: galleryUploadPreview
        )
    }

    private static func attentionHookIssues(_ value: Any?, preferencesValue: Any?) -> [TerminalPluginIssue] {
        guard let value else { return [] }
        guard let hooks = value as? [[String: Any]] else {
            return [issue("/museterm/attentionHooks", "提醒钩子必须是数组")]
        }
        if hooks.isEmpty || hooks.count > maximumAttentionHooks {
            return [issue("/museterm/attentionHooks", "提醒钩子数量必须在 1 到 \(maximumAttentionHooks) 之间")]
        }
        let booleanPreferences: Set<String> = Set(
            ((preferencesValue as? [[String: Any]]) ?? []).compactMap { preference in
                guard string(preference["type"]) == "boolean" else { return nil }
                let name = string(preference["name"])
                return name.isEmpty ? nil : name
            }
        )
        var issues: [TerminalPluginIssue] = []
        var ids = Set<String>()
        let allowed = Set([
            "id", "channels", "kinds", "attentionKinds", "action", "delayMs",
            "export", "when", "preference", "priority",
        ])
        for (offset, hook) in hooks.enumerated() {
            let path = "/museterm/attentionHooks/\(offset)"
            for key in hook.keys where !allowed.contains(key) {
                issues.append(issue(path, "不能有额外字段 \(key)"))
            }
            let id = string(hook["id"])
            if !matches(commandID, id) {
                issues.append(issue("\(path)/id", "id 格式不对"))
            } else if !ids.insert(id).inserted {
                issues.append(issue(path, "id 重复：\(id)"))
            }
            if let channelsValue = hook["channels"] {
                guard let rawChannels = channelsValue as? [String], !rawChannels.isEmpty else {
                    issues.append(issue("\(path)/channels", "channels 至少要有一项"))
                    continue
                }
                if Set(rawChannels).count != rawChannels.count {
                    issues.append(issue("\(path)/channels", "channels 有重复项"))
                }
                if let unknown = rawChannels.first(where: { !attentionChannelValues.contains($0) }) {
                    issues.append(issue("\(path)/channels", "不支持的提醒渠道：\(unknown)"))
                }
            }
            if let kindsValue = hook["kinds"] {
                guard let rawKinds = kindsValue as? [String], !rawKinds.isEmpty else {
                    issues.append(issue("\(path)/kinds", "kinds 至少要有一项"))
                    continue
                }
                if Set(rawKinds).count != rawKinds.count {
                    issues.append(issue("\(path)/kinds", "kinds 有重复项"))
                }
                if let unknown = rawKinds.first(where: { !screenKinds.contains($0) }) {
                    issues.append(issue("\(path)/kinds", "不支持的 Agent 种类：\(unknown)"))
                }
            }
            if let attentionKindsValue = hook["attentionKinds"] {
                guard let rawAttentionKinds = attentionKindsValue as? [String], !rawAttentionKinds.isEmpty else {
                    issues.append(issue("\(path)/attentionKinds", "attentionKinds 至少要有一项"))
                    continue
                }
                if Set(rawAttentionKinds).count != rawAttentionKinds.count {
                    issues.append(issue("\(path)/attentionKinds", "attentionKinds 有重复项"))
                }
                if let unknown = rawAttentionKinds.first(where: { !attentionKindValues.contains($0) }) {
                    issues.append(issue("\(path)/attentionKinds", "不支持的关注类型：\(unknown)"))
                }
            }
            let hasAction = hook["action"] != nil
            let hasExport = hook["export"] != nil
            if !hasAction && !hasExport {
                issues.append(issue(path, "必须声明 action 或 export 至少一项"))
            }
            if let actionValue = hook["action"] {
                guard let text = actionValue as? String,
                      TerminalAttentionHookAction(rawValue: text) != nil else {
                    issues.append(issue("\(path)/action", "action 只能是 delay 或 suppress"))
                    continue
                }
            }
            if let exportValue = hook["export"] {
                guard let text = exportValue as? String, matches(exportName, text) else {
                    issues.append(issue("\(path)/export", "导出函数名格式不对"))
                    continue
                }
            }
            if let delayValue = hook["delayMs"] {
                guard let number = delayValue as? Int,
                      (0...TerminalPluginAttentionHook.maximumDelayMilliseconds).contains(number) else {
                    issues.append(issue("\(path)/delayMs", "delayMs 必须在 0 到 \(TerminalPluginAttentionHook.maximumDelayMilliseconds) 之间"))
                    continue
                }
            }
            if let whenValue = hook["when"] {
                guard let text = whenValue as? String,
                      TerminalAttentionHookCondition(rawValue: text) != nil else {
                    issues.append(issue("\(path)/when", "when 只能是 always 或 auto_respond_enabled"))
                    continue
                }
            }
            if let preferenceValue = hook["preference"] {
                guard let prefName = preferenceValue as? String,
                      matches(commandID, prefName),
                      booleanPreferences.contains(prefName) else {
                    issues.append(issue("\(path)/preference", "preference 必须引用已声明的 boolean 偏好"))
                    continue
                }
            }
            if let priority = hook["priority"] {
                guard let number = priority as? Int, (0...TerminalPluginCommand.maximumPriority).contains(number) else {
                    issues.append(issue("\(path)/priority", "优先级必须在 0 到 \(TerminalPluginCommand.maximumPriority)"))
                    continue
                }
            }
        }
        return issues
    }

    private static func attentionHook(_ value: [String: Any]) -> TerminalPluginAttentionHook? {
        guard let id = value["id"] as? String else { return nil }
        let channels: [TerminalAttentionReminderChannel]
        if let rawChannels = value["channels"] as? [String], !rawChannels.isEmpty {
            let parsed = rawChannels.compactMap(TerminalAttentionReminderChannel.init(rawValue:))
            guard parsed.count == rawChannels.count else { return nil }
            channels = parsed
        } else {
            channels = [.notification, .pet]
        }
        let kinds: [TerminalAgentKind]?
        if let rawKinds = value["kinds"] as? [String] {
            let parsed = rawKinds.compactMap(TerminalAgentKind.init(rawValue:))
            guard parsed.count == rawKinds.count, !parsed.isEmpty else { return nil }
            kinds = parsed
        } else {
            kinds = nil
        }
        let attentionKinds: [TerminalAttentionKind]?
        if let rawAttentionKinds = value["attentionKinds"] as? [String] {
            let parsed = rawAttentionKinds.compactMap(TerminalAttentionKind.init(rawValue:))
            guard parsed.count == rawAttentionKinds.count, !parsed.isEmpty else { return nil }
            attentionKinds = parsed
        } else {
            attentionKinds = nil
        }
        let action: TerminalAttentionHookAction?
        if let rawAction = value["action"] as? String {
            guard let parsed = TerminalAttentionHookAction(rawValue: rawAction) else { return nil }
            action = parsed
        } else {
            action = nil
        }
        let exportName = (value["export"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        guard action != nil || exportName != nil else { return nil }
        let defaultDelay = action == .delay ? TerminalPluginAttentionHook.defaultDelayMilliseconds : 0
        let rawDelay = value["delayMs"] as? Int ?? defaultDelay
        let delayMilliseconds = min(max(rawDelay, 0), TerminalPluginAttentionHook.maximumDelayMilliseconds)
        let when: TerminalAttentionHookCondition
        if let rawWhen = value["when"] as? String {
            guard let parsed = TerminalAttentionHookCondition(rawValue: rawWhen) else { return nil }
            when = parsed
        } else {
            when = .always
        }
        let preferenceName = (value["preference"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let priority = min(max(value["priority"] as? Int ?? 0, 0), TerminalPluginCommand.maximumPriority)
        return TerminalPluginAttentionHook(
            id: id,
            channels: channels,
            kinds: kinds,
            attentionKinds: attentionKinds,
            action: action,
            delayMilliseconds: delayMilliseconds,
            exportName: exportName,
            when: when,
            preferenceName: preferenceName,
            priority: priority
        )
    }

    private static func commandIssues(_ commands: [[String: Any]]) -> [TerminalPluginIssue] {
        var issues: [TerminalPluginIssue] = []
        var ids = Set<String>()
        var exports = Set<String>()
        for (offset, command) in commands.enumerated() {
            let path = "/museterm/commands/\(offset)"
            let id = string(command["id"])
            if !matches(commandID, id) {
                issues.append(issue("\(path)/id", "\u{547d}\u{4ee4} id \u{683c}\u{5f0f}\u{4e0d}\u{5bf9}"))
            } else if !ids.insert(id).inserted {
                issues.append(issue(path, "\u{547d}\u{4ee4} id \u{91cd}\u{590d}：\(id)"))
            }
            if localized(command["title"]) == nil {
                issues.append(issue("\(path)/title", "\u{6807}\u{9898}\u{5fc5}\u{987b}\u{540c}\u{65f6}\u{6709} en \u{548c} zh-Hans"))
            }
            let export = string(command["export"])
            if !matches(exportName, export) {
                issues.append(issue("\(path)/export", "\u{5bfc}\u{51fa}\u{51fd}\u{6570}\u{540d}\u{683c}\u{5f0f}\u{4e0d}\u{5bf9}"))
            } else if !exports.insert(export).inserted {
                issues.append(issue(path, "\u{547d}\u{4ee4}\u{5bfc}\u{51fa}\u{51fd}\u{6570}\u{540d}\u{91cd}\u{590d}：\(export)"))
            }
            if let priority = command["priority"] as? Int, !(0...TerminalPluginCommand.maximumPriority).contains(priority) {
                issues.append(issue("\(path)/priority", "\u{4f18}\u{5148}\u{7ea7}\u{5fc5}\u{987b}\u{5728} 0 \u{5230} \(TerminalPluginCommand.maximumPriority)"))
            }
        }
        return issues
    }

    private static func preferenceIssues(_ value: Any?) -> [TerminalPluginIssue] {
        guard let preferences = value as? [[String: Any]] else {
            return value == nil ? [] : [issue("/museterm/preferences", "\u{504f}\u{597d}\u{5fc5}\u{987b}\u{662f}\u{6570}\u{7ec4}")]
        }
        if preferences.count > 24 {
            return [issue("/museterm/preferences", "\u{504f}\u{597d}\u{6570}\u{91cf}\u{4e0d}\u{80fd}\u{8d85}\u{8fc7} 24")]
        }
        var issues: [TerminalPluginIssue] = []
        var names = Set<String>()
        for (offset, preference) in preferences.enumerated() {
            let path = "/museterm/preferences/\(offset)"
            let name = string(preference["name"])
            if !matches(commandID, name) {
                issues.append(issue("\(path)/name", "\u{504f}\u{597d}\u{540d}\u{79f0}\u{683c}\u{5f0f}\u{4e0d}\u{5bf9}"))
            } else if !names.insert(name).inserted {
                issues.append(issue(path, "\u{504f}\u{597d}\u{540d}\u{79f0}\u{91cd}\u{590d}：\(name)"))
            }
            if localized(preference["title"]) == nil {
                issues.append(issue("\(path)/title", "\u{6807}\u{9898}\u{5fc5}\u{987b}\u{540c}\u{65f6}\u{6709} en \u{548c} zh-Hans"))
            }
            let kind = string(preference["type"])
            switch kind {
            case "text":
                if let fallback = preference["default"], !(fallback is String) {
                    issues.append(issue("\(path)/default", "\u{6587}\u{672c}\u{504f}\u{597d}\u{7684}\u{9ed8}\u{8ba4}\u{503c}\u{5fc5}\u{987b}\u{662f}\u{5b57}\u{7b26}\u{4e32}"))
                }
                if preference["data"] != nil {
                    issues.append(issue("\(path)/data", "\u{6587}\u{672c}\u{504f}\u{597d}\u{4e0d}\u{80fd}\u{6709}\u{9009}\u{9879}"))
                }
            case "boolean":
                if let fallback = preference["default"], !(fallback is Bool) {
                    issues.append(issue("\(path)/default", "\u{5f00}\u{5173}\u{504f}\u{597d}\u{7684}\u{9ed8}\u{8ba4}\u{503c}\u{5fc5}\u{987b}\u{662f}\u{5e03}\u{5c14}\u{503c}"))
                }
                if preference["data"] != nil {
                    issues.append(issue("\(path)/data", "\u{5f00}\u{5173}\u{504f}\u{597d}\u{4e0d}\u{80fd}\u{6709}\u{9009}\u{9879}"))
                }
            case "dropdown":
                let choices = preference["data"] as? [[String: Any]] ?? []
                if choices.isEmpty || choices.count > 16 {
                    issues.append(issue("\(path)/data", "\u{4e0b}\u{62c9}\u{6846}\u{5fc5}\u{987b}\u{6709} 1 \u{5230} 16 \u{4e2a}\u{9009}\u{9879}"))
                }
                var values = Set<String>()
                for (choiceOffset, choice) in choices.enumerated() {
                    let choiceValue = string(choice["value"])
                    if choiceValue.isEmpty || choiceValue.count > 64 {
                        issues.append(issue("\(path)/data/\(choiceOffset)/value", "\u{9009}\u{9879}\u{503c}\u{4e0d}\u{80fd}\u{4e3a}\u{7a7a}\u{6216}\u{8d85}\u{8fc7} 64 \u{4e2a}\u{5b57}\u{7b26}"))
                    } else if !values.insert(choiceValue).inserted {
                        issues.append(issue("\(path)/data", "\u{9009}\u{9879}\u{503c}\u{91cd}\u{590d}：\(choiceValue)"))
                    }
                    if localized(choice["title"]) == nil {
                        issues.append(issue("\(path)/data/\(choiceOffset)/title", "\u{6807}\u{9898}\u{5fc5}\u{987b}\u{540c}\u{65f6}\u{6709} en \u{548c} zh-Hans"))
                    }
                }
                if let fallback = preference["default"] {
                    guard let fallback = fallback as? String, values.contains(fallback) else {
                        issues.append(issue("\(path)/default", "\u{9ed8}\u{8ba4}\u{503c}\u{5fc5}\u{987b}\u{662f}\u{9009}\u{9879}\u{4e4b}\u{4e00}"))
                        break
                    }
                }
            default:
                issues.append(issue("\(path)/type", "\u{504f}\u{597d}\u{7c7b}\u{578b}\u{53ea}\u{80fd}\u{662f} text\u{3001}boolean \u{6216} dropdown"))
            }
        }
        return issues
    }

    private static func preference(_ value: [String: Any]) -> TerminalPluginPreference? {
        guard let name = value["name"] as? String,
              let kind = TerminalPluginPreference.Kind(rawValue: string(value["type"])),
              let title = localized(value["title"]) else { return nil }
        let choices = ((value["data"] as? [[String: Any]]) ?? []).compactMap { choice -> TerminalPluginPreference.Choice? in
            guard let title = localized(choice["title"]), let choiceValue = choice["value"] as? String else { return nil }
            return TerminalPluginPreference.Choice(title: title, value: choiceValue)
        }
        return TerminalPluginPreference(
            name: name,
            kind: kind,
            title: title,
            choices: choices,
            defaultBool: kind == .boolean ? value["default"] as? Bool : nil,
            defaultString: (kind == .text || kind == .dropdown) ? value["default"] as? String : nil
        )
    }

    private static func command(_ value: [String: Any]) -> TerminalPluginCommand? {
        guard let id = value["id"] as? String, let export = value["export"] as? String,
              let title = localized(value["title"]) else { return nil }
        let priority = min(max(value["priority"] as? Int ?? 0, 0), TerminalPluginCommand.maximumPriority)
        return TerminalPluginCommand(
            id: id,
            title: title,
            subtitle: localized(value["subtitle"]) ?? "",
            symbol: (value["symbol"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "puzzlepiece.extension",
            priority: priority,
            exportName: export
        )
    }

    private static func dependencyIssues(_ value: [String: Any]) -> [TerminalPluginIssue] {
        dependencyFields.flatMap { field -> [TerminalPluginIssue] in
            guard let dependencies = value[field] as? [String: Any] else { return [] }
            return dependencies.compactMap { name, spec in
                guard let spec = spec as? String,
                      remoteDependencyPrefixes.contains(where: { spec.hasPrefix($0) }) else { return nil }
                return issue("/\(field)/\(name)", "\u{4f9d}\u{8d56}\u{4e0d}\u{80fd}\u{4f7f}\u{7528} file:\u{3001}link: \u{6216} git \u{5730}\u{5740}")
            }
        }
    }

    private static func localized(_ value: Any?) -> String? {
        guard let text = value as? [String: Any],
              let english = text["en"] as? String, !english.isEmpty,
              let chinese = text["zh-Hans"] as? String, !chinese.isEmpty else { return nil }
        return Locale.preferredLanguages.first?.hasPrefix("zh") == true ? chinese : english
    }

    private static func string(_ value: Any?) -> String {
        (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func issue(_ path: String, _ message: String) -> TerminalPluginIssue {
        TerminalPluginIssue(path: path, message: message)
    }

    private struct ParsedVersion {
        let major: Int
        let minor: Int
        let patch: Int
        let rc: Int?
    }

    private static func parseVersion(_ value: String) -> ParsedVersion? {
        let range = NSRange(value.startIndex..., in: value)
        guard let match = versionPattern.firstMatch(in: value, range: range), match.numberOfRanges == 5 else { return nil }
        func part(_ index: Int) -> String? {
            let part = match.range(at: index)
            guard part.location != NSNotFound, let range = Range(part, in: value) else { return nil }
            return String(value[range])
        }
        guard let major = part(1).flatMap(Int.init),
              let minor = part(2).flatMap(Int.init),
              let patch = part(3).flatMap(Int.init) else { return nil }
        return ParsedVersion(major: major, minor: minor, patch: patch, rc: part(4).flatMap(Int.init))
    }

    private static func matches(_ expression: NSRegularExpression, _ value: String) -> Bool {
        let range = NSRange(value.startIndex..., in: value)
        return expression.firstMatch(in: value, range: range)?.range == range
    }

    private static func compare(_ left: ParsedVersion, _ right: ParsedVersion) -> Int {
        let byNumber = left.major - right.major
        if byNumber != 0 { return byNumber }
        let byMinor = left.minor - right.minor
        if byMinor != 0 { return byMinor }
        let byPatch = left.patch - right.patch
        if byPatch != 0 { return byPatch }
        if left.rc == right.rc { return 0 }
        if left.rc == nil { return 1 }
        if right.rc == nil { return -1 }
        return (left.rc ?? 0) - (right.rc ?? 0)
    }
}
