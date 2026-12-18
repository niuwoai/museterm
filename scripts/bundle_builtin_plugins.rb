#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "json"

output_root = ARGV[0]
abort("usage: #{$PROGRAM_NAME} <output-bundled-plugins-dir>") if output_root.nil? || output_root.empty?

repo_root = File.expand_path("..", __dir__)
bundled_sources = [
  File.join(repo_root, "examples", "museterm-agy-optimizer")
]

FileUtils.rm_rf(output_root)
FileUtils.mkdir_p(output_root)

bundled_sources.each do |source_dir|
  package_path = File.join(source_dir, "package.json")
  abort("missing bundled plugin manifest: #{package_path}") unless File.file?(package_path)

  manifest = JSON.parse(File.read(package_path))
  package_id = manifest["name"]
  entry = manifest.dig("museterm", "entry")
  abort("invalid bundled plugin manifest in #{package_path}") if package_id.to_s.empty? || entry.to_s.empty?

  entry_source = File.join(source_dir, entry)
  abort("missing compiled plugin entry: #{entry_source}") unless File.file?(entry_source)

  dir_name = package_id.gsub("/", "__")
  dest_dir = File.join(output_root, dir_name)
  dest_entry = File.join(dest_dir, entry)

  FileUtils.mkdir_p(File.dirname(dest_entry))
  FileUtils.cp(package_path, File.join(dest_dir, "package.json"))
  FileUtils.cp(entry_source, dest_entry)
end
