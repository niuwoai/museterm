import Foundation

enum PlaybookDraftError: LocalizedError, Equatable {
    case empty, incomplete, sensitive, busy
    case field(String)

    var errorDescription: String? {
        switch self {
        case .empty: return L10n.string("automation.playbook.error.empty_response")
        case .incomplete: return L10n.string("automation.playbook.error.incomplete")
        case .sensitive: return L10n.string("automation.playbook.error.sensitive")
        case .busy: return L10n.string("automation.playbook.error.inbox_full")
        case .field(let field): return L10n.format("automation.playbook.error.field", field)
        }
    }
}

/// Track only values supplied by this editor. Saved and imported playbooks already have commands.
struct PlaybookGeneratedMetadata {
    private var automaticTitle: String?
    private var automaticSummary: String?

    init(initial: TerminalAutomationPlaybook) {
        if initial.steps.count == 1, initial.steps.first?.command.isEmpty == true {
            automaticTitle = initial.title
        }
    }

    mutating func apply(_ generated: TerminalAutomationPlaybook, to draft: inout TerminalAutomationPlaybook) {
        if draft.title.isEmpty || draft.title == automaticTitle {
            draft.title = generated.title
            automaticTitle = generated.title
        } else {
            automaticTitle = nil
        }
        if draft.summary.isEmpty || draft.summary == automaticSummary {
            draft.summary = generated.summary
            automaticSummary = generated.summary
        } else {
            automaticSummary = nil
        }
    }
}

/// Both sources create new, unexecuted documents. Only MCP may suggest explicit targets.
enum PlaybookDraft {
    enum Source { case assistant, mcp }
    static let maxTargets = 64
    static let maxDelay = 300_000
    static let maxBytes = 256 * 1024
    // MCPHTTPJSON uses Double. Past this point even adjacent integer IDs may decode identically.
    private static let maxSafeInteger = Double((Int64(1) << 53) - 1)

    static func make(_ json: MCPHTTPJSON, source: Source, now: Date = Date(), defaultTitle: String? = nil) throws -> TerminalAutomationPlaybook {
        guard case .object(let fields) = json else { throw TerminalAutomationPlaybookError.invalidAIResponse }
        if source == .mcp {
            guard Set(fields.keys).isSubset(of: ["title", "summary", "variables", "steps", "targets", "tags"]) else {
                throw PlaybookDraftError.field("playbook")
            }
        }
        guard case .array(let items) = fields["steps"], !items.isEmpty else {
            throw TerminalAutomationPlaybookError.invalidAIResponse
        }
        guard items.count <= TerminalAutomationPlaybook.maxSteps else {
            throw TerminalAutomationPlaybookError.tooManySteps(TerminalAutomationPlaybook.maxSteps)
        }
        let steps = try items.enumerated().map { index, item in
            try step(item, index: index, source: source)
        }
        var variables: [String: String] = [:]
        if let raw = fields["variables"], !(source == .assistant && raw == .null) {
            guard case .object(let values) = raw, values.count <= TerminalAutomationPlaybook.maxVariableCount else {
                throw PlaybookDraftError.field("variables")
            }
            for (key, value) in values {
                let text: String
                switch value {
                case .string(let string): text = string
                case .number(let number) where source == .assistant && abs(number) <= maxSafeInteger:
                    text = NSNumber(value: number).stringValue
                case .bool(let flag) where source == .assistant: text = String(flag)
                default: throw PlaybookDraftError.field("variables")
                }
                guard key.range(of: #"\A[A-Za-z_][A-Za-z0-9_]*\z"#, options: .regularExpression) != nil,
                      !text.contains(where: \.isNewline), !text.contains("{{") else {
                    throw PlaybookDraftError.field("variables")
                }
                if key.range(of: PlaybookDraftTool.sensitiveVariablePattern, options: .regularExpression) != nil {
                    throw PlaybookDraftError.sensitive
                }
                try checkText("\(key)=\(text)")
                variables[key] = text
            }
        }
        var targets: [TerminalAutomationPlaybookTarget] = [.selectedTab]
        if source == .mcp, let raw = fields["targets"] {
            guard case .array(let list) = raw, (1...maxTargets).contains(list.count) else {
                throw PlaybookDraftError.field("targets")
            }
            targets = try list.map { item in
                guard case .object(let target) = item, Set(target.keys).isSubset(of: ["kind", "value"]) else {
                    throw PlaybookDraftError.field("targets")
                }
                if item["kind"] == .string("selected_tab"), item["value"] == nil { return .selectedTab }
                guard let value = item["value"]?.string, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw PlaybookDraftError.field("targets.value")
                }
                try checkText(value)
                if item["kind"] == .string("ssh_profile_name") { return .sshProfileName(value) }
                if item["kind"] == .string("ssh_profile"), let id = UUID(uuidString: value) { return .sshProfile(id) }
                throw PlaybookDraftError.field("targets.kind")
            }
        }
        var tags: [String] = []
        if source == .mcp, let raw = fields["tags"] {
            guard case .array(let items) = raw, items.count <= TerminalShortcutTag.maxCount else { throw PlaybookDraftError.field("tags") }
            tags = try items.map { try string($0, field: "tags", source: source) }
            guard tags.allSatisfy({ $0.count <= TerminalShortcutTag.maxLength }) else { throw PlaybookDraftError.field("tags") }
        }
        var title = try string(fields["title"], field: "title", source: source).trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty && source == .assistant { title = defaultTitle ?? TerminalAutomationPlaybook.blank().title }
        let summary = try string(fields["summary"], field: "summary", source: source)
        if source == .mcp && summary.count > 600 { throw PlaybookDraftError.field("summary") }
        let draft = TerminalAutomationPlaybook(title: title, summary: summary, createdAt: now, updatedAt: now,
                                               targets: targets, variables: variables, steps: steps, tags: tags)
        try draft.validate()
        let candidate = draft.normalized.withDefaultStepNames()
        for step in candidate.steps { try checkText(candidate.renderedCommand(step.command)) }
        return candidate
    }

    private static func step(_ item: MCPHTTPJSON, index: Int, source: Source) throws -> TerminalAutomationPlaybookStep {
        let path = "steps[\(index)]"
        if source == .assistant, let command = item.string {
            try checkText(command)
            return TerminalAutomationPlaybookStep(command: command)
        }
        guard case .object(let fields) = item, let command = item["command"]?.string else {
            throw PlaybookDraftError.field("\(path).command")
        }
        if source == .mcp, !Set(fields.keys).isSubset(of: ["name", "command", "delayMilliseconds", "continueOnError"]) {
            throw PlaybookDraftError.field(path)
        }
        try checkText(command)
        let name = try string(item["name"], field: "\(path).name", source: source)
        if source == .mcp && name.count > 80 { throw PlaybookDraftError.field("\(path).name") }
        var delay = 0
        if let raw = item["delayMilliseconds"] ?? item["delay_milliseconds"], !(source == .assistant && raw == .null) {
            let number: Int?
            switch raw {
            case .number(let value): number = Int(exactly: value)
            case .string(let value) where source == .assistant: number = Int(value)
            default: number = nil
            }
            guard let number, (0...maxDelay).contains(number) else { throw PlaybookDraftError.field("\(path).delayMilliseconds") }
            delay = number
        }
        var ignoreErrors = false
        if let raw = item["continueOnError"] ?? item["continue_on_error"], !(source == .assistant && raw == .null) {
            switch raw {
            case .bool(let value): ignoreErrors = value
            case .string(let value) where source == .assistant && Bool(value.lowercased()) != nil:
                ignoreErrors = value.lowercased() == "true"
            default: throw PlaybookDraftError.field("\(path).continueOnError")
            }
        }
        return TerminalAutomationPlaybookStep(name: name, command: command, delayMilliseconds: delay, continueOnError: ignoreErrors)
    }

    private static func string(_ value: MCPHTTPJSON?, field: String, source: Source) throws -> String {
        guard let value, !(value == .null && source == .assistant) else { return "" }
        guard let text = value.string else { throw PlaybookDraftError.field(field) }
        try checkText(text)
        return text
    }

    private static func checkText(_ text: String) throws {
        guard !TerminalSecretBoundary.containsCredential(text), !text.contains(TerminalSecretBoundary.marker) else {
            throw PlaybookDraftError.sensitive
        }
        guard !text.unicodeScalars.contains(where: { $0.value < 32 && $0 != "\n" && $0 != "\t" || $0.value == 127 }) else {
            throw PlaybookDraftError.field("playbook")
        }
    }
}
