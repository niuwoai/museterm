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
  }]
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
