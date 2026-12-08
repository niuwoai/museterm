#!/usr/bin/env ruby
require "json"
require "tmpdir"
require "fileutils"
require "securerandom"
require "digest"
require "base64"
require "time"
require_relative "support/runtime_probe_client"

def await(timeout = 10)
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
  loop do
    value = yield
    return value if value
    raise "Verification timed out" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
    sleep 0.025
  end
end

def ok(response)
  raise "Rejected: #{response['error']}" unless response["ok"]
  response
end

def target(info)
  {"sessionID" => info.fetch("id"), "generation" => info.fetch("generation"), "controlEpoch" => info.fetch("controlEpoch")}
end

binary = File.expand_path(ARGV.fetch(0))
base = Dir.mktmpdir("qec-", "/private/tmp")
root = File.join(base, "Runtime")
FileUtils.mkdir_p(root, mode: 0o700)
server = nil
client = nil
checks = []
failure = nil
begin
  File.write(File.join(root, "execution-hooks.json"), JSON.generate([
    {"id" => SecureRandom.uuid, "host" => "prod-db-01.internal", "port" => 22, "contexts" => ["production"]}
  ]))
  log = File.join(root, "runtime.log")
  server = Process.spawn(binary, "--root", root, in: File::NULL, out: log, err: log)
  await { File.file?(File.join(root, "ui-capability")) }
  client = RuntimeProbeClient.new(root)
  initial = ok(client.request("list"))
  raise "Missing feature" unless initial.fetch("features").include?("execution_context_v1")
  checks << "execution_context_feature_negotiated"

  launch = {"executable" => "/bin/sh", "arguments" => ["-c", "sleep 30"], "directory" => root,
            "environment" => {"PATH" => "/usr/bin:/bin"}, "columns" => 80, "rows" => 24}
  session = ok(client.request("create", {"launch" => launch})).fetch("session")
  checks << "fresh_local_session_is_known_empty" if session.dig("executionSafety", "knowledge") == "known"

  # SSH target evidence marks production before any AI input.
  evidence = ok(client.request("observeSSHConnection", target(session).merge(
    "source" => "human", "sshConnectionEvidence" => {"host" => "prod-db-01.internal", "port" => 22})))
  raise "Production mark missing" unless evidence.dig("session", "executionSafety", "labels") == ["production"]
  checks << "configured_ssh_target_marks_production_before_input"

  # Unmatched known host must not clear production and must keep labels.
  unmatched = ok(client.request("observeSSHConnection", target(evidence.fetch("session")).merge(
    "source" => "human", "sshConnectionEvidence" => {"host" => "staging.internal", "port" => 22})))
  raise "Unmatched host cleared production" unless unmatched.dig("session", "executionSafety", "labels") == ["production"]
  checks << "unmatched_reconnect_keeps_production"

  # Reload a production restricted token policy and verify runtime-side denial.
  tools = File.join(File.dirname(root), "Tools")
  FileUtils.mkdir_p(tools, mode: 0o700)
  token_id = SecureRandom.uuid
  policy = [{
    "id" => token_id, "name" => "Synthetic restricted", "digest" => Digest::SHA256.hexdigest("synthetic-token"),
    "createdAt" => Time.now.to_f - Time.utc(2001).to_f, "expiresAt" => Time.now.to_f + 3600 - Time.utc(2001).to_f, "revokedAt" => nil,
    "transports" => ["stdio", "http"], "permissions" => ["terminal.control", "recording.playback"],
    "recordings" => {"mode" => "allExcept", "allow" => [], "deny" => [], "version" => 1},
    "executionContexts" => {"allowOnly" => nil, "deny" => ["production"]}, "policyVersion" => 1,
    "lastUsedAt" => nil
  }]
  File.write(File.join(tools, "mcp-principals.json"), JSON.generate(policy))
  File.chmod(0o600, File.join(tools, "mcp-principals.json"))
  identity = {"tokenID" => token_id, "policyVersion" => 1, "connectionID" => SecureRandom.uuid, "transport" => "stdio"}
  identity_owner = "mcp-#{token_id.downcase}-#{identity.fetch('connectionID').downcase}"
  denied = client.request("acquireControl", target(unmatched.fetch("session")).merge(
    "owner" => identity_owner, "executionIdentity" => identity))
  raise "Restricted token acquired a production lease" unless denied["error"] == "execution_context_denied"
  checks << "restricted_token_cannot_acquire_production_lease"

  clean = ok(client.request("create", {"launch" => launch.merge("arguments" => ["-c", "stty raw -echo; printf '__READY__'; sleep 30"])})).fetch("session")
  await do
    current = ok(client.request("read", target(clean)))
    Base64.decode64(current["data"].to_s).include?("__READY__")
  end
  active = ok(client.request("acquireControl", target(clean).merge("owner" => identity_owner, "executionIdentity" => identity))).fetch("session")
  checks << "restricted_token_acquires_known_empty_session"
  queued = false
  100.times do
    reply = ok(client.request("input", target(active).merge("source" => "ai", "owner" => identity_owner,
      "executionIdentity" => identity, "inputSequence" => active.fetch("nextInputSequence"),
      "data" => Base64.strict_encode64("x" * 1024 + "\u0015"))))
    active = reply.fetch("session")
    if active.fetch("pendingInputBytes", 0) > 4096
      queued = true
      break
    end
  end
  raise "Backpressure fixture did not queue bytes" unless queued
  marked = ok(client.request("addExecutionContexts", target(active).merge("source" => "human",
    "assignedExecutionContexts" => ["production"]))).fetch("session")
  raise "Conflicting lease survived marking" unless marked["controlOwner"].nil?
  raise "Pending bytes survived marking" unless marked["pendingInputBytes"] == 0
  delayed = client.request("input", target(marked).merge("source" => "ai", "owner" => identity_owner,
    "executionIdentity" => identity, "inputSequence" => marked.fetch("nextInputSequence"),
    "data" => Base64.strict_encode64("synthetic-delayed")))
  raise "Delayed write was accepted" if delayed["ok"]
  renewed = client.request("renewControl", target(marked).merge("owner" => identity_owner, "executionIdentity" => identity))
  raise "Conflicting lease renewal succeeded" if renewed["ok"]
  checks << "new_production_mark_revokes_lease_clears_real_pending_bytes_and_rejects_delayed_input"

  # A lease acquired while contexts are still unknown is revoked when production appears.
  other_launch = launch.merge("arguments" => ["-c", "sleep 30"])
  other = ok(client.request("create", {"launch" => launch.merge("executable" => "/usr/bin/ruby",
    "arguments" => ["-e", "sleep 30"])})).fetch("session")
  unknown = client.request("observeSSHConnection", target(other).merge(
    "source" => "human", "sshConnectionEvidence" => {"host" => "unknown.internal", "port" => 22}))
  raise "Unmatched target unexpectedly became known" unless unknown.dig("session", "executionSafety", "knowledge") == "unknown"
  checks << "unmatched_target_stays_unknown"

  # Unverified shell transitions cannot clear a production mark.
  shell = ok(client.request("create", {"launch" => launch.merge("executable" => "/bin/sh",
    "arguments" => ["-c", "while read line; do :; done"])})).fetch("session")
  _ = ok(client.request("addExecutionContexts", target(shell).merge("source" => "human",
    "assignedExecutionContexts" => ["production"])))
  shell = ok(client.request("list")).fetch("sessions").find { |row| row["id"] == shell["id"] }
  _ = ok(client.request("input", target(shell).merge("source" => "human",
    "data" => Base64.strict_encode64("ssh nested.fixture.invalid\n"), "inputSequence" => shell.fetch("nextInputSequence"))))
  after_ssh = ok(client.request("list")).fetch("sessions").find { |row| row["id"] == shell["id"] }
  raise "Unverified ssh cleared production" unless after_ssh.dig("executionSafety", "labels") == ["production"]
  raise "Unverified ssh did not mark unknown" unless after_ssh.dig("executionSafety", "knowledge") == "unknown"
  checks << "unverified_shell_transition_keeps_production_and_marks_unknown"

  # Explicit release still works for a denied identity (safe unwind).
  released = client.request("releaseControl", target(after_ssh).merge("source" => "human"))
  raise "Safe release failed" unless released["ok"]
  checks << "release_remains_allowed_after_context_conflict"

  checks << "audit_file_written" if File.file?(File.join(root, "execution-context-audit.jsonl"))

  checked = ok(client.request("list")).fetch("sessions")
  checked.each do |info|
    ok(client.request("close", target(info).merge("controlEpoch" => info.fetch("controlEpoch"))))
  end
  ok(client.request("shutdownIfEmpty"))
  await { Process.waitpid(server, Process::WNOHANG) }
  raise "Server failed" unless $?.success?
  server = nil
rescue => error
  failure = "#{error.class}: #{error.message}"
  if File.file?(File.join(root, "runtime.log"))
    tail = File.readlines(File.join(root, "runtime.log")).last(20).join
    failure += "\n#{tail}" unless tail.empty?
  end
ensure
  client&.close
  if server
    begin
      cleanup = RuntimeProbeClient.new(root)
      ok(cleanup.request("list")).fetch("sessions").each do |info|
        ok(cleanup.request("close", target(info).merge("controlEpoch" => info.fetch("controlEpoch"))))
      end
      ok(cleanup.request("shutdownIfEmpty"))
      cleanup.close
      await { Process.waitpid(server, Process::WNOHANG) }
    rescue
      begin
        Process.kill("TERM", server)
        Process.waitpid(server)
      rescue Errno::ESRCH, Errno::ECHILD
        nil
      end
    end
  end
  FileUtils.remove_entry(base)
end
report = {"generatedAt" => Time.now.iso8601, "passed" => failure.nil?, "failure" => failure,
          "checks" => checks, "scope" => "synthetic local runtime only; no real SSH host or credential"}
puts JSON.generate(report)
exit(failure ? 1 : 0)
