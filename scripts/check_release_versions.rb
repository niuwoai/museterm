#!/usr/bin/env ruby
# encoding: UTF-8
# frozen_string_literal: true

require "json"
require "open3"
require "optparse"
require "fileutils"
require "time"
require "yaml"

# Read-only release metadata checks. It never builds, signs, uploads or edits a
# release. The caller selects a clean checkout when checking a published tag.
module ReleaseVersionChecks
  VERSION = /\A(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)(?:-rc[1-9]\d*)?\z/
  BUILD = /\A[1-9]\d*\z/
  MAXIMUM_METADATA_BYTES = 1024 * 1024
  FILES = {
    app: "museterm/AppVersion.swift",
    project: "museterm.xcodeproj/project.pbxproj",
    changelog: "CHANGELOG.md",
    overview: "PRODUCT_OVERVIEW.md",
    architecture: "ARCHITECTURE.md"
  }.freeze

  class Checker
    attr_reader :checks, :values

    def initialize(root:, tag: nil, main_ref: "refs/remotes/origin/main")
      @root = File.realpath(root)
      @tag = tag.to_s.empty? ? nil : tag
      @main_ref = main_ref
      @checks = []
      @values = {}
    end

    def run
      documents = FILES.to_h { |key, path| [key, read_metadata(path)] }
      parse_versions(documents)
      check_tag if @tag
      { passed: checks.all? { |check| check[:passed] }, checked_at: Time.now.utc.iso8601,
        source: @root, tag: safe_version(@tag.to_s.delete_prefix("v")) && @tag,
        values: values, checks: checks }
    end

    private

    def record(name, passed, detail)
      checks << { name: name, passed: !!passed, detail: detail }
    end

    def read_metadata(relative)
      path = File.join(@root, relative)
      resolved = File.realpath(path)
      unless resolved.start_with?(@root + File::SEPARATOR) && !File.symlink?(path) && File.file?(path)
        record("read:#{relative}", false, "Metadata must be a regular file inside the checkout")
        return ""
      end
      if File.size(path) > MAXIMUM_METADATA_BYTES
        record("read:#{relative}", false, "Metadata exceeds the size limit")
        return ""
      end
      text = File.read(path, encoding: "UTF-8")
      unless text.valid_encoding?
        record("read:#{relative}", false, "Metadata is not valid UTF-8")
        return ""
      end
      text
    rescue SystemCallError, IOError
      record("read:#{relative}", false, "Required metadata file could not be read")
      ""
    end

    def safe_version(value)
      value.is_a?(String) && value.match?(VERSION) ? value : nil
    end

    def setting_values(project, name)
      project.scan(/^\s*#{Regexp.escape(name)}\s*=\s*([^;]+);/).flatten.map do |value|
        value.strip.sub(/\A"(.*)"\z/, '\\1')
      end
    end

    def parse_versions(documents)
      app_versions = documents[:app].scan(/^\s*static\s+let\s+value\s*=\s*"([^"]+)"/).flatten
      app = app_versions.one? ? safe_version(app_versions.first) : nil
      values[:app_version] = app
      record("AppVersion", !app.nil?, "Exactly one stable or rc version is required")

      marketing = setting_values(documents[:project], "MARKETING_VERSION")
      values[:marketing_count] = marketing.size
      values[:marketing_versions] = marketing.map { |version| safe_version(version) || "(invalid)" }
      record("MARKETING_VERSION", app && !marketing.empty? && marketing.all? { |version| version == app },
             "All #{marketing.size} marketing versions must equal AppVersion")

      builds = setting_values(documents[:project], "CURRENT_PROJECT_VERSION")
      build = builds.first
      valid_build = build && build.match?(BUILD) && builds.all? { |value| value == build }
      values[:build_count] = builds.size
      values[:build_version] = valid_build ? build : nil
      record("CURRENT_PROJECT_VERSION", valid_build, "All #{builds.size} build numbers must be the same positive integer")

      changelog = documents[:changelog][/^## \[([^\]]+)\]/, 1]
      first_section = documents[:changelog].split(/^## /, 3)[1].to_s
      changelog_build = first_section[/Build\s+(?:\*\*)?(\d+)(?:\*\*)?/, 1]
      values[:changelog_version] = safe_version(changelog)
      record("CHANGELOG version", app && changelog == app, "The first release heading must equal AppVersion")
      record("CHANGELOG build", valid_build && changelog_build == build, "The first release section must contain the current build number")

      %i[overview architecture].each do |key|
        header = documents[key].lines.first(5).join
        version = header[/当前版本：\s*v([^\s（]+)/, 1]
        values["#{key}_version".to_sym] = safe_version(version)
        record("#{FILES[key]} version", app && version == app, "The version in the document header must equal AppVersion")
      end
      overview_build = documents[:overview].lines.first(5).join[/Build\s+(\d+)/, 1]
      record("PRODUCT_OVERVIEW build", valid_build && overview_build == build, "The document header build must equal CURRENT_PROJECT_VERSION")
    end

    def git(*arguments)
      output, error, status = Open3.capture3("git", "-C", @root, *arguments)
      [output.strip, status.success?, error]
    end

    def resolve_commit(reference)
      output, success, = git("rev-parse", "--verify", "--end-of-options", "#{reference}^{commit}")
      success && output.match?(/\A[0-9a-f]{40,64}\z/) ? output : nil
    end

    def check_tag
      version = @tag.start_with?("v") ? safe_version(@tag.delete_prefix("v")) : nil
      record("Tag format", !version.nil?, "Tag must be v followed by a stable or rc version")
      return unless version
      record("Tag version", version == values[:app_version], "Tag version must equal the checked-out release version")
      tag_commit = resolve_commit("refs/tags/#{@tag}")
      head_commit = resolve_commit("HEAD")
      record("Tag exists", !tag_commit.nil?, "The tag must resolve to a commit in this checkout")
      return unless tag_commit
      values[:tag_commit] = tag_commit
      record("Tag checkout", head_commit == tag_commit, "HEAD must be the exact peeled tag commit, including its merge tree")
      _, clean, = git("diff", "--quiet", "HEAD", "--")
      untracked, listed, = git("ls-files", "--others", "--exclude-standard")
      record("Clean tag checkout", clean && listed && untracked.empty?, "Tag checks require an unmodified source checkout")

      main_commit = resolve_commit(@main_ref)
      record("Default branch available", !main_commit.nil?, "Fetch complete history and the configured default branch")
      return unless main_commit
      values[:default_branch_commit] = main_commit
      _, merged, = git("merge-base", "--is-ancestor", tag_commit, main_commit)
      record("Tag merged into default branch", merged, "The tag commit must already be an ancestor of the default branch")
    end
  end

  def self.workflow_violations(text)
    document = YAML.safe_load(text, aliases: false)
    return ["Workflow must be a mapping"] unless document.is_a?(Hash)
    errors = []
    read_only = { "contents" => "read" }
    errors << "Workflow permissions must be contents: read" unless document["permissions"] == read_only
    events = document["on"] || document[true] || {}
    errors << "pull_request_target is forbidden" if events.is_a?(Hash) && events.key?("pull_request_target")
    strings = []
    visit = lambda do |value|
      case value
      when Hash
        value.each { |key, child| strings << key.to_s; visit.call(child) }
      when Array then value.each { |child| visit.call(child) }
      when String then strings << value
      end
    end
    visit.call(document)
    forbidden = /\b(?:codesign|notarytool|stapler|altool|ossutil)\b|\bgh\s+release\b|action-gh-release|\bnpm\s+publish\b|\bsecurity\s+import\b|\bxcodebuild\b|secrets\s*\./i
    errors << "Release publishing commands or secrets are forbidden" if strings.any? { |value| value.match?(forbidden) }
    document.fetch("jobs", {}).each_value do |job|
      if job.key?("permissions") && job["permissions"] != read_only
        errors << "Job permissions must not elevate the workflow token"
      end
      Array(job["steps"]).each do |step|
        next unless step["uses"].to_s.start_with?("actions/checkout@")
        errors << "Checkout credentials must not persist" unless step.fetch("with", {})["persist-credentials"] == false
      end
    end
    errors
  rescue Psych::Exception
    ["Workflow is not valid safe YAML"]
  end

  def self.markdown(report)
    lines = ["# Release version checks", "", "Result: **#{report[:passed] ? 'PASS' : 'FAIL'}**", "",
             "| Check | Result | Detail |", "| --- | --- | --- |"]
    report[:checks].each do |check|
      detail = check[:detail].gsub("|", "\\|").gsub(/[\r\n]/, " ")
      lines << "| #{check[:name]} | #{check[:passed] ? 'PASS' : 'FAIL'} | #{detail} |"
    end
    lines << ""
    lines.join("\n")
  end

  def self.main(argv)
    options = { root: File.expand_path("..", __dir__), report_dir: "reports/release-ci",
                main_ref: "refs/remotes/origin/main" }
    OptionParser.new do |parser|
      parser.banner = "Usage: check_release_versions.rb --root PATH [--tag vVERSION] [--main-ref REF] [--report-dir PATH]"
      parser.on("--root PATH") { |value| options[:root] = File.expand_path(value) }
      parser.on("--tag TAG") { |value| options[:tag] = value }
      parser.on("--main-ref REF") { |value| options[:main_ref] = value }
      parser.on("--report-dir PATH") { |value| options[:report_dir] = File.expand_path(value) }
    end.parse!(argv)
    report = Checker.new(root: options[:root], tag: options[:tag], main_ref: options[:main_ref]).run
    FileUtils.mkdir_p(options[:report_dir])
    File.write(File.join(options[:report_dir], "report.json"), JSON.pretty_generate(report) + "\n", encoding: "UTF-8")
    summary = markdown(report)
    File.write(File.join(options[:report_dir], "report.md"), summary, encoding: "UTF-8")
    if (path = ENV["GITHUB_STEP_SUMMARY"]) && !path.empty?
      File.open(path, "a:UTF-8") { |file| file.write(summary) }
    end
    puts summary
    report[:passed] ? 0 : 1
  rescue OptionParser::ParseError
    warn "Invalid release-check arguments"
    2
  rescue SystemCallError, IOError
    warn "Could not initialize release checks or write the reports"
    2
  end
end

exit ReleaseVersionChecks.main(ARGV) if $PROGRAM_NAME == __FILE__
