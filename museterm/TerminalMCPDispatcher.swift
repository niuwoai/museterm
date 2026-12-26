import Foundation

enum TerminalMCPDispatcher {
    static let script = #"""
MOBILE_CONTROL_TOOLS = %w[
  help
  skill
  list_tabs
  read_screen
  read_history
  read_commands
  wait_tab
  get_agent_state
  bind_agent
  takeover_tab
  renew_tab_control
  resume_tab_control
  release_tab
  send_text
  send_key
].freeze
MOBILE_DIRECT_TOOLS = %w[create_mobile_tab].freeze
MOBILE_TAB_UUID_PATTERN = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i

def explicit_new_mobile_tab_uuid(value)
  raise "Use an explicit tab UUID from list_tabs." unless value.is_a?(String) && value.match?(MOBILE_TAB_UUID_PATTERN)
  value
end

def explicit_mobile_tab_uuid(value, state = nil)
  raise "Use an explicit tab UUID or 4-char shortID from list_tabs." unless value.is_a?(String)
  cleaned = value.strip
  return cleaned if cleaned.match?(MOBILE_TAB_UUID_PATTERN)
  if (short_id = normalized_tab_short_id(cleaned))
    resolved = resolve_tab_uuid_by_short_id(short_id, state || read_fresh_state(max_age: 0.25))
    return resolved if resolved
  end
  raise "Use an explicit tab UUID or 4-char shortID from list_tabs."
end

def mobile_tab_summary(tab)
  fields = tab.slice(
    "id", "shortID", "index", "title", "subtitle", "currentDirectory", "shellName",
    "state", "isSelected", "aiControlled", "aiLeaseID", "aiLeaseExpiresAt", "aiLastLeaseReleaseReason", "aiHumanIntervened"
  ).compact
  agent = tab["agent"]
  if agent.is_a?(Hash)
    fields["agentKind"] = agent["kind"] if agent["kind"].is_a?(String)
    fields["agentActivity"] = agent["activity"] if agent["activity"].is_a?(String)
    fields["agentSource"] = agent["source"] if agent["source"].is_a?(String)
    fields["agentBlockReason"] = agent["blockReason"] if agent["blockReason"].is_a?(String)
  end
  fields
end

def mobile_clamped_chars(raw, default_chars, max_chars)
  return default_chars if raw.nil?
  raise "Invalid MuseTerm tool arguments." unless raw.is_a?(Integer) && raw > 0
  [raw, max_chars].min
end

def read_fresh_state(max_age: 0.25)
  needs_refresh = !File.file?(STATE) || (Time.now - File.mtime(STATE)) > max_age
  if needs_refresh
    begin
      response = send_request(action: "refresh_state", timeout_seconds: 0.8)
      clear_access_token_cache unless response["ok"]
    rescue StandardError
      # Fall back cleanly when running against older MuseTerm or offline test fixtures.
    end
  end
  read_state
end

def mobile_wait_tab(args)
  raise "Invalid MuseTerm tool arguments." unless (args.keys - %w[tab seconds expect_change]).empty?
  tab_id = explicit_mobile_tab_uuid(args.fetch("tab"))
  raw_seconds = args.fetch("seconds", 3.0)
  raise "Invalid MuseTerm tool arguments." unless raw_seconds.is_a?(Numeric) && raw_seconds.to_f.finite?
  seconds = [[raw_seconds.to_f, 0.5].max, 15.0].min
  expect_change = args.key?("expect_change") ? !!args["expect_change"] : true

  initial_state = read_fresh_state(max_age: 0.15)
  initial_tab = require_tab(initial_state, tab_id)
  initial_screen = initial_tab["screen"].to_s
  last_screen = initial_screen
  changed = false
  settled = false
  last_change_at = nil
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds

  loop do
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    break if now >= deadline
    sleep([0.2, deadline - now].min)
    state = read_fresh_state(max_age: 0.25)
    tab = selected_tab(state, tab_id)
    break unless tab
    screen = tab["screen"].to_s
    if screen != last_screen
      last_screen = screen
      changed = true if screen != initial_screen
      last_change_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    elsif changed && expect_change && last_change_at && (Process.clock_gettime(Process::CLOCK_MONOTONIC) - last_change_at) >= 0.5
      settled = true
      break
    end
  end

  final_state = read_fresh_state(max_age: 0.15)
  final_tab = require_tab(final_state, tab_id)
  payload = mobile_tab_summary(final_tab).merge(
    "tabID" => final_tab["id"],
    "changed" => changed || final_tab["screen"].to_s != initial_screen,
    "settled" => settled,
    "screen" => tail_chars(final_tab["screen"], 5000)
  )
  tool_result_text(JSON.generate(payload))
end

def mobile_wait_tab_tool_schema
  {
    "name" => "wait_tab",
    "description" => "Wait up to 15 seconds for a MuseTerm tab's terminal screen to update and settle, then return its latest redacted screen and metadata.",
    "inputSchema" => {
      "type" => "object",
      "required" => ["tab"],
      "properties" => {
        "tab" => { "type" => "string", "description" => "Explicit tab UUID." },
        "seconds" => { "type" => "number", "minimum" => 0.5, "maximum" => 15, "description" => "Maximum seconds to wait (0.5-15, default 3)." },
        "expect_change" => { "type" => "boolean", "description" => "Return early once output changes and settles (default true)." }
      }
    }
  }
end

# The generated mobile helper always enters this branch. Keeping this check at
# dispatch, not just in tools/list, also rejects requests that bypass discovery.
def mobile_control_call(name, args)
  raise "Tool is not available in the MuseTerm control space." unless (MOBILE_CONTROL_TOOLS + MOBILE_DIRECT_TOOLS).include?(name)
  raise "Invalid MuseTerm tool arguments." unless args.is_a?(Hash)
  if name == "help"
    raise "Invalid MuseTerm tool arguments." unless (args.keys - %w[topic format]).empty?
    format = (args["format"] || "json").to_s.strip.downcase
    raise "Invalid MuseTerm tool arguments." unless %w[json skill markdown].include?(format)
    if %w[skill markdown].include?(format)
      return tool_result_text(museterm_render_skill_markdown(topic: args["topic"], mobile: true))
    end
    return tool_result_text(JSON.pretty_generate(museterm_help_payload(args, mobile: true)))
  end
  if name == "skill"
    raise "Invalid MuseTerm tool arguments." unless (args.keys - %w[topic]).empty?
    return tool_result_text(museterm_render_skill_markdown(topic: args["topic"], mobile: true))
  end
  raise "MuseTerm mobile control is disabled on this Mac." unless access_token

  case name
  when "list_tabs"
    raise "Invalid MuseTerm tool arguments." unless (args.keys - ["metadata"]).empty?
    tabs = tab_summaries(read_fresh_state(max_age: 0.25)).map { |tab| mobile_tab_summary(tab) }
    tool_result_text(JSON.generate(tabs))
  when "create_mobile_tab"
    raise "Invalid MuseTerm tool arguments." unless args.keys == ["tab"]
    tab = explicit_new_mobile_tab_uuid(args.fetch("tab"))
    response = send_request(action: "create_mobile_tab", tab: tab, timeout_seconds: 15)
    raise "MuseTerm could not create the mobile terminal tab." unless response["ok"]
    tool_result_text(JSON.generate(response.slice("ok", "tabID")))
  when "read_screen"
    raise "Invalid MuseTerm tool arguments." unless (args.keys - %w[tab chars]).empty?
    tab_id = explicit_mobile_tab_uuid(args.fetch("tab"))
    chars = mobile_clamped_chars(args["chars"], 6000, 16000)
    state = read_fresh_state(max_age: 0.25)
    tab = require_tab(state, tab_id)
    rendered = tail_chars(tab["screen"], chars)
    if rendered.strip.empty?
      sleep 0.15
      retried_state = read_fresh_state(max_age: 0.1)
      retried_tab = selected_tab(retried_state, tab_id)
      check_empty_screen_error!(retried_tab, tab_id)
      rendered = tail_chars(retried_tab["screen"], chars)
      check_empty_screen_error!(retried_tab, tab_id) if rendered.strip.empty?
    end
    tool_result_text(rendered)
  when "read_history"
    raise "Invalid MuseTerm tool arguments." unless (args.keys - %w[tab chars]).empty?
    tab_id = explicit_mobile_tab_uuid(args.fetch("tab"))
    chars = mobile_clamped_chars(args["chars"], 8000, 20000)
    state = read_fresh_state(max_age: 0.25)
    tab = require_tab(state, tab_id)
    history = tab["history"].to_s
    if history.empty? && Array(state["capabilities"]).include?("on-demand-history-v1")
      response = send_request(action: "read_history", tab: tab["id"], chars: chars, timeout_seconds: 3.0)
      raise(response["error"] || "request failed") unless response["ok"]
      history = response["message"].to_s
    end
    tool_result_text(tail_chars(history, chars))
  when "read_commands"
    raise "Invalid MuseTerm tool arguments." unless (args.keys - %w[tab chars query]).empty?
    tab_id = explicit_mobile_tab_uuid(args.fetch("tab"))
    chars = mobile_clamped_chars(args["chars"], 800, 4000)
    state = read_fresh_state(max_age: 0.25)
    tab = require_tab(state, tab_id)
    payload = commands_payload(state, tab, chars, args["query"])
    if payload["commands"].is_a?(Array) && payload["commands"].length > 20
      payload["commands"] = payload["commands"].last(20)
      payload["returnedCommandCount"] = payload["commands"].length
    end
    tool_result_text(JSON.generate(payload))
  when "wait_tab"
    mobile_wait_tab(args)
  when "takeover_tab", "renew_tab_control", "resume_tab_control", "release_tab"
    allowed = name == "resume_tab_control" ? %w[tab lease_id leaseID timeout] : %w[tab timeout]
    raise "Invalid MuseTerm tool arguments." unless (args.keys - allowed).empty?
    tab = explicit_mobile_tab_uuid(args.fetch("tab"))
    lease_id = args["lease_id"] || args["leaseID"]
    timeout = args["timeout"].is_a?(Numeric) ? [[args["timeout"].to_f, 1.0].max, 10.0].min : 6.0
    response = send_request(action: name, tab: tab, lease_id: lease_id, timeout_seconds: timeout)
    raise_control_response_error!(response) unless response["ok"]
    if name == "release_tab"
      CONTROLLED_TABS.delete_if { |id, _| id.downcase == tab.downcase }
    else
      CONTROLLED_TABS[tab.upcase] = true
    end
    tool_result_text(JSON.generate(response.slice("ok", "action", "tabID", "message", "aiControlled", "aiLeaseID", "aiLeaseExpiresAt", "aiLastLeaseReleaseReason").compact))
  when "send_text"
    raise "Invalid MuseTerm tool arguments." unless (args.keys - %w[tab text submit idempotency_key idempotencyKey timeout]).empty?
    tab = explicit_mobile_tab_uuid(args.fetch("tab"))
    text = args.fetch("text")
    raise "Invalid MuseTerm tool arguments." unless text.is_a?(String) && !text.empty?
    submit = args["submit"]
    raise "Invalid MuseTerm tool arguments." unless submit.nil? || submit == true || submit == false
    idempotency_key = args["idempotency_key"] || args["idempotencyKey"]
    raise "Invalid MuseTerm tool arguments." unless idempotency_key.nil? || (idempotency_key.is_a?(String) && !idempotency_key.strip.empty?)
    timeout = args["timeout"].is_a?(Numeric) ? [[args["timeout"].to_f, 1.0].max, 10.0].min : 6.0
    response = send_request(
      action: "input",
      tab: tab,
      text: text,
      submit: submit ? true : nil,
      idempotency_key: idempotency_key,
      timeout_seconds: timeout
    )
    raise_control_response_error!(response) unless response["ok"]
    tool_result_text(JSON.generate(response.slice("ok", "action", "tabID", "message", "submitted", "deduplicated").compact))
  when "send_key"
    raise "Invalid MuseTerm tool arguments." unless (args.keys - %w[tab key idempotency_key idempotencyKey timeout]).empty?
    tab = explicit_mobile_tab_uuid(args.fetch("tab"))
    key = args.fetch("key")
    raise "Invalid MuseTerm tool arguments." unless key.is_a?(String) && !key.empty?
    idempotency_key = args["idempotency_key"] || args["idempotencyKey"]
    raise "Invalid MuseTerm tool arguments." unless idempotency_key.nil? || (idempotency_key.is_a?(String) && !idempotency_key.strip.empty?)
    timeout = args["timeout"].is_a?(Numeric) ? [[args["timeout"].to_f, 1.0].max, 10.0].min : 6.0
    response = send_request(
      action: "send_key",
      tab: tab,
      key: key,
      idempotency_key: idempotency_key,
      timeout_seconds: timeout
    )
    raise_control_response_error!(response) unless response["ok"]
    tool_result_text(JSON.generate(response.slice("ok", "action", "tabID", "message", "deduplicated").compact))
  when "get_agent_state", "bind_agent"
    bind = name == "bind_agent"
    allowed_keys = bind ? %w[tab kind] : %w[tab]
    raise "Invalid MuseTerm tool arguments." unless (args.keys - allowed_keys).empty?
    tab = explicit_agent_tab(args.fetch("tab"))
    kind = args["kind"]
    raise "Unsupported agent type." if bind && !%w[claude codex willdeep agy].include?(kind)
    begin
      action = bind ? "\#(TerminalAgentToolService.mobileBindAction)" : name
      response = agent_request(action, {"tab" => tab, "kind" => kind}.compact)
    rescue StandardError => error
      case error.message
      when "\#(TerminalAgentReportError.alreadyBound.rawValue)"
        raise "This terminal already has Agent state. Use get_agent_state to inspect it."
      when "unsupported_feature"
        raise "The running terminal service does not support mobile Agent binding."
      else
        raise "MuseTerm could not inspect or bind this terminal. Check it is running and available on the Mac."
      end
    end
    agent = response["agent"]
    fields = response.slice("ok", "tabID").merge("action" => name)
    if agent.is_a?(Hash)
      fields["agent"] = agent.slice("kind", "activity", "source", "lastResult", "blockReason")
      context = agent["context"]
      fields["agent"]["sessionID"] = context["sessionID"] if context.is_a?(Hash) && context.key?("sessionID")
    end
    tool_result_text(JSON.generate(fields))
  end
end

def mobile_control_tool_schema(tool)
  name = tool.fetch("name")
  updated = tool.dup
  if name == "bind_agent"
    updated["description"] = "Bind a status-only reporter to a MuseTerm tab UUID with no prior Agent state. Use get_agent_state to inspect an existing Agent. Reporter credentials stay local."
  end
  schema = updated["inputSchema"]
  return updated unless schema.is_a?(Hash)

  schema = schema.dup
  properties = schema["properties"].is_a?(Hash) ? schema["properties"].dup : {}
  if %w[read_screen read_history send_text send_key].include?(name)
    properties.delete("metadata")
  end
  if %w[read_screen read_history read_commands send_text send_key].include?(name)
    tab_prop = properties["tab"].is_a?(Hash) ? properties["tab"].dup : { "type" => "string" }
    tab_prop["description"] = "Explicit tab UUID from list_tabs."
    properties["tab"] = tab_prop
    required = schema["required"].is_a?(Array) ? schema["required"].dup : []
    required.unshift("tab") unless required.include?("tab")
    schema["required"] = required
  end
  schema["properties"] = properties
  updated["inputSchema"] = schema
  updated
end

def mcp_result(method, params)
  case method
  when "initialize"
    capabilities = {"tools" => {}}
    if MOBILE_CONTROL_ONLY
      capabilities["experimental"] = {
        "museterm_terminal_tabs" => true,
        "museterm_terminal_control" => true
      }
    end
    {
      "protocolVersion" => "2024-11-05",
      "serverInfo" => {"name" => "museterm", "version" => "\#(AppVersion.value)"},
      "capabilities" => capabilities,
      "instructions" => museterm_mcp_instructions(mobile: MOBILE_CONTROL_ONLY)
    }
  when "ping" then {}
  when "tools/list"
    tools = mcp_tools
    if MOBILE_CONTROL_ONLY
      tools = tools.select { |tool| MOBILE_CONTROL_TOOLS.include?(tool.fetch("name")) }.map do |tool|
        mobile_control_tool_schema(tool)
      end
      tools << mobile_wait_tab_tool_schema
    end
    {"tools" => tools}
  when "tools/call"
    name = params.fetch("name")
    args = params["arguments"] || {}
    MOBILE_CONTROL_ONLY ? mobile_control_call(name, args) : call_tool(name, args)
  else raise "Unsupported MCP method: #{method}"
  end
end

def command_mcp
  jobs = {}
  jobs_lock = Mutex.new
  ensure_dirs
  while (message = read_mcp_message)
    id, method = message["id"], message["method"]
    params = message["params"] || {}
    if id.nil? && method == "notifications/cancelled"
      jobs_lock.synchronize do
        job = jobs[params["requestId"]]
        if job
          job[:cancelled] = true
          job[:thread]&.raise(MuseTermWaitCancelled) if job[:thread]&.alive?
        end
      end
      next
    end
    next if id.nil? && method&.start_with?("notifications/")
    is_interactive_secret_send = params["name"] == "send_text" &&
      params.dig("arguments", "text").is_a?(String) &&
      params.dig("arguments", "text").include?("${SECRET:")
    if !MOBILE_CONTROL_ONLY && method == "tools/call" && (["wait_session", "secret_generate", "secret_request", "secret_run_in_tab"].include?(params["name"]) || is_interactive_secret_send)
      rejected = jobs_lock.synchronize { jobs.length >= 16 || jobs.key?(id) }
      if rejected
        write_mcp_message({"jsonrpc" => "2.0", "id" => id, "error" => {"code" => -32000, "message" => "Too many waits or duplicate request ID."}})
        next
      end
      job = {cancelled: false}
      jobs_lock.synchronize { jobs[id] = job }
      thread = Thread.new(id, params, job) do |job_id, job_params, record|
        begin
          raise MuseTermWaitCancelled if record[:cancelled]
          result = mcp_result("tools/call", job_params)
          write_mcp_message({"jsonrpc" => "2.0", "id" => job_id, "result" => result}) unless record[:cancelled]
        rescue MuseTermWaitCancelled
          # MCP cancellation is fire-and-forget: do not send a cancelled response.
        rescue StandardError => error
          write_mcp_message({"jsonrpc" => "2.0", "id" => job_id, "error" => {"code" => -32000, "message" => redact_tool_text(error.message)}}) unless record[:cancelled]
        ensure
          jobs_lock.synchronize { jobs.delete(job_id) if jobs[job_id].equal?(record) }
        end
      end
      thread.report_on_exception = false
      jobs_lock.synchronize { job[:thread] = thread }
      next
    end
    begin
      write_mcp_message({"jsonrpc" => "2.0", "id" => id, "result" => mcp_result(method, params)})
    rescue ToolError => error
      # JSON-RPC requires a message on the error object; keep the stable code and details
      # alongside it instead of replacing the prose.
      message = redact_tool_text(error.message)
      payload = error.to_payload.merge("message" => message)
      write_mcp_message({"jsonrpc" => "2.0", "id" => id, "error" => {"code" => -32000, "message" => message, "data" => payload}})
    rescue StandardError => error
      write_mcp_message({"jsonrpc" => "2.0", "id" => id, "error" => {"code" => -32000, "message" => redact_tool_text(error.message)}})
    end
  end
ensure
  threads = jobs_lock.synchronize do
    jobs.values.map do |job|
      job[:cancelled] = true
      job[:thread]&.raise(MuseTermWaitCancelled) if job[:thread]&.alive?
      job[:thread]
    end.compact
  end
  threads.each { |thread| thread.join(1) }
  CONTROLLED_TABS.keys.each do |tab|
    begin
      send_request(action: "release_tab", tab: tab, timeout_seconds: 0.5)
    rescue StandardError
      # Lease expiry is the fallback; stdout remains exclusively MCP frames.
    end
  end
end
"""#
}
