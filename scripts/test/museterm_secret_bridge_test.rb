#!/usr/bin/env ruby
# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'securerandom'
require 'timeout'
require 'tmpdir'

# Local contract test. The fixtures never contact a running MuseTerm or a real Keychain.
RUBY = '/usr/bin/ruby'
REQUEST_TIMEOUT = 8
TOKEN = 'sk-museterm-' + ('f' * 43)
REFERENCE = "muse-secret-ref:#{SecureRandom.uuid}"


def assert(condition, message)
  raise message unless condition
end


def fixture(script)
  Dir.mktmpdir('museterm-secret-bridge-') do |root|
    path = File.join(root, 'museterm.rb')
    File.write(path, script)
    bin = File.join(root, 'bin')
    FileUtils.mkdir_p(bin)
    mock_security = File.join(bin, 'security')
    File.write(mock_security, "#!/bin/sh\nexit 1\n")
    File.chmod(0o700, mock_security)
    tools = File.join(root, 'Library/Application Support/MuseTerm/Tools')
    %w[requests responses].each { |dir| FileUtils.mkdir_p(File.join(tools, dir)) }
    env = { 'HOME' => root, 'PATH' => "#{bin}:/usr/bin:/bin" }
    yield env, path, tools
  end
end


def exchange(env, script, tools)
  Timeout.timeout(REQUEST_TIMEOUT) do
    Open3.popen3(env, RUBY, script, 'mcp') do |stdin, stdout, _stderr, child|
      stdin.sync = true
      begin
        yield stdin, stdout, tools
      ensure
        stdin.close unless stdin.closed?
        child.join(1) || (Process.kill('TERM', child.pid) if child.alive?)
      end
    end
  end
end


def call(stdin, id, name, args)
  stdin.puts(JSON.generate('jsonrpc' => '2.0', 'method' => 'tools/call', 'id' => id,
                           'params' => { 'name' => name, 'arguments' => args }))
end


def read_reply(stdout)
  JSON.parse(stdout.gets || raise('MCP output closed before reply'))
end


def first_request(tools)
  loop do
    path = Dir.glob(File.join(tools, 'requests/*.json')).first
    return path if path

    sleep 0.02
  end
end

cases = {
  'mcp_generation_returns_only_status_and_reference' => lambda do |env, script, tools|
    exchange(env, script, tools) do |stdin, stdout, root|
      call(stdin, 1, 'secret_generate', 'name' => 'fixture-label')
      path = first_request(root)
      request = JSON.parse(File.read(path))
      assert(request['action'] == 'secret_generate', 'wrong App action')
      assert(request['secretName'] == 'fixture-label', 'name was not forwarded')
      assert(!request.key?('value') && !File.read(path).include?(TOKEN), 'request contained a value')
      response = File.join(root, 'responses', "#{request.fetch('id')}.json")
      File.write(response, JSON.generate('ok' => true, 'secretReference' => REFERENCE, 'unexpectedValue' => TOKEN))
      reply = read_reply(stdout)
      text = reply.fetch('result').fetch('content').first.fetch('text')
      assert(JSON.parse(text) == { 'status' => 'created', 'reference' => REFERENCE }, 'response is not metadata-only')
    end
  end,
  'mcp_generation_rejects_value_fields' => lambda do |env, script, tools|
    exchange(env, script, tools) do |stdin, stdout, root|
      call(stdin, 2, 'secret_generate', 'name' => 'fixture-label', 'value' => TOKEN)
      reply = read_reply(stdout)
      assert(reply.fetch('error').fetch('message') == 'invalid_secret_name', 'unrecognized field was not rejected')
      assert(Dir.empty?(File.join(root, 'requests')), 'invalid generation reached the file queue')
    end
  end,
  'mcp_cancellation_unlinks_pending_generation' => lambda do |env, script, tools|
    exchange(env, script, tools) do |stdin, stdout, root|
      call(stdin, 3, 'secret_generate', 'name' => 'fixture-label')
      path = first_request(root)
      stdin.puts(JSON.generate('jsonrpc' => '2.0', 'method' => 'notifications/cancelled', 'params' => { 'requestId' => 3 }))
      sleep 0.02 while File.exist?(path)
      stdin.puts(JSON.generate('jsonrpc' => '2.0', 'method' => 'ping', 'id' => 4))
      assert(read_reply(stdout)['id'] == 4, 'cancelled operation published an unexpected reply')
    end
  end,
  'mcp_legacy_history_is_redacted_before_truncation' => lambda do |env, script, tools|
    File.write(File.join(tools, 'state.json'), JSON.generate('tabs' => [{ 'isSelected' => true,
      'history' => "before\ntoken=#{TOKEN}" }]))
    exchange(env, script, tools) do |stdin, stdout, _root|
      call(stdin, 5, 'read_history', 'metadata' => true, 'chars' => 10)
      text = read_reply(stdout).fetch('result').fetch('content').first.fetch('text')
      payload = JSON.parse(text)
      assert(payload['text'] == '[REDACTED]' && payload['truncated'] == true, 'history was not safely truncated')
    end
  end,
  'cli_errors_do_not_echo_plaintext' => lambda do |env, script, _tools|
    out, err, status = Open3.capture3(env, RUBY, script, TOKEN)
    assert(!status.success? && err.include?('[REDACTED]'), 'unknown command did not return a redacted error')
    assert(!([out, err].any? { |text| text.include?(TOKEN) }), 'CLI error echoed the value')
  end,
  'cli_plaintext_is_rejected_before_queueing' => lambda do |env, script, tools|
    out, err, status = Open3.capture3(env, RUBY, script, 'input', '--timeout', '0.25', TOKEN)
    assert(!status.success? && err.include?('secret_plaintext_rejected'), 'write was not rejected')
    assert(err.include?('secret_run_in_tab'), 'rejection did not guide caller to secret_run_in_tab')
    assert(!([out, err].any? { |text| text.include?(TOKEN) }), 'CLI response echoed the value')
    assert(Dir.empty?(File.join(tools, 'requests')), 'write left a request file')
  end,
  'mcp_secret_list_returns_metadata_only' => lambda do |env, script, tools|
    exchange(env, script, tools) do |stdin, stdout, root|
      call(stdin, 6, 'secret_list', 'query' => 'SSO')
      path = first_request(root)
      request = JSON.parse(File.read(path))
      assert(request['action'] == 'secret_list' && request['secretQuery'] == 'SSO', 'wrong secret_list request')
      response = File.join(root, 'responses', "#{request.fetch('id')}.json")
      File.write(response, JSON.generate(
        'ok' => true,
        'secrets' => [{ 'id' => '1', 'name' => 'SSO_CLIENT_SECRET', 'reference' => REFERENCE, 'source' => 'manual', 'valueType' => 'text' }]
      ))
      reply = read_reply(stdout)
      parsed = JSON.parse(reply.fetch('result').fetch('content').first.fetch('text'))
      assert(parsed.fetch('secrets').length == 1 && parsed['secrets'][0]['reference'] == REFERENCE, 'secret_list payload mismatch')
    end
  end,
  'mcp_secret_request_rejects_value_and_returns_reference' => lambda do |env, script, tools|
    exchange(env, script, tools) do |stdin, stdout, root|
      call(stdin, 7, 'secret_request', 'name' => 'SSO_CLIENT_SECRET', 'value' => TOKEN)
      reply = read_reply(stdout)
      assert(reply.fetch('error').fetch('message') == 'invalid_secret_request', 'secret_request did not reject value field')
      call(stdin, 8, 'secret_request', 'name' => 'SSO_CLIENT_SECRET', 'purpose' => 'Patch tbcompat-sso')
      path = first_request(root)
      request = JSON.parse(File.read(path))
      assert(request['action'] == 'secret_request' && request['secretPurpose'] == 'Patch tbcompat-sso', 'wrong secret_request payload')
      response = File.join(root, 'responses', "#{request.fetch('id')}.json")
      File.write(response, JSON.generate('ok' => true, 'secretName' => 'SSO_CLIENT_SECRET', 'secretReference' => REFERENCE, 'secretOperationStatus' => 'created'))
      reply = read_reply(stdout)
      parsed = JSON.parse(reply.fetch('result').fetch('content').first.fetch('text'))
      assert(parsed == { 'status' => 'created', 'name' => 'SSO_CLIENT_SECRET', 'reference' => REFERENCE }, 'unexpected secret_request result')
    end
  end,
  'mcp_secret_run_in_tab_allows_placeholders_and_blocks_sneaked_plaintext' => lambda do |env, script, tools|
    tab_uuid = SecureRandom.uuid
    exchange(env, script, tools) do |stdin, stdout, root|
      cmd = %q(kubectl -n tbcompat patch secret tbcompat-sso --type=merge -p '{"stringData":{"SSO_CLIENT_SECRET":"{{SSO_CLIENT_SECRET}}"}}')
      call(stdin, 9, 'secret_run_in_tab',
           'tab' => tab_uuid,
           'command' => cmd,
           'bindings' => { 'SSO_CLIENT_SECRET' => { 'reference' => REFERENCE, 'encoding' => 'json_string' } },
           'purpose' => 'Update SSO secret')
      path = first_request(root)
      request = JSON.parse(File.read(path))
      assert(request['action'] == 'secret_run_in_tab', 'wrong secret_run_in_tab action')
      assert(request['secretBindings'] == { 'SSO_CLIENT_SECRET' => REFERENCE }, 'wrong secretBindings')
      assert(request['secretSlotEncodings'] == { 'SSO_CLIENT_SECRET' => 'json_string' }, 'wrong secretSlotEncodings')
      response = File.join(root, 'responses', "#{request.fetch('id')}.json")
      File.write(response, JSON.generate(
        'ok' => true,
        'tabID' => tab_uuid,
        'submitted' => true,
        'secretOperationStatus' => 'sent',
        'secretBindingsUsed' => ['SSO_CLIENT_SECRET'],
        'secretRedactedCommand' => %q(kubectl -n tbcompat patch secret tbcompat-sso --type=merge -p '{"stringData":{"SSO_CLIENT_SECRET":"[REDACTED]"}}')
      ))
      reply = read_reply(stdout)
      parsed = JSON.parse(reply.fetch('result').fetch('content').first.fetch('text'))
      assert(parsed['status'] == 'sent' && parsed['submitted'] == true, 'unexpected secret_run_in_tab response')

      # Sneaking a real secret alongside a declared slot must be rejected before queueing.
      sneaked = %q(kubectl -n tbcompat patch secret tbcompat-sso -p '{"stringData":{"SSO_CLIENT_SECRET":"{{SSO_CLIENT_SECRET}}","EXTRA_SECRET":"leaked_value_999"}}')
      call(stdin, 10, 'secret_run_in_tab', 'tab' => tab_uuid, 'command' => sneaked, 'bindings' => { 'SSO_CLIENT_SECRET' => REFERENCE })
      sneaked_reply = read_reply(stdout)
      assert(sneaked_reply.fetch('error').fetch('message').include?('secret_plaintext_rejected'), 'sneaked plaintext was not rejected')
    end
  end
}

cli_source = ARGV.shift || abort('Usage: museterm_secret_bridge_test.rb GENERATED_CLI [REPORT_DIR]')
script = File.read(cli_source, encoding: 'UTF-8')
results = cases.map do |name, test|
  begin
    fixture(script) { |env, path, tools| test.call(env, path, tools) }
    { 'case' => name, 'passed' => true }
  rescue StandardError => e
    { 'case' => name, 'passed' => false, 'error' => e.message.gsub(TOKEN, '[REDACTED]') }
  end
end
report = { 'passed' => results.count { |entry| entry.fetch('passed') }, 'total' => results.length, 'cases' => results }
puts JSON.pretty_generate(report)
if ARGV[0]
  dir = File.expand_path(ARGV.fetch(0))
  FileUtils.mkdir_p(dir)
  File.write(File.join(dir, 'secret-bridge.json'), JSON.pretty_generate(report) + "\n")
  markdown = ["# MuseTerm Secret Bridge", "", "#{report['passed']}/#{report['total']} passed.", ""]
  results.each { |item| markdown << "- #{item['passed'] ? 'PASS' : 'FAIL'}: `#{item['case']}`" }
  File.write(File.join(dir, 'secret-bridge.md'), markdown.join("\n") + "\n")
end
exit(report.fetch('passed') == report.fetch('total') ? 0 : 1)
