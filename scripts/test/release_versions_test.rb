#!/usr/bin/env ruby
# encoding: UTF-8
# frozen_string_literal: true
require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "yaml"
require_relative "../check_release_versions"

class ReleaseVersionsTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir("museterm-release-ci-")
    @reports = Dir.mktmpdir("museterm-release-ci-reports-")
    write_versions
  end

  def teardown
    FileUtils.remove_entry(@root)
    FileUtils.remove_entry(@reports)
  end

  def test_valid_version_chain_and_all_configurations
    report = check
    assert report[:passed], report.inspect
    assert_equal 2, report[:values][:marketing_count]
    assert_equal 3, report[:values][:build_count]
  end

  def test_added_targets_are_checked_without_hardcoded_counts
    append("museterm.xcodeproj/project.pbxproj", "MARKETING_VERSION = \"1.2.3\";\nCURRENT_PROJECT_VERSION = 42;\n")
    assert check[:passed]
    append("museterm.xcodeproj/project.pbxproj", "MARKETING_VERSION = \"1.2.4\";\n")
    assert_failure "MARKETING_VERSION"
  end

  def test_one_marketing_version_mismatch_is_rejected
    replace("museterm.xcodeproj/project.pbxproj", '"1.2.3"', '"1.2.4"')
    assert_failure "MARKETING_VERSION"
  end

  def test_one_build_mismatch_is_rejected
    replace("museterm.xcodeproj/project.pbxproj", "CURRENT_PROJECT_VERSION = 42;", "CURRENT_PROJECT_VERSION = 43;")
    assert_failure "CURRENT_PROJECT_VERSION"
  end

  def test_missing_project_settings_are_rejected
    write("museterm.xcodeproj/project.pbxproj", "// no release settings\n")
    assert_failure "MARKETING_VERSION"
    assert_failure "CURRENT_PROJECT_VERSION"
  end

  def test_invalid_and_duplicate_app_versions_are_rejected
    %w[01.2.3 1.2 v1.2.3 1.2.3-rc0].each do |version|
      write_versions(version: version)
      assert_failure "AppVersion"
    end
    write_versions
    append("museterm/AppVersion.swift", "static let value = \"1.2.3\"\n")
    assert_failure "AppVersion"
  end

  def test_rc_version_is_not_a_substring_match_for_stable
    write_versions(version: "1.2.3-rc2")
    assert check[:passed]
    replace("ARCHITECTURE.md", "1.2.3-rc2", "1.2.3")
    assert_failure "ARCHITECTURE.md version"
  end

  def test_document_headers_must_match_even_when_body_has_correct_version
    %w[PRODUCT_OVERVIEW.md ARCHITECTURE.md].each do |path|
      write_versions
      replace(path, "1.2.3", "1.2.4")
      append(path, "\nHistorical v1.2.3 is not the current header.\n")
      assert_failure "#{path} version"
    end
  end

  def test_changelog_top_release_and_build_must_match
    replace("CHANGELOG.md", "[1.2.3]", "[1.2.4]")
    assert_failure "CHANGELOG version"
    write_versions
    replace("CHANGELOG.md", "Build **42**", "Build **43**")
    assert_failure "CHANGELOG build"
  end

  def test_product_build_must_match
    replace("PRODUCT_OVERVIEW.md", "Build 42", "Build 43")
    assert_failure "PRODUCT_OVERVIEW build"
  end

  def test_missing_metadata_is_reported
    File.unlink(File.join(@root, "ARCHITECTURE.md"))
    assert_failure "read:ARCHITECTURE.md"
  end

  def test_metadata_symlinks_are_not_followed_outside_checkout
    outside = File.join(@reports, "outside.txt")
    File.write(outside, "not metadata")
    File.unlink(File.join(@root, "ARCHITECTURE.md"))
    File.symlink(outside, File.join(@root, "ARCHITECTURE.md"))
    assert_failure "read:ARCHITECTURE.md"
  end

  def test_invalid_encoding_is_reported_without_printing_file_contents
    write("ARCHITECTURE.md", "\xFF".b)
    report = check
    refute report[:passed]
    assert report[:checks].any? { |row| row[:name] == "read:ARCHITECTURE.md" && !row[:passed] }
    refute JSON.generate(report).include?("\xFF".b)
  end

  def test_cli_writes_json_and_markdown_on_success_and_failure
    [true, false].each do |valid|
      write("ARCHITECTURE.md", "broken\n") unless valid
      script = File.expand_path("../check_release_versions.rb", __dir__)
      _, _, status = Open3.capture3(RbConfig.ruby, script, "--root", @root, "--report-dir", @reports)
      assert_equal(valid ? 0 : 1, status.exitstatus)
      report = JSON.parse(File.read(File.join(@reports, "report.json")))
      assert_equal valid, report["passed"]
      assert_includes File.read(File.join(@reports, "report.md")), valid ? "PASS" : "FAIL"
    end
  end

  def test_lightweight_tag_on_default_branch_without_checker_in_tag_tree
    init_git
    git("tag", "v1.2.3")
    refute File.exist?(File.join(@root, "scripts/check_release_versions.rb"))
    assert check(tag: "v1.2.3")[:passed]
  end

  def test_annotated_tag_is_peeled_to_commit
    init_git
    git("tag", "-a", "v1.2.3", "-m", "test release")
    report = check(tag: "v1.2.3")
    assert report[:passed], report.inspect
    assert_equal git("rev-parse", "HEAD"), report[:values][:tag_commit]
  end

  def test_tag_version_mismatch_is_rejected
    init_git
    git("tag", "v1.2.4")
    assert_failure "Tag version", tag: "v1.2.4"
  end

  def test_missing_tag_or_default_branch_is_rejected
    init_git
    assert_failure "Tag exists", tag: "v1.2.3"
    git("tag", "v1.2.3")
    assert_failure "Default branch available", tag: "v1.2.3", main_ref: "refs/remotes/origin/missing"
  end

  def test_unmerged_tag_is_rejected
    init_git
    git("checkout", "-b", "unmerged")
    write("side.txt", "side branch")
    commit
    git("tag", "v1.2.3")
    assert_failure "Tag merged into default branch", tag: "v1.2.3"
  end

  def test_wrong_checkout_is_rejected_even_if_metadata_matches
    init_git
    git("tag", "v1.2.3")
    write("later.txt", "later commit")
    commit
    git("update-ref", "refs/remotes/origin/main", "HEAD")
    assert_failure "Tag checkout", tag: "v1.2.3"
  end

  def test_dirty_tag_tree_is_rejected
    init_git
    git("tag", "v1.2.3")
    append("ARCHITECTURE.md", "\nUncommitted edit\n")
    assert_failure "Clean tag checkout", tag: "v1.2.3"
  end

  def test_merge_tag_checks_its_own_tree
    init_git
    git("checkout", "-b", "release")
    write("release.txt", "release branch")
    commit
    git("checkout", "main")
    write("main.txt", "default branch")
    commit
    git("merge", "--no-ff", "release", "-m", fixture_message)
    git("update-ref", "refs/remotes/origin/main", "HEAD")
    git("tag", "v1.2.3")
    report = check(tag: "v1.2.3")
    assert report[:passed], report.inspect
    assert_equal git("rev-parse", "HEAD"), report[:values][:tag_commit]
  end

  def test_untrusted_tag_arguments_are_rejected_before_git
    ["main", "../main", "v1.2.3;touch marker", "v1.2.3\nmain", "--help"].each do |tag|
      assert_failure "Tag format", tag: tag
    end
    refute File.exist?(File.join(@root, "marker"))
  end

  def test_workflow_is_read_only_and_supports_manual_old_tags
    text = workflow_text
    assert_empty ReleaseVersionChecks.workflow_violations(text)
    assert_includes text, "workflow_dispatch:"
    assert_includes text, "fetch-depth: 0"
    assert_includes text, "github.event.pull_request.head.sha"
    assert_includes text, "github.event.repository.default_branch"
    assert_includes text, "RELEASE_TAG:"
  end

  def test_workflow_guard_rejects_release_writes_and_secret_usage
    ["gh release create v1.2.3", "codesign --force example", "xcrun notarytool submit example",
     "ossutil cp example", "npm publish", "security import example", "${{ secrets.RELEASE_KEY }}"].each do |command|
      document = YAML.safe_load(workflow_text, aliases: false)
      document.fetch("jobs").fetch("versions").fetch("steps") << { "run" => command }
      refute_empty ReleaseVersionChecks.workflow_violations(YAML.dump(document)), command
    end
  end

  def test_workflow_guard_rejects_elevated_job_permissions_and_persisted_tokens
    document = YAML.safe_load(workflow_text, aliases: false)
    document.fetch("jobs").fetch("versions")["permissions"] = { "contents" => "write" }
    refute_empty ReleaseVersionChecks.workflow_violations(YAML.dump(document))
    document = YAML.safe_load(workflow_text, aliases: false)
    document.fetch("jobs").fetch("versions").fetch("steps").first.fetch("with")["persist-credentials"] = true
    refute_empty ReleaseVersionChecks.workflow_violations(YAML.dump(document))
  end

  private

  def check(**options)
    ReleaseVersionChecks::Checker.new(root: @root, **options).run
  end

  def assert_failure(name, **options)
    report = check(**options)
    refute report[:passed], report.inspect
    assert report[:checks].any? { |row| row[:name] == name && !row[:passed] }, report.inspect
  end

  def write(path, content)
    target = File.join(@root, path)
    FileUtils.mkdir_p(File.dirname(target))
    File.binwrite(target, content)
  end

  def append(path, content)
    File.open(File.join(@root, path), "ab") { |file| file.write(content) }
  end

  def replace(path, from, to)
    write(path, File.read(File.join(@root, path), encoding: "UTF-8").sub(from, to))
  end

  def write_versions(version: "1.2.3", build: "42")
    write("museterm/AppVersion.swift", "enum AppVersion {\n  static let value = \"#{version}\"\n}\n")
    write("museterm.xcodeproj/project.pbxproj", ("MARKETING_VERSION = \"#{version}\";\n" * 2) + ("CURRENT_PROJECT_VERSION = #{build};\n" * 3))
    write("CHANGELOG.md", "# Changelog\n\n## [#{version}] - 2026-12-08\n\n- Build **#{build}**\n\n## [0.9.0]\n")
    write("PRODUCT_OVERVIEW.md", "# Product\n\n> 当前版本：v#{version}（Build #{build}）\n")
    write("ARCHITECTURE.md", "# Architecture\n\n> 当前版本：v#{version}\n")
  end

  def init_git
    git("init", "-b", "main")
    git("config", "user.name", "Release CI Fixture")
    git("config", "user.email", "ci@example.invalid")
    git("config", "commit.gpgsign", "false")
    git("config", "tag.gpgsign", "false")
    commit
    git("update-ref", "refs/remotes/origin/main", "HEAD")
  end

  def fixture_message
    "Release CI fixture\n\nCo-Authored-By: Claude Code <noreply@anthropic.com>"
  end

  def commit
    git("add", ".")
    git("commit", "-m", fixture_message)
  end

  def git(*arguments)
    output, error, status = Open3.capture3({ "GIT_CONFIG_NOSYSTEM" => "1", "GIT_CONFIG_GLOBAL" => File::NULL },
                                         "git", "-C", @root, *arguments)
    raise "Fixture git #{arguments.first} failed: #{error}" unless status.success?
    output.strip
  end

  def workflow_text
    File.read(File.expand_path("../../.github/workflows/release.yml", __dir__), encoding: "UTF-8")
  end
end
