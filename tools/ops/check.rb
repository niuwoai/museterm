# frozen_string_literal: true

require "json"
require "open3"
require "time"

# Local proof of concept. Only the two fixed system binaries below may run.
module OpsCheck
  LIMIT_SECONDS = 5
  SIGNALS = %w[disk memory].freeze
  COMMANDS = {
    "disk" => ["/bin/df", "-Pk", "/"],
    "memory" => ["/bin/cat", "/proc/meminfo"]
  }.freeze
  Result = Struct.new(:state, :text, keyword_init: true)

  class Probe
    def initialize(timeout: LIMIT_SECONDS)
      @timeout = timeout
    end

    def call(name)
      return Result.new(state: "unavailable") if name == "memory" && RUBY_PLATFORM !~ /linux/

      Open3.popen2({"LC_ALL" => "C"}, *command(name), err: File::NULL) do |input, output, process|
        input.close
        begin
          return Result.new(state: "timeout") unless process.join(@timeout)

          status = process.value.exitstatus
          return Result.new(state: "unknown") unless status
          return Result.new(state: "failed") unless status.zero?

          Result.new(state: "measured", text: output.read)
        ensure
          stop(process) if process.alive?
        end
      end
    rescue SystemCallError
      Result.new(state: "unavailable")
    end

    private

    def command(name)
      COMMANDS.fetch(name)
    end

    def stop(process)
      Process.kill("KILL", process.pid)
    rescue Errno::ESRCH
      # The child may have exited between alive? and kill.
      process.join
    end
  end

  def self.disk(text)
    fields = text.lines.last.to_s.split
    return unless fields.last == "/" && fields[-2]&.match?(/\A\d{1,3}%\z/)

    fields[-2].to_i
  end

  def self.memory(text)
    total, available = %w[MemTotal MemAvailable].map do |key|
      text[/^#{key}:\s+(\d+)\s+kB$/, 1]&.to_i
    end
    return unless total&.positive? && available&.between?(0, total)

    (100.0 * (total - available) / total).round
  end

  def self.measure(name, result)
    return {state: result.state} unless result.state == "measured"

    percent = name == "disk" ? disk(result.text) : memory(result.text)
    return {state: "unknown"} unless percent&.between?(0, 100)

    {state: "measured", percent: percent}
  end

  def self.snapshot(probe: Probe.new, cancelled: -> { false })
    stopped = false
    checks = SIGNALS.to_h do |name|
      check = if stopped || cancelled.call
                {state: "skipped"}
              else
                measure(name, probe.call(name))
              end
      stopped = check[:state] != "measured"
      [name, check]
    end
    {schema: 1, checkedAt: Time.now.utc.iso8601, checks: checks}
  end

  def self.save(path, data)
    File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
      file.write(JSON.pretty_generate(data))
    end
  end
end

if $PROGRAM_NAME == __FILE__
  abort "Usage: ruby check.rb --local NEW_FILE.json" unless ARGV.size == 2 && ARGV.first == "--local"
  begin
    report = OpsCheck.snapshot
    OpsCheck.save(ARGV.last, report)
    puts JSON.generate(report)
    exit 2 unless report.fetch(:checks).values.all? { |check| check[:state] == "measured" }
  rescue SystemCallError => e
    abort "Cannot create snapshot (#{e.class}). Choose a new writable path."
  end
end
