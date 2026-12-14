#!/usr/bin/env ruby
require "json"
require "tmpdir"
require "fileutils"
require "securerandom"
require "digest"
require "time"
require "base64"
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
  {"sessionID" => info.fetch("id"), "generation" => info.fetch("generation"),
   "controlEpoch" => info.fetch("controlEpoch")}
end

binary = File.expand_path(ARGV.fetch(0))
base = Dir.mktmpdir("qso-", "/private/tmp")
root = File.join(base, "Runtime")
FileUtils.mkdir_p(root, mode: 0o700)
tools = File.join(base, "Tools")
FileUtils.mkdir_p(tools, mode: 0o700)
server = nil
client = nil
checks = []
failure = nil
begin
  token_id = SecureRandom.uuid
  File.write(File.join(tools, "mcp-principals.json"), JSON.generate([{
    "id" => token_id, "name" => "Synthetic secret", "digest" => Digest::SHA256.hexdigest("synthetic"),
    "createdAt" => Time.now.to_f - Time.utc(2001).to_f,
    "expiresAt" => Time.now.to_f + 3600 - Time.utc(2001).to_f, "revokedAt" => nil,
    "transports" => ["stdio"], "permissions" => ["secret.use"],
    "recordings" => {"mode" => "allExcept", "allow" => [], "deny" => [], "version" => 1},
    "executionContexts" => {"allowOnly" => nil, "deny" => []}, "policyVersion" => 1, "lastUsedAt" => nil
  }]))
  File.chmod(0o600, File.join(tools, "mcp-principals.json"))
  identity = {"tokenID" => token_id, "policyVersion" => 1, "connectionID" => SecureRandom.uuid,
              "purpose" => "secret_use", "transport" => "stdio"}

  log = File.join(root, "runtime.log")
  server = Process.spawn(binary, "--root", root, in: File::NULL, out: log, err: log)
  await { File.file?(File.join(root, "ui-capability")) }
  client = RuntimeProbeClient.new(root)
  raise "Missing feature" unless ok(client.request("list")).fetch("features").include?("secret_operation_v1")
  checks << "secret_operation_feature_negotiated"

  launch = {"executable" => "/bin/sh", "arguments" => ["-c", "sleep 30"], "directory" => root,
            "environment" => {"PATH" => "/usr/bin:/bin"}, "columns" => 80, "rows" => 24}
  session = ok(client.request("create", {"launch" => launch})).fetch("session")
  secret = "synthetic-secret-value-#{SecureRandom.hex(8)}"

  operation = SecureRandom.uuid
  payload = JSON.generate({"bindings" => {"db" => secret}, "parameters" => {"query" => "select 1"}})
  response = ok(client.request("protectedOperation", target(session).merge(
    "executionIdentity" => identity,
    "protectedRequest" => {"operationID" => operation, "executable" => "/bin/cat", "arguments" => [],
      "directory" => root, "stdinData" => Base64.strict_encode64(payload),
      "timeoutSeconds" => 3}), id: operation))
  raise "Status only failed" unless response.dig("protectedResult", "status") == "succeeded"
  raise "Secret leaked into status response" if JSON.generate(response).include?(secret)
  checks << "status_only_response_never_contains_secret"

  projected = SecureRandom.uuid
  projected_payload = JSON.generate({"status" => "ok", "leak" => secret})
  response = ok(client.request("protectedOperation", target(session).merge(
    "executionIdentity" => identity,
    "protectedRequest" => {"operationID" => projected, "executable" => "/bin/cat", "arguments" => [],
      "directory" => root, "stdinData" => Base64.strict_encode64(projected_payload),
      "timeoutSeconds" => 3, "projectedFields" => ["status"]}), id: projected))
  fields = response.dig("protectedResult", "fields") || {}
  raise "Projection failed" unless fields == {"status" => "ok"}
  raise "Unlisted field leaked" if JSON.generate(response).include?(secret)
  checks << "projection_returns_only_declared_fields"

  denied_id = SecureRandom.uuid
  denied = client.request("protectedOperation", target(session).merge(
    "executionIdentity" => identity.merge("policyVersion" => 99),
    "protectedRequest" => {"operationID" => denied_id, "executable" => "/bin/cat", "arguments" => [],
      "directory" => root, "stdinData" => Base64.strict_encode64("x"), "timeoutSeconds" => 3}), id: denied_id)
  raise "Stale policy accepted" unless denied["error"] == "execution_context_denied"
  checks << "stale_policy_version_rejected"

  invalid_id = SecureRandom.uuid
  invalid = ok(client.request("protectedOperation", target(session).merge(
    "executionIdentity" => identity,
    "protectedRequest" => {"operationID" => invalid_id, "executable" => "cat", "arguments" => [],
      "directory" => root, "stdinData" => Base64.strict_encode64("x"), "timeoutSeconds" => 3}), id: invalid_id))
  raise "Relative executable ran" unless invalid.dig("protectedResult", "status") == "invalid"
  checks << "relative_executable_rejected"

  slow_id = SecureRandom.uuid
  slow = ok(client.request("protectedOperation", target(session).merge(
    "executionIdentity" => identity,
    "protectedRequest" => {"operationID" => slow_id, "executable" => "/bin/sleep",
      "arguments" => ["5"], "directory" => root, "stdinData" => Base64.strict_encode64("x"),
      "timeoutSeconds" => 0.5}), id: slow_id))
  raise "Timeout not enforced" unless slow.dig("protectedResult", "status") == "timed_out"
  checks << "template_timeout_killed"

  checks << "plaintext_never_in_arguments" unless JSON.generate(operation).include?(secret)

  ok(client.request("close", target(session)))
  ok(client.request("shutdownIfEmpty"))
  await { Process.waitpid(server, Process::WNOHANG) }
  raise "Server failed" unless $?.success?
  server = nil
rescue => error
  failure = "#{error.class}: #{error.message}"
  if File.file?(File.join(root, "runtime.log"))
    tail = File.readlines(File.join(root, "runtime.log")).last(10).join
    failure += "\n#{tail}" unless tail.empty?
  end
ensure
  client&.close
  if server
    begin
      cleanup = RuntimeProbeClient.new(root)
      ok(cleanup.request("list")).fetch("sessions").each do |info|
        ok(cleanup.request("close", target(info)))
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
          "checks" => checks, "scope" => "synthetic secret and local template only; no real credential or Kubernetes"}
puts JSON.generate(report)
exit(failure ? 1 : 0)
