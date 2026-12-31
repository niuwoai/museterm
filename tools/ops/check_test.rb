# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "check"

class OpsCheckTest < Minitest::Test
  DISK = "Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/root 100 91 9 91% /\n"
  MEMORY = "MemTotal:       1000 kB\nMemAvailable:    220 kB\n"

  def measured(text)
    OpsCheck::Result.new(state: "measured", text: text)
  end

  def test_linux_percentages
    probe = ->(name) { measured(name == "disk" ? DISK : MEMORY) }
    result = OpsCheck.snapshot(probe: probe).fetch(:checks)
    assert_equal [91, 78], result.values.map { |check| check[:percent] }
  end

  def test_unknown_readings
    ["", "not a reading", DISK.sub("91%", "191%"), DISK.sub("91%", "-1%")].each do |text|
      assert_equal "unknown", OpsCheck.measure("disk", measured(text))[:state]
    end
    [MEMORY.sub("220", "1020"), MEMORY.sub("1000", "0"), ""].each do |text|
      assert_equal "unknown", OpsCheck.measure("memory", measured(text))[:state]
    end
  end

  def test_stop_after_failure
    %w[failed timeout unavailable unknown].each do |state|
      calls = []
      probe = lambda do |name|
        calls << name
        OpsCheck::Result.new(state: state)
      end
      response = OpsCheck.snapshot(probe: probe)
      assert_equal ["disk"], calls
      assert_equal [state, "skipped"], response[:checks].values.map { |check| check[:state] }
    end
  end

  def test_cancel_between_steps
    called = false
    probe = lambda do |_name|
      called = true
      measured(DISK)
    end
    result = OpsCheck.snapshot(probe: probe, cancelled: -> { called })
    assert_equal "skipped", result[:checks]["memory"][:state]
  end

  def test_process_status
    probe = OpsCheck::Probe.new
    probe.stub(:command, ["/usr/bin/false"]) do
      assert_equal "failed", probe.call("disk").state
    end
  end

  def test_timeout_stops_child
    probe = OpsCheck::Probe.new(timeout: 0.05)
    probe.stub(:command, ["/bin/sleep", "2"]) do
      assert_equal "timeout", probe.call("disk").state
    end
  end

  def test_no_raw_output_or_overwrite
    report = OpsCheck.snapshot(probe: ->(name) { measured(name == "disk" ? DISK : MEMORY) })
    Dir.mktmpdir do |dir|
      path = File.join(dir, "snapshot.json")
      OpsCheck.save(path, report)
      assert_equal 0, File.stat(path).mode & 0o077
      refute_includes File.read(path), "/dev/root"
      assert_raises(Errno::EEXIST) { OpsCheck.save(path, {}) }
    end
  end
end
