import Foundation

enum TerminalSecretCLI {
    static let script = #"""
SECRET_GENERATION_TIMEOUT = 35.0
SECRET_INTERACTION_TIMEOUT = 120.0
SECRET_REDACTION = "[REDACTED]"
SECRET_PLAINTEXT_REJECTION_GUIDANCE = "secret_plaintext_rejected: Plaintext credentials cannot be sent via send_text or ordinary tool inputs. Do NOT ask the user to paste secrets in chat or run the command manually. Instead: (1) call secret_list to find an existing muse-secret-ref:<uuid>, or call secret_request(name, purpose) so the user can select/enter/generate the secret inside MuseTerm; (2) call secret_run_in_tab(tab, command, bindings) with {{PLACEHOLDER}} slots so MuseTerm shows the user the command for approval and injects the secret safely without exposing plaintext to the agent."
SECRET_MANAGED_PATTERN = /\#(TerminalSecretBoundary.managedPattern)/
SECRET_QUOTED_ASSIGNMENT_PATTERN = /\#(TerminalSecretBoundary.quotedAssignmentPattern)/
SECRET_COMMON_PATTERNS = [
  [/(?m)-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----/, SECRET_REDACTION],
  [/(authorization:\s*bearer\s+)[A-Za-z0-9._~+\/=-]+/i, '\1' + SECRET_REDACTION],
  [/((?:^|[^A-Za-z0-9])(?:api[_-]?key|token|secret|password|passwd|pwd)\b["']?\s*[:=]\s*)['"]?[^'"\s]+['"]?/i, '\1' + SECRET_REDACTION],
  [/(^|\s)(--(?:api[_-]?key|token|secret|password|passwd|pwd)(?:=|\s+))['"]?[^'"\s]+['"]?/i, '\1\2' + SECRET_REDACTION],
  [/\b([a-z][a-z0-9+.-]*:\/\/[^\/\s:@]+:)[^@\s\/]+(@)/i, '\1' + SECRET_REDACTION + '\2'],
  [/\b(?:AKIA|ASIA)[0-9A-Z]{16}\b|\b(?:gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{20,})\b/, SECRET_REDACTION],
  [/\b(?:(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}|AIza[0-9A-Za-z_-]{35}|npm_[A-Za-z0-9]{36}|xox[baprs]-[A-Za-z0-9-]{20,}|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,})\b/, SECRET_REDACTION]
].freeze
SECRET_SLOT_NAME_PATTERN = /\A[A-Za-z_][A-Za-z0-9_-]{0,63}\z/
SECRET_REF_PATTERN = /\Amuse-secret-ref:[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/
SECRET_ENCODINGS = %w[raw json_string base64 shell_single].freeze

def redact_tool_text(text)
  initial = text.scrub.gsub(SECRET_MANAGED_PATTERN, SECRET_REDACTION)
  initial = initial.gsub(SECRET_QUOTED_ASSIGNMENT_PATTERN, '\1\2' + SECRET_REDACTION + '\2')
  SECRET_COMMON_PATTERNS.reduce(initial) { |value, (pattern, replacement)| value.gsub(pattern, replacement) }
end

def redact_tool_payload(value)
  case value
  when String then redact_tool_text(value)
  when Array then value.map { |item| redact_tool_payload(item) }
  when Hash then value.transform_values { |item| redact_tool_payload(item) }
  else value
  end
end

def redact_tool_result_text(text)
  if text.lstrip.start_with?('{', '[')
    begin
      payload = JSON.parse(text)
      safe = redact_tool_payload(payload)
      return safe == payload ? text : JSON.pretty_generate(safe)
    rescue JSON::ParserError
      # Visible terminal text may look like JSON without being valid JSON.
    end
  end
  redact_tool_text(text)
end

def placeholder_safe_command_text(command, declared_slots)
  return command if declared_slots.nil? || declared_slots.empty?
  escaped = declared_slots.map { |slot| Regexp.escape(slot.to_s) }.reject(&:empty?).sort_by { |s| -s.length }
  return command if escaped.empty?
  token = "\\{\\{(?:#{escaped.join('|')})\\}\\}"
  patterns = [
    /(?:["']?[A-Za-z0-9_.-]*(?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|passwd|pwd)[A-Za-z0-9_.-]*["']?\s*[:=]\s*)(["'])\s*#{token}\s*\1/i,
    /(?:--?[A-Za-z0-9_.-]*(?:api[_-]?key|token|secret|password|passwd|pwd)[A-Za-z0-9_.-]*(?:=|\s+)|[A-Za-z0-9_.-]*(?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|passwd|pwd)[A-Za-z0-9_.-]*\s*[:=]\s*)#{token}/i,
    /authorization\s*:\s*bearer\s+#{token}/i,
    /([a-z][a-z0-9+.-]*:\/\/[^\/\s:@]+:)#{token}@/i,
    /#{token}/
  ]
  patterns.reduce(command.to_s.dup) { |acc, pat| acc.gsub(pat, "[SLOT]") }
end

def validate_tool_payload_for_disk!(payload)
  content = payload.reject { |key, _| key == "authToken" }
  if content["action"] == "secret_run_in_tab" && content["secretCommand"].is_a?(String) && content["secretBindings"].is_a?(Hash)
    content = content.merge(
      "secretCommand" => placeholder_safe_command_text(content["secretCommand"], content["secretBindings"].keys)
    )
  end
  bytes = content["bytes"]
  raw_text = bytes.pack("C*").force_encoding(Encoding::UTF_8) if bytes.is_a?(Array) && bytes.all? { |byte| byte.is_a?(Integer) && (0..255).cover?(byte) }
  if redact_tool_payload(content) != content || (raw_text && redact_tool_text(raw_text) != raw_text)
    raise SECRET_PLAINTEXT_REJECTION_GUIDANCE
  end
end

def secret_mcp_tools
  [{
    "name" => "secret_list",
    "description" => "List secret names and opaque references (muse-secret-ref:<uuid>) stored in MuseTerm's local vault. Never returns secret values. Call this first when a task needs credentials, API keys, passwords, or Kubernetes secrets.",
    "inputSchema" => {"type" => "object", "additionalProperties" => false,
      "properties" => {
        "query" => {"type" => "string", "maxLength" => 64, "description" => "Optional case-insensitive substring filter on secret name."}
      }}
  }, {
    "name" => "secret_request",
    "description" => "Ask the user inside MuseTerm to provide a secret by selecting an existing vault entry, pasting/entering an external value, or generating a random one. Returns only {status, name, reference} (muse-secret-ref:<uuid>); the agent never sees or submits plaintext. Use this instead of asking the user to paste secrets into chat.",
    "inputSchema" => {"type" => "object", "additionalProperties" => false, "required" => ["name"],
      "properties" => {
        "name" => {"type" => "string", "minLength" => 1, "maxLength" => 64, "description" => "Suggested secret label, e.g. SSO_CLIENT_SECRET."},
        "purpose" => {"type" => "string", "maxLength" => 200, "description" => "Short explanation shown to the user inside MuseTerm explaining why this secret is needed."}
      }}
  }, {
    "name" => "secret_run_in_tab",
    "description" => "Execute a command containing {{PLACEHOLDER}} secret slots in an owned terminal tab (local or SSH) without exposing plaintext to the agent. MuseTerm shows the user the target tab and full command template with highlighted secret names for explicit approval, reads the bound vault secrets via Touch ID, injects them safely into the terminal, and dynamically redacts those secret values from all future screen/history/command reads. Never send plaintext secrets via send_text; use secret_list/secret_request + secret_run_in_tab instead.",
    "inputSchema" => {"type" => "object", "additionalProperties" => false, "required" => ["tab", "command", "bindings"],
      "properties" => {
        "tab" => {"type" => "string", "description" => "Explicit tab UUID from list_tabs (takeover_tab required first)."},
        "command" => {"type" => "string", "minLength" => 1, "maxLength" => 16384, "description" => "Command template with {{SLOT}} placeholders, e.g. kubectl -n tbcompat patch secret tbcompat-sso --type=merge -p '{\"stringData\":{\"SSO_CLIENT_SECRET\":\"{{SSO_CLIENT_SECRET}}\"}}'."},
        "bindings" => {
          "type" => "object",
          "description" => "Map each placeholder slot name to either a 'muse-secret-ref:<uuid>' string or {reference: 'muse-secret-ref:<uuid>', encoding: 'raw'|'json_string'|'base64'|'shell_single'}."
        },
        "submit" => {"type" => "boolean", "default" => true, "description" => "When true (default), appends a single Enter (CR) atomically to execute the command."},
        "purpose" => {"type" => "string", "maxLength" => 200, "description" => "Optional short explanation displayed in MuseTerm's approval dialog."}
      }}
  }, {
    "name" => "secret_generate",
    "description" => "Ask the user to generate a new random secret in the local MuseTerm vault. The user confirms with Touch ID. Returns a reference only. Never pass or request a secret value.",
    "inputSchema" => {"type" => "object", "additionalProperties" => false, "required" => ["name"],
      "properties" => {"name" => {"type" => "string", "minLength" => 1, "maxLength" => 64}}}
  }, {
    "name" => "secret_use",
    "description" => "Run a locally registered operation template with secret references bound to its declared slots. The agent never supplies or receives secret values. MuseTerm shows a value-free confirmation and delivers the secret over a protected channel. Undeclared parameters or slots are rejected.",
    "inputSchema" => {"type" => "object", "additionalProperties" => false, "required" => ["tab", "profileID"],
      "properties" => {
        "tab" => {"type" => "string", "description" => "stable tab UUID"},
        "profileID" => {"type" => "string", "description" => "registered operation template UUID"},
        "parameters" => {"type" => "object", "description" => "template-declared non-secret parameters"},
        "bindings" => {"type" => "object", "description" => "template slot name to muse-secret-ref UUID reference"}
      }}
  }, {
    "name" => "secret_capture_kubernetes",
    "description" => "Request one explicitly named Kubernetes Secret field from an already logged-in tab. Returns only a local reference or a fixed error. Never returns the value, and never lists or batches secrets.",
    "inputSchema" => {"type" => "object", "additionalProperties" => false,
      "required" => ["tab", "context", "namespace", "resourceName", "dataKey", "destinationName"],
      "properties" => {
        "tab" => {"type" => "string"}, "context" => {"type" => "string"},
        "namespace" => {"type" => "string"}, "resourceName" => {"type" => "string"},
        "dataKey" => {"type" => "string"}, "destinationName" => {"type" => "string"}
      }}
  }]
end

def secret_list_tool(args)
  args ||= {}
  raise "invalid_secret_request" unless args.is_a?(Hash) && (args.keys - ["query"]).empty?
  query = args["query"]
  if !query.nil?
    raise "invalid_secret_request" unless query.is_a?(String) && query.length <= 64 && !query.match?(/[[:cntrl:]]/)
    raise SECRET_PLAINTEXT_REJECTION_GUIDANCE if redact_tool_text(query) != query
    query = query.strip
  end
  response = send_request(action: "secret_list", secret_query: (query && !query.empty? ? query : nil), timeout_seconds: 5.0)
  raise(response["error"] || "secret_list_failed") unless response["ok"]
  {"secrets" => response["secrets"] || []}
end

def secret_request_tool(args)
  raise "invalid_secret_request" unless args.is_a?(Hash)
  raise "invalid_secret_request" unless (args.keys - %w[name purpose]).empty?
  raise "invalid_secret_name" unless args["name"].is_a?(String)
  name = args["name"].strip
  raise "invalid_secret_name" if name.empty? || name.length > 64 || name.match?(/[[:cntrl:]]/)
  raise SECRET_PLAINTEXT_REJECTION_GUIDANCE if redact_tool_text(name) != name
  purpose = args["purpose"]
  if !purpose.nil?
    raise "invalid_secret_request" unless purpose.is_a?(String) && purpose.length <= 200 && !purpose.match?(/[[:cntrl:]]/)
    raise SECRET_PLAINTEXT_REJECTION_GUIDANCE if redact_tool_text(purpose) != purpose
    purpose = purpose.strip
  end
  response = send_request(
    action: "secret_request",
    secret_name: name,
    secret_purpose: (purpose && !purpose.empty? ? purpose : nil),
    timeout_seconds: SECRET_INTERACTION_TIMEOUT
  )
  raise(response["error"] || "secret_request_failed") unless response["ok"]
  reference = response["secretReference"]
  raise "invalid_secret_response" unless reference.is_a?(String) && reference.match?(SECRET_REF_PATTERN)
  {
    "status" => response["secretOperationStatus"] || "selected",
    "name" => response["secretName"] || name,
    "reference" => reference
  }
end

def secret_run_in_tab_tool(args)
  raise "invalid_secret_command" unless args.is_a?(Hash)
  allowed = %w[tab command bindings submit purpose]
  raise "invalid_secret_command" unless (args.keys - allowed).empty?
  tab = args["tab"].to_s.strip
  raise "Use an explicit tab UUID from list_tabs for secret_run_in_tab." unless tab.match?(/\A[0-9a-fA-F-]{36}\z/)
  command = args["command"]
  raise "invalid_secret_command" unless command.is_a?(String) && !command.empty? && command.bytesize <= 16_384 && !command.include?("\0")
  raw_bindings = args["bindings"]
  raise "invalid_secret_binding" unless raw_bindings.is_a?(Hash) && !raw_bindings.empty? && raw_bindings.length <= 8
  bindings = {}
  encodings = {}
  raw_bindings.each do |slot, spec|
    raise "invalid_secret_binding" unless slot.is_a?(String) && slot.match?(SECRET_SLOT_NAME_PATTERN)
    if spec.is_a?(String)
      reference = spec.strip.downcase
      encoding = "raw"
    elsif spec.is_a?(Hash) && (spec.keys - %w[reference encoding]).empty? && spec["reference"].is_a?(String)
      reference = spec["reference"].strip.downcase
      encoding = (spec["encoding"] || "raw").to_s.strip
    else
      raise "invalid_secret_binding"
    end
    raise "invalid_secret_binding" unless reference.match?(SECRET_REF_PATTERN)
    raise "invalid_secret_binding" unless SECRET_ENCODINGS.include?(encoding)
    bindings[slot] = reference
    encodings[slot] = encoding unless encoding == "raw"
  end
  submit = args.key?("submit") ? args["submit"] : true
  raise "invalid_secret_command" unless submit == true || submit == false
  purpose = args["purpose"]
  if !purpose.nil?
    raise "invalid_secret_command" unless purpose.is_a?(String) && purpose.length <= 200 && !purpose.match?(/[[:cntrl:]]/)
    raise SECRET_PLAINTEXT_REJECTION_GUIDANCE if redact_tool_text(purpose) != purpose
    purpose = purpose.strip
  end
  used_slots = command.scan(/\{\{([A-Za-z_][A-Za-z0-9_-]{0,63})\}\}/).flatten.uniq.sort
  raise "invalid_secret_binding" if used_slots.empty? || used_slots != bindings.keys.sort
  safe_cmd = placeholder_safe_command_text(command, bindings.keys)
  raise SECRET_PLAINTEXT_REJECTION_GUIDANCE if redact_tool_text(safe_cmd) != safe_cmd

  response = send_request(
    action: "secret_run_in_tab",
    tab: tab,
    secret_command: command,
    secret_bindings: bindings,
    secret_slot_encodings: (encodings.empty? ? nil : encodings),
    submit: submit,
    secret_purpose: (purpose && !purpose.empty? ? purpose : nil),
    timeout_seconds: SECRET_INTERACTION_TIMEOUT
  )
  raise(response["error"] || "secret_run_failed") unless response["ok"]
  {
    "status" => response["secretOperationStatus"] || "sent",
    "tab" => response["tabID"] || tab,
    "submitted" => response["submitted"] == true,
    "bindingsUsed" => response["secretBindingsUsed"] || bindings.keys.sort,
    "redactedCommand" => response["secretRedactedCommand"]
  }.compact
end

def secret_use_tool(args)
  raise "invalid_secret_operation" unless args.is_a?(Hash)
  allowed = %w[tab profileID parameters bindings]
  raise "invalid_secret_operation" unless (args.keys - allowed).empty?
  tab, profile = args["tab"], args["profileID"]
  raise "invalid_secret_operation" unless tab.is_a?(String) && profile.is_a?(String)
  raise "invalid_secret_operation" unless profile.match?(/\A[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\z/)
  parameters = args["parameters"] || {}
  bindings = args["bindings"] || {}
  raise "invalid_secret_operation" unless parameters.is_a?(Hash) && bindings.is_a?(Hash)
  bindings.each_value do |reference|
    raise "invalid_secret_binding" unless reference.is_a?(String) && reference.match?(SECRET_REF_PATTERN)
  end
  response = send_request(action: "secret_use", tab: tab, profile_id: profile,
    operation_arguments: parameters, secret_bindings: bindings, timeout_seconds: 90)
  raise(response["error"] || "secret_operation_failed") unless response["ok"]
  {"status" => response["secretOperationStatus"], "fields" => response["secretOperationFields"]}.compact
end

def secret_capture_tool(args)
  raise "invalid_secret_operation" unless args.is_a?(Hash)
  allowed = %w[tab context namespace resourceName dataKey destinationName]
  raise "invalid_secret_operation" unless args.keys.sort == allowed.sort
  name = args["destinationName"]
  raise SECRET_PLAINTEXT_REJECTION_GUIDANCE if redact_tool_text(name.to_s) != name.to_s
  response = send_request(action: "secret_capture_kubernetes", tab: args["tab"],
    capture_request: args.slice(*allowed), timeout_seconds: 60)
  raise(response["error"] || "secret_capture_failed") unless response["ok"]
  {"status" => "stored", "reference" => response["secretReference"]}
end

def secret_generate_tool(args)
  raise "invalid_secret_name" unless args.is_a?(Hash) && args.keys == ["name"] && args["name"].is_a?(String)
  name = args["name"].strip
  raise "invalid_secret_name" if name.empty? || name.length > 64 || name.match?(/[[:cntrl:]]/)
  raise SECRET_PLAINTEXT_REJECTION_GUIDANCE if redact_tool_text(name) != name
  response = send_request(action: "secret_generate", secret_name: name, timeout_seconds: SECRET_GENERATION_TIMEOUT)
  raise(response["error"] || "secret_generation_failed") unless response["ok"]
  reference = response["secretReference"]
  raise "invalid_secret_response" unless reference.is_a?(String) && reference.match?(SECRET_REF_PATTERN)
  {"status" => "created", "reference" => reference}
end

def command_secret(args)
  case args.first
  when "list"
    raise "Usage: museterm secret list [QUERY]" if args.length > 2
    print_json(secret_list_tool(args.length == 2 ? {"query" => args[1]} : {}))
  when "generate"
    raise "Usage: museterm secret generate NAME" unless args.length == 2
    print_json(secret_generate_tool({"name" => args[1]}))
  else
    raise "Usage: museterm secret <list [QUERY] | generate NAME>"
  end
end
"""#
}