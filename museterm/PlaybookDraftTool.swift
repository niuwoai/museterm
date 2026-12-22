import Combine
import Foundation

/// One schema for both the installed Ruby stdio server and the native HTTP catalog.
nonisolated enum PlaybookDraftTool {
    static let action = "submit_playbook_draft"
    // Shared with the generated Ruby CLI so sensitive variable names are rejected before file transport.
    static let sensitiveVariablePattern = #"(?i)\A(?:[a-z0-9_]+_)?(?:api_?key|(?:access_?|refresh_?|auth_?)?token|secret|private_?key|pass(?:word|wd)|pwd)\z"#
    static let description = "Submit a new terminal playbook for local review under Recordings > Automation Playbooks. Does not save, replace, or run anything. Requires paired write access or playbook.draft permission with writes enabled. Never send credentials."
    static let inputSchema = #"""
    {
      "type":"object", "additionalProperties":false, "required":["title","steps"],
      "properties":{
        "title":{"type":"string","minLength":1,"maxLength":80},
        "summary":{"type":"string","maxLength":600},
        "variables":{"type":"object","maxProperties":32,"propertyNames":{"pattern":"^[A-Za-z_][A-Za-z0-9_]*$"},
          "additionalProperties":{"type":"string"},"description":"Single-line strings referenced as {{name}}. No nested references."},
        "tags":{"type":"array","maxItems":8,"items":{"type":"string","maxLength":24}},
        "targets":{"type":"array","minItems":1,"maxItems":64,
          "description":"Omit for the selected tab. Use saved SSH profile UUIDs or unique profile names/hosts. Unresolved targets require local review.",
          "items":{"type":"object","additionalProperties":false,"required":["kind"],"properties":{
            "kind":{"type":"string","enum":["selected_tab","ssh_profile","ssh_profile_name"]},
            "value":{"type":"string","minLength":1,"description":"Required for SSH. Omit for selected_tab."}
          }}},
        "steps":{"type":"array","minItems":1,"maxItems":64,"items":{
          "type":"object","additionalProperties":false,"required":["command"],"properties":{
            "name":{"type":"string","maxLength":80},
            "command":{"type":"string","minLength":1,"description":"Shell command, up to 16 KiB after substitution."},
            "delayMilliseconds":{"type":"integer","minimum":0,"maximum":300000,"description":"Wait before this step, ignored on the first step."},
            "continueOnError":{"type":"boolean","description":"Ansible export only."}
          }}}
      }
    }
    """#

    static let schema: MCPHTTPJSON = {
        do { return try JSONDecoder().decode(MCPHTTPJSON.self, from: Data(inputSchema.utf8)) }
        catch { preconditionFailure("Invalid playbook tool schema") }
    }()
}

/// A bridge owns the inbox even when its sidebar is hidden. No disk writes or terminal access.
@MainActor
final class PlaybookDraftInbox: ObservableObject {
    static let capacity = 8
    @Published private(set) var drafts: [TerminalAutomationPlaybook] = []

    func remove(_ id: UUID) { drafts.removeAll { $0.id == id } }

    func enqueue(_ draft: TerminalAutomationPlaybook) throws {
        guard drafts.count < Self.capacity else { throw PlaybookDraftError.busy }
        drafts.append(draft)
    }

    func submit(_ request: TerminalToolRequest, snapshotSequence: Int) -> TerminalToolResponse {
        func response(_ error: String? = nil) -> TerminalToolResponse {
            TerminalToolResponse(id: request.id, ok: error == nil, snapshotSequence: snapshotSequence,
                                 action: PlaybookDraftTool.action,
                                 message: error == nil ? L10n.string("automation.playbook.mcp.received") : nil,
                                 error: error)
        }
        guard let deadline = request.expiresAt, deadline > Date().timeIntervalSince1970 else {
            return response(L10n.string("tools.error.request_expired"))
        }
        guard drafts.count < Self.capacity else { return response(PlaybookDraftError.busy.localizedDescription) }
        do {
            guard let payload = request.playbookRequest, try JSONEncoder().encode(payload).count <= PlaybookDraft.maxBytes else {
                return response(PlaybookDraftError.field("playbook").localizedDescription)
            }
            let draft = try PlaybookDraft.make(payload, source: .mcp)
            guard deadline > Date().timeIntervalSince1970 else { return response(L10n.string("tools.error.request_expired")) }
            drafts.append(draft)
            return response()
        } catch PlaybookDraftError.sensitive {
            return response(TerminalSecretBoundary.rejectionCode)
        } catch {
            return response(error.localizedDescription)
        }
    }
}
