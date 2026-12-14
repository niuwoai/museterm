import Foundation

enum TerminalSecretCLI {
    static let script = #"""
SECRET_GENERATION_TIMEOUT = 35.0
SECRET_REDACTION = "[REDACTED]"
SECRET_MANAGED_PATTERN = /\#(TerminalSecretBoundary.managedPattern)/
SECRET_QUOTED_ASSIGNMENT_PATTERN = /\#(TerminalSecretBoundary.quotedAssignmentPattern)/
SECRET_COMMON_PATTERNS = [
  [/(?m)-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----/, SECRET_REDACTION],
  [/(authorization:\s*bearer\s+)[A-Za-z0-9._~+\/=-]+/i, '\1' + SECRET_REDACTION],
  [/\b((?:api[_-]?key|token|secret|password|passwd|pwd)\s*[:=]\s*)['"]?[^'"\s]+['"]?/i, '\1' + SECRET_REDACTION],
  [/(^|\s)(--(?:api[_-]?key|token|secret|password|passwd|pwd)(?:=|\s+))['"]?[^'"\s]+['"]?/i, '\1\2' + SECRET_REDACTION],
  [/\b([a-z][a-z0-9+.-]*:\/\/[^\/\s:@]+:)[^@\s\/]+(@)/i, '\1' + SECRET_REDACTION + '\2'],
  [/\b(?:AKIA|ASIA)[0-9A-Z]{16}\b|\b(?:gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{20,})\b/, SECRET_REDACTION],
  [/\b(?:(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}|AIza[0-9A-Za-z_-]{35}|npm_[A-Za-z0-9]{36}|xox[baprs]-[A-Za-z0-9-]{20,}|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,})\b/, SECRET_REDACTION]
].freeze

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

def validate_tool_payload_for_disk!(payload)
  content = payload.reject { |key, _| key == "authToken" }
  bytes = content["bytes"]
  raw_text = bytes.pack("C*").force_encoding(Encoding::UTF_8) if bytes.is_a?(Array) && bytes.all? { |byte| byte.is_a?(Integer) && (0..255).cover?(byte) }
  if redact_tool_payload(content) != content || (raw_text && redact_tool_text(raw_text) != raw_text)
    raise "secret_plaintext_rejected"
  end
end

def secret_mcp_tools
  [{
    "name" => "secret_generate",
    "description" => "Ask the user to generate a secret in the local MuseTerm vault. The user confirms with Touch ID. Return a reference only. Never pass or request a secret value.",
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
    raise "invalid_secret_binding" unless reference.is_a?(String) &&
      reference.match?(/\Amuse-secret-ref:[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/)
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
  raise "secret_plaintext_rejected" if redact_tool_text(name.to_s) != name.to_s
  response = send_request(action: "secret_capture_kubernetes", tab: args["tab"],
    capture_request: args.slice(*allowed), timeout_seconds: 60)
  raise(response["error"] || "secret_capture_failed") unless response["ok"]
  {"status" => "stored", "reference" => response["secretReference"]}
end

def secret_generate_tool(args)
  raise "invalid_secret_name" unless args.is_a?(Hash) && args.keys == ["name"] && args["name"].is_a?(String)
  name = args["name"].strip
  raise "invalid_secret_name" if name.empty? || name.length > 64 || name.match?(/[[:cntrl:]]/)
  raise "secret_plaintext_rejected" if redact_tool_text(name) != name
  response = send_request(action: "secret_generate", secret_name: name, timeout_seconds: SECRET_GENERATION_TIMEOUT)
  raise(response["error"] || "secret_generation_failed") unless response["ok"]
  reference = response["secretReference"]
  raise "invalid_secret_response" unless reference.is_a?(String) && reference.match?(/\Amuse-secret-ref:[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/)
  {"status" => "created", "reference" => reference}
end

def command_secret(args)
  raise "Usage: museterm secret generate NAME" unless args.length == 2 && args.first == "generate"
  print_json(secret_generate_tool({"name" => args.last}))
end
"""#
}
