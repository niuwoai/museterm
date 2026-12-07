#!/usr/bin/env ruby
# frozen_string_literal: true

require "digest"
require "json"
require "open3"
require "pty"
require "securerandom"
require "shellwords"
require "time"
require "tmpdir"
require_relative "../support/runtime_ssh_fixture"

# Only owned loopback sshd processes and synthetic files. No user's SSH config,
# agent, credentials, shell startup files or remote hosts are involved.
module ZModemSSHRegression
  TIMEOUT = 25

  def self.stop_owned_ssh(pid)
    return unless pid
    # An unescaped SSH ~^Z sequence can suspend the negative-control client.
    # Resume this owned process before termination and never wait indefinitely.
    Process.kill("CONT", pid)
    Process.kill("TERM", pid)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2
    until Process.waitpid(pid, Process::WNOHANG)
      if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
        Process.kill("KILL", pid)
        Process.waitpid(pid)
        break
      end
      sleep 0.02
    end
  rescue Errno::ESRCH, Errno::ECHILD
    # This exact owned child already exited or was reaped.
  end

  def self.write_bounded(io, bytes)
    offset = 0
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + TIMEOUT
    while offset < bytes.bytesize
      raise "SSH write timed out" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      next unless IO.select(nil, [io], nil, 0.1)
      count = io.write_nonblock(bytes.byteslice(offset..), exception: false)
      next if count == :wait_writable
      offset += count
    end
  end

  def self.read_until(io, marker)
    data = +"".b
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + TIMEOUT
    until data.include?(marker)
      raise "SSH marker timed out" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      next unless IO.select([io], nil, nil, 0.1)
      data << io.read_nonblock(65_536)
    end
    data
  end

  def self.upload(root, depth:, escape:, spec: nil)
    fixture = RuntimeSSHFixture.new
    reader = writer = ssh_pid = transfer_wait = nil
    source = File.join(root, "source-#{depth}-#{escape}.bin")
    destination = File.join(root, "receive-#{depth}-#{escape}")
    Dir.mkdir(destination)
    # CR + ~# and all byte values exercise the default OpenSSH escape parser.
    payload = ("\r~#\r~.\r~\x1a".b + (0..255).to_a.pack("C*") + SecureRandom.random_bytes(4096)) * 16
    File.binwrite(source, payload)
    reader, writer, ssh_pid = PTY.spawn({"SSH_AUTH_SOCK" => nil}, "/usr/bin/ssh", *fixture.arguments)
    read_until(reader, "__SSH_READY\r\n")
    (depth - 1).times do
      write_bounded(writer,Shellwords.join(["/usr/bin/ssh", *fixture.arguments]) + "\n")
      read_until(reader, "__SSH_READY\r\n")
    end
    done_marker = spec ? spec.fetch("doneMarker") : "__ZMODEM_DONE_0"
    remote_command = spec ? spec.fetch("command") : "/opt/homebrew/bin/rz -E; printf '\\n__ZMODEM_DONE_%s\\n' $?\n"
    write_bounded(writer,"cd #{Shellwords.escape(destination)}; PATH=/opt/homebrew/bin:/usr/bin:/bin; " + remote_command)
    received = read_until(reader, "**\x18B".b)
    marker = received.index("**\x18B".b)
    initial = received.byteslice(marker..)
    args = if spec
      ["/opt/homebrew/bin/sz", *spec.fetch("uploadArguments"), source]
    else
      ["/opt/homebrew/bin/sz", "-b", *(escape ? ["-e"] : []), "--", source]
    end
    local_in, local_out, local_err, transfer_wait = Open3.popen3(*args)
    local_in.binmode
    local_out.binmode
    local_err.binmode
    write_bounded(local_in,initial)
    ssh_output = +"".b
    diagnostics = +"".b
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + TIMEOUT
    streams = [reader, local_out, local_err]
    loop do
      raise "Transfer timed out (depth #{depth}, escape #{escape})" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      IO.select(streams, nil, nil, 0.1)&.first&.each do |io|
        chunk = io.read_nonblock(65_536, exception: false)
        next if chunk == :wait_readable
        if chunk.nil?
          streams.delete(io)
          next
        end
        if io == reader
          ssh_output << chunk
          write_bounded(local_in,chunk) if transfer_wait.alive?
        elsif io == local_out
          write_bounded(writer,chunk)
        else
          diagnostics << chunk
        end
      end
      break unless transfer_wait.alive?
    end
    status = transfer_wait.value
    # Flush any remaining sender trailer before asking the receiver for its exit.
    streams.delete(local_out)
    tail = local_out.read
    write_bounded(writer,tail) unless tail.empty?
    ssh_output << read_until(reader, "#{done_marker}\r\n") unless ssh_output.include?("#{done_marker}\r\n")
    target = File.join(destination, File.basename(source))
    hash_matches = File.file?(target) && Digest::SHA256.file(target).hexdigest == Digest::SHA256.file(source).hexdigest
    raise "Sender failed or bytes changed" unless status.success? && hash_matches
    marker = "__SHELL_RECOVERED_#{SecureRandom.hex(4)}__"
    write_bounded(writer,"printf '#{marker}\\n'\n")
    read_until(reader, "#{marker}\r\n")
    {name: "upload_#{depth}_ssh_hop", passed: true, sender_exit: status.exitstatus,
     sha256_matches: hash_matches, bytes: payload.bytesize, shell_recovered: true,
     ssh_escape_diagnostic: ssh_output.include?("The following connections are open:")}
  ensure
    [local_in, local_out, local_err, reader, writer].compact.each { |io| io.close unless io.closed? }
    if transfer_wait&.alive?
      Process.kill("TERM", transfer_wait.pid)
      transfer_wait.join(3)
    end
    stop_owned_ssh(ssh_pid)
    fixture&.stop
  end

  def self.probe_recovery(spec, cancel:)
    fixture = RuntimeSSHFixture.new
    reader = writer = ssh_pid = nil
    reader, writer, ssh_pid = PTY.spawn({"SSH_AUTH_SOCK" => nil}, "/usr/bin/ssh", *fixture.arguments)
    read_until(reader, "__SSH_READY\r\n")
    path = cancel ? "/opt/homebrew/bin:/usr/bin:/bin" : "/usr/bin:/bin"
    write_bounded(writer,"PATH=#{path}; " + spec.fetch("command"))
    if cancel
      read_until(reader, "**\x18B".b)
      write_bounded(writer,([24] * 8 + [8] * 8 + [3]).pack("C*"))
    end
    transcript = read_until(reader, "#{spec.fetch('doneMarker')}\r\n")
    unless cancel
      missing_marker = spec.fetch("doneMarker").sub("_DONE_", "_MISSING_")
      raise "Expected missing tool marker" unless transcript.include?(missing_marker)
      raise "Receiver started despite missing tool" if transcript.include?("**\x18B".b)
    end
    marker = "__AFTER_CANCEL_#{SecureRandom.hex(4)}__"
    write_bounded(writer,"printf '#{marker}\\n'\n")
    read_until(reader, "#{marker}\r\n")
    {name: cancel ? "cancel_recovers_shell" : "missing_rz_recovers_shell", passed: true, shell_recovered: true}
  ensure
    [reader, writer].compact.each { |io| io.close unless io.closed? }
    stop_owned_ssh(ssh_pid)
    fixture&.stop
  end

  def self.run
    report_dir = ARGV.fetch(0)
    raise "Expected report directory argument" if report_dir.to_s.empty?
    FileUtils.mkdir_p(report_dir)
    spec = ARGV[1] ? JSON.parse(File.read(ARGV[1])) : nil
    results = []
    begin
      Dir.mktmpdir("museterm-zmodem-ssh-") do |root|
        [1, 2].each { |depth| results << upload(root, depth: depth, escape: true, spec: spec) }
        if spec
          results << probe_recovery(spec, cancel: false)
          results << probe_recovery(spec, cancel: true)
        end
      end
    rescue StandardError => error
      results << {name: "transfer", passed: false, error: "#{error.class}: #{error.message}"}
    end
    report = {scope: "owned OpenSSH PTYs and synthetic ZMODEM uploads", results: results,
              passed: !results.empty? && results.all? { |row| row[:passed] }, recorded_at: Time.now.utc.iso8601}
    File.write(File.join(report_dir, "report.json"), JSON.pretty_generate(report) + "\n")
    lines = ["# ZMODEM SSH regression", "", "Scope: #{report[:scope]}", "", "Result: #{report[:passed] ? 'PASS' : 'FAIL'}", ""]
    results.each { |row| lines << "- #{row[:name]}: #{row[:passed] ? 'PASS' : 'FAIL'}#{row[:error] ? ' — ' + row[:error] : ''}" }
    File.write(File.join(report_dir, "report.md"), lines.join("\n") + "\n")
    puts JSON.generate(report)
    exit(report[:passed] ? 0 : 1)
  end
end

ZModemSSHRegression.run if $PROGRAM_NAME == __FILE__
