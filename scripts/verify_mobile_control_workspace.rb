#!/usr/bin/env ruby
# frozen_string_literal: true

# Local smoke for the actual dedicated gateway and existing broadcast protocol.
# A synthetic model and helper verify tool decisions without any real terminals.
require 'fileutils'
require 'json'
require 'rbconfig'
require 'socket'

class SyntheticControlEndpoint
  SAFE_TOOLS = %w[list_tabs get_agent_state bind_agent].freeze
  TAB = '9b5d15e4-4534-417e-a9d3-47aef5a7a1de'

  def self.helper(trace)
    STDIN.each_line do |line|
      request = JSON.parse(line)
      next unless request.key?('id')

      method = request['method']
      result = case method
               when 'initialize'
                 { protocolVersion: '2024-11-05', serverInfo: { name: 'fixture', version: '1' }, capabilities: { tools: {} } }
               when 'tools/list'
                 { tools: SAFE_TOOLS.map { |name| { name: name, description: 'Fixture tool', inputSchema: { type: 'object' } } } }
               when 'tools/call'
                 name = request.fetch('params').fetch('name')
                 File.open(trace, 'a', 0o600) { |file| file.puts(name) }
                 { content: [{ type: 'text', text: JSON.generate(tab: TAB, result: 'fixture_binding_complete') }] }
               else
                 {}
               end
      STDOUT.puts(JSON.generate(jsonrpc: '2.0', id: request.fetch('id'), result: result))
      STDOUT.flush
    end
  end

  def self.model(trace)
    listener = TCPServer.new('127.0.0.1', 0)
    STDOUT.puts("ready #{listener.local_address.ip_port}")
    STDOUT.flush
    issued_call = false
    loop do
      socket = listener.accept
      begin
        request = socket.gets
        next unless request

        headers = {}
        while (line = socket.gets) && line != "\r\n"
          label, value = line.split(':', 2)
          headers[label.downcase] = value.strip
        end
        body = JSON.parse(socket.read(Integer(headers.fetch('content-length'))))
        names = body.fetch('tools', []).map { |tool| tool.fetch('function').fetch('name') }
        raise 'model saw an unrestricted tool set' unless names.sort == SAFE_TOOLS.sort

        if !issued_call
          issued_call = true
          delta = { tool_calls: [
            { index: 0, id: 'fixture-reject', type: 'function', function: { name: 'send_text', arguments: '{}' } },
            { index: 1, id: 'fixture-bind', type: 'function', function: { name: 'bind_agent', arguments: JSON.generate(tab: TAB, kind: 'willdeep') } }
          ] }
          final = 'tool_calls'
        else
          tools = body.fetch('messages').select { |message| message['role'] == 'tool' }
          raise 'no explicit rejection for terminal input' unless tools.any? { |message| message['content'].to_s.include?('Tool denied') }
          raise 'no successful fixture bind' unless tools.any? { |message| message['content'].to_s.include?('fixture_binding_complete') }

          File.open(trace, 'a', 0o600) { |file| file.puts('model_verified_scope') }
          delta = { content: 'fixture: associated one existing terminal without typing' }
          final = 'stop'
        end
        message = { role: 'assistant', content: nil }.merge(delta)
        if message[:tool_calls]
          message[:tool_calls] = message[:tool_calls].map { |call| call.reject { |key, _| key == :index } }
        end
        response = JSON.generate(id: 'fixture-chat', object: 'chat.completion',
                                 choices: [{ index: 0, message: message, finish_reason: final }])
        socket.write("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: #{response.bytesize}\r\nConnection: close\r\n\r\n#{response}")
      ensure
        socket.close
      end
    end
  end
end

case ARGV.first
when '--fixture-mcp'
  SyntheticControlEndpoint.helper(ARGV.fetch(1))
  exit
when '--fixture-model'
  SyntheticControlEndpoint.model(ARGV.fetch(1))
  exit
end

willdeep = File.expand_path(ARGV.fetch(0))
ENV['WILLDEEP_BIN'] ||= File.join(willdeep, 'target/debug/willdeep')
ENV['MOBILE_TEST_RELAY_BIN'] ||= File.join(willdeep, 'target/debug/examples/mobile_pairing_test_relay')
ENV['MOBILE_BROADCAST_FIXTURE'] ||= File.join(willdeep, 'target/cdnproxy-broadcast-fixture')
require File.join(willdeep, 'docs/verification/mobile-lan/relay_pilot')
require 'shellwords'

class DedicatedWorkspaceSmoke < Fixture
  SCRIPT = File.expand_path(__FILE__)
  RESPONSE_TIMEOUT = 30

  def through_control
    phone = child(PILOT, 'phone', '--relay', @relay, '--broadcast-room', @room,
                  input: @route_token + "\n")
    yield Integer(address(phone[1]).split(':').last)
  ensure
    stop_child(phone) if phone
  end

  def frame(tls, type, session: nil, payload: {}, id: SecureRandom.uuid)
    envelope = { id: id, type: type, payload: payload }
    envelope[:session_id] = session if session
    bytes = JSON.generate(envelope).bytes
    header = if bytes.size <= 125
               [0x81, 0x80 | bytes.size].pack('CC')
             else
               [0x81, 0x80 | 126, bytes.size].pack('CCn')
             end
    mask = SecureRandom.random_bytes(4).bytes
    body = bytes.each_with_index.map { |byte, i| byte ^ mask[i % 4] }
    tls.write(header + (mask + body).pack('C*'))
    id
  end

  def receive_frame(tls, type, request)
    32.times do
      header = tls.read(2)&.unpack('CC') || raise('dedicated socket closed')
      opcode = header[0] & 15
      length = header[1] & 127
      length = tls.read(2).unpack1('n') if length == 126
      length = tls.read(8).unpack1('Q>') if length == 127
      raise 'excessive dedicated frame' if length > MAX_FRAME
      body = tls.read(length)
      next unless opcode == 1

      message = JSON.parse(body)
      return message.fetch('payload') if message['type'] == type && message['id'] == request
    end
    raise 'missing correlated dedicated response'
  end

  def initial_and_pair(store, pairing)
    through_control do |port|
      http(port, store) do |connection|
        response = claim(connection, pairing.fetch('pairing_token'))
        raise 'dedicated claim refused' unless response.code == '200'
        body = JSON.parse(response.body).fetch('data')
        raise 'phone did not enter the dedicated scope' unless body['museterm_control']
        raise 'pairing code was reusable' unless claim(connection, pairing.fetch('pairing_token')).code == '401'
        return body
      end
    end
  end

  def run
    cli('daemon', 'start')
    original = cli('daemon', 'status')[/pid=(\d+)/, 1] || raise('ordinary fixture daemon missing')
    trace = File.join(File.dirname(@home), 'fixture-tools.log')
    helper = File.join(File.dirname(@home), 'fixture-helper')
    File.write(helper, "#!/bin/sh\nexec #{[RbConfig.ruby, SCRIPT, '--fixture-mcp', trace].shelljoin}\n", perm: 0o700)
    _, mock_output, = child(RbConfig.ruby, SCRIPT, '--fixture-model', trace, input: '')
    mock_port = Integer(readline(mock_output).split.fetch(1))
    File.write(File.join(@home, 'config.toml'), <<~TOML, perm: 0o600)
      default_provider = "fixture"
      [providers.fixture]
      provider = "openai-compatible"
      api = "chat-completions"
      api_base = "http://127.0.0.1:#{mock_port}/v1"
      api_key = "fixture-only"
      model = "fixture-control"
    TOML
    dedicated = File.join(File.dirname(@home), 'dedicated')
    Dir.mkdir(dedicated, 0o700)
    _, broker_out, = child(BROADCAST_FIXTURE, input: '')
    @relay = "ws://#{address(broker_out)}"
    File.chmod(0o700, helper)
    @gateway_in, @gateway_out, gateway_errors, gateway_waiter = Open3.popen3(@env, CLI, 'mobile-control', '--state-dir', dedicated,
                                                                           '--mcp-helper', helper, '--relay-origin', @relay,
                                                                           unsetenv_others: true)
    @children << [@gateway_in, @gateway_out, gateway_waiter]
    begin
      ready = JSON.parse(readline(@gateway_out))
    rescue RuntimeError
      # This process has an isolated HOME and only synthetic provider configuration.
      warn Timeout.timeout(2) { gateway_errors.read(1000) }
      raise
    ensure
      gateway_errors.close
    end
    raise 'dedicated gateway is not isolated' unless ready['museterm_control'] && ready.fetch('base_url').start_with?('https://127.0.0.1:')
    pairing = admin('pair')
    @room, @route_token = pairing.values_at('relay_room', 'relay_token')
    store = pin_for(pairing)
    claim_data = initial_and_pair(store, pairing)
    device_token = claim_data.fetch('device_token')
    device_id = claim_data.fetch('device').fetch('id')
    first_id = second_id = nil
    describe('first claim opens exactly one empty private conversation; phone can create and send') do
      through_control do |port|
        websocket(port, store, device_token) do |tls, status|
          raise 'dedicated websocket refused' unless status == 101
          state = snapshot(tls)
          raise 'not the dedicated space' unless state['museterm_control'] && state['museterm_lan'] && state['can_create'] && state['can_send']
          raise 'first conversation not empty' unless state.fetch('sessions').size == 1 && state.fetch('messages').empty?
          first_id = state.fetch('active_session_id')
          request = frame(tls, 'session.create')
          created = receive_frame(tls, 'ack', request)
          raise 'creation was not accepted' unless created['status'] == 'accepted'
          second_id = created.fetch('session_id')
          raise 'not a new conversation' if second_id == first_id
          raise 'retry duplicated a conversation' unless receive_frame(tls, 'ack', frame(tls, 'session.create', id: request))['session_id'] == second_id
          raise 'unexpected private conversations' unless snapshot(tls).fetch('sessions').map { |s| s.fetch('id') }.sort == [first_id, second_id].sort
        end
      end
    end
    describe('ordinary Runtime does not list dedicated conversations') do
      listed = JSON.parse(cli('api', 'session.list', '--ndjson'))
      serialized = JSON.generate(listed)
      raise 'private id leaked to ordinary Runtime' if [first_id, second_id].any? { |id| serialized.include?(id) }
      raise 'ordinary Daemon changed' unless cli('daemon', 'status')[/pid=(\d+)/, 1] == original
    end
    describe('test model may bind, but cannot send terminal input') do
      through_control do |port|
        websocket(port, store, device_token) do |tls, status|
          raise 'dedicated websocket refused' unless status == 101
          send_id = frame(tls, 'message.send', session: second_id, payload: { text: 'Associate the fixture tab.' })
          raise 'private turn refused' unless receive_frame(tls, 'ack', send_id)['status'] == 'accepted'
          selected = frame(tls, 'session.select', session: second_id)
          receive_frame(tls, 'ack', selected)
          Timeout.timeout(RESPONSE_TIMEOUT) do
            loop do
              messages = snapshot(tls).fetch('messages')
              break if messages.any? { |message| message['role'] == 'assistant' && message['content'].include?('fixture: associated one existing terminal') }

              sleep 0.05
            end
          end
          raise 'unapproved terminal input reached the helper' unless File.readlines(trace, chomp: true) == %w[bind_agent model_verified_scope]
          admin('revoke', device_id: device_id)
          raise 'revocation left device connected' unless next_opcode(tls) == 8
        end
      end
    end
    @checks
  ensure
    @children.reverse.dup.each do |process|
      stop_child(process)
    rescue StandardError
      warn 'fixture process cleanup reported an error'
    end
    cli('daemon', 'stop') if original
  end
end

raise 'build the CLI, pilot connector and local cdnproxy fixture first' unless [CLI, PILOT, BROADCAST_FIXTURE].all? { |path| path && File.executable?(path) }
checks = Dir.mktmpdir('mobile-control-workspace-') { |temp| DedicatedWorkspaceSmoke.new(temp).run }
report_dir = File.join(willdeep, 'target', 'mobile-control-workspace')
FileUtils.mkdir_p(report_dir, mode: 0o700)
File.write(File.join(report_dir, 'result.json'), JSON.pretty_generate(scope: 'isolated broadcast, fake model and terminal, no public network', checks: checks) + "\n")
File.write(File.join(report_dir, 'result.md'), "# MuseTerm dedicated control workspace\n\n" + checks.map { |check| "- PASS #{check}\n" }.join)
