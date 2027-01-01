# frozen_string_literal: true

require "json"
require "open3"
require "timeout"

def reply(io, id)
  loop do
    line = io.gets(1_048_576)
    raise EOFError unless line
    message = JSON.parse(line)
    next unless message["id"] == id
    return message.fetch("result")
  end
end

cli = File.expand_path("~/.local/bin/museterm")
abort "Install the MuseTerm CLI in Settings first." unless File.executable?(cli)
begin
  Open3.popen3(cli, "mcp") do |input, output, errors, process|
    drain = Thread.new { IO.copy_stream(errors, File::NULL) }
    begin
      Timeout.timeout(8) do
        input.puts JSON.generate(jsonrpc: "2.0", id: 1, method: "initialize", params: {
          protocolVersion: "2024-11-05", capabilities: {}, clientInfo: { name: "museterm-check", version: "1.0.0" }
        })
        reply(output, 1).fetch("protocolVersion")
        input.puts JSON.generate(jsonrpc: "2.0", method: "notifications/initialized")
        input.puts JSON.generate(jsonrpc: "2.0", id: 2, method: "tools/list", params: {})
        names = reply(output, 2).fetch("tools").map { |entry| entry.fetch("name") }
        abort "Missing required read tools." unless (%w[list_tabs read_screen] - names).empty?
        puts "MCP ready. list_tabs and read_screen are advertised. No terminal data requested."
      end
    ensure
      input.close
      unless process.join(1)
        Process.kill("TERM", process.pid) if process.alive?
        Process.kill("KILL", process.pid) unless process.join(1)
      end
      drain.join(1)
    end
  end
rescue StandardError => e
  abort "MCP check failed (#{e.class}). Check that MuseTerm is running and the CLI is installed."
end
