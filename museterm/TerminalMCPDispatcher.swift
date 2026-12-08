import Foundation

enum TerminalMCPDispatcher {
    static let script = #"""
MOBILE_CONTROL_TOOLS = %w[list_tabs get_agent_state bind_agent].freeze

# The generated mobile helper always enters this branch. Keeping this check at
# dispatch, not just in tools/list, also rejects requests that bypass discovery.
def mobile_control_call(name, args)
  raise "Tool is not available in the MuseTerm control space." unless MOBILE_CONTROL_TOOLS.include?(name)
  raise "Invalid MuseTerm tool arguments." unless args.is_a?(Hash)
  raise "MuseTerm mobile control is disabled on this Mac." unless access_token

  case name
  when "list_tabs"
    raise "Invalid MuseTerm tool arguments." unless (args.keys - ["metadata"]).empty?
    tabs = tab_summaries(read_state).map { |tab| tab.slice("id", "index", "title", "state", "isSelected") }
    tool_result_text(JSON.generate(tabs))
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
      fields["agent"] = agent.slice("kind", "activity", "lastResult", "blockReason")
      context = agent["context"]
      fields["agent"]["sessionID"] = context["sessionID"] if context.is_a?(Hash) && context.key?("sessionID")
    end
    tool_result_text(JSON.generate(fields))
  end
end

def mcp_result(method, params)
  case method
  when "initialize"
    {"protocolVersion" => "2024-11-05", "serverInfo" => {"name" => "museterm", "version" => "\#(AppVersion.value)"}, "capabilities" => {"tools" => {}}}
  when "ping" then {}
  when "tools/list"
    tools = mcp_tools
    if MOBILE_CONTROL_ONLY
      tools = tools.select { |tool| MOBILE_CONTROL_TOOLS.include?(tool.fetch("name")) }.map do |tool|
        if tool.fetch("name") == "bind_agent"
          tool.merge("description" => "Bind a status-only reporter to a MuseTerm tab UUID with no prior Agent state. Use get_agent_state to inspect an existing Agent. Terminal input and reporter credentials stay local.")
        else
          tool
        end
      end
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
    if !MOBILE_CONTROL_ONLY && method == "tools/call" && ["wait_session", "secret_generate"].include?(params["name"])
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
