# frozen_string_literal: true

require "json"
require "net/http"
require "open3"
require "time"

directory = ARGV.shift
abort "Usage: ruby verify.rb NEW_DIRECTORY active=REQUEST revoked=REQUEST ..." unless directory && !ARGV.empty?
expected = File.read(File.expand_path("../../../museterm/AppVersion.swift", __dir__))[/static let value = "([^"]+)"/, 1]
http = Net::HTTP.new("127.0.0.1", Integer(ENV.fetch("OPS_PORT", "18787")), nil)
http.open_timeout = 3
http.read_timeout = 5
health = http.get("/healthz")
checks = { "服务版本与健康检查" => health.code == "200" && health["x-app-version"] == expected &&
                             JSON.parse(health.body) == { "ok" => true } }
invalid = http.post("/v1/webhooks/creem", "{}", "creem-signature" => "0" * 64)
checks["拒绝错误签名"] = invalid.code == "401"

root = ENV.fetch("OPS_SANDBOX_DIR")
catalog = JSON.parse(File.read(File.join(root, "OpsCatalog.json")))
abort "Expected a test catalog" unless catalog.fetch("mode") == "test"
ARGV.each do |entry|
  state, request = entry.split("=", 2)
  abort "Invalid scenario" unless %w[active revoked].include?(state) && request&.match?(/\Aops-[0-9a-f-]{36}\z/)
  order = JSON.parse(File.read(File.join(root, request + ".json")))
  product = catalog.fetch("products").find { |p| p.fetch("id") == order.fetch("product") }
  tier = { "pro" => "Pro", "agency" => "Agency" }.fetch(product.fetch("plan"))
  label = [tier, product.fetch("annual") ? "年付" : "月付", state == "active" ? "权益有效" : "权益已收回"].join(" · ")
  abort "Duplicate scenario" if checks.key?(label)
  _, _, status = Open3.capture3("node", File.join(__dir__, "order-test.cjs"), state, request)
  checks[label] = status.success?
end

report = { version: expected, checked_at: Time.now.utc.iso8601, passed: checks.values.all?, checks: checks }
Dir.mkdir(directory, 0o700)
File.write(File.join(directory, "verification.json"), JSON.pretty_generate(report) + "\n")
rows = checks.map { |label, ok| "| #{label} | #{ok ? '通过' : '失败'} |" }
lines = ["# MuseTerm Ops · Creem 沙盒权益复核", "", "v#{expected} · #{report[:checked_at]}", "",
         "核对 Creem 测试订单、金额、套餐与本机 Docker 权益。有效订单同时核对周期截止时间。未测试正式收款和 Mac 桌面端激活。",
         "", "| 检查 | 结果 |", "| --- | --- |", *rows]
File.write(File.join(directory, "verification.md"), lines.join("\n") + "\n")
puts lines
exit 1 unless report[:passed]
