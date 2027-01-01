# frozen_string_literal: true

require "fileutils"
require "rbconfig"
require_relative "production_site"

abort "Usage: ruby tools/ops/prepare_railway.rb NEW_DIRECTORY" unless ARGV.length == 1
directory = File.expand_path(ARGV.first)
Dir.mkdir(directory)
public_dir = File.join(directory, "public")
system(RbConfig.ruby, File.join(__dir__, "build_site.rb"), public_dir, exception: true)
ProductionSite.publish(public_dir)
slugs = Dir.children(public_dir).grep(/\.html\z/).sort.reject { |name| name == "index.html" }
abort "Unexpected page name" unless slugs.all? { |name| name.match?(/\A[a-z0-9-]+\.html\z/) }
pattern = slugs.map { |name| File.basename(name, ".html") }.join("|")
version = File.read(File.expand_path("../../museterm/AppVersion.swift", __dir__))[/static let value = "([^"]+)"/, 1]
abort "Invalid release version" unless version&.match?(/\A\d+\.\d+\.\d+(?:-rc\d+)?\z/)
%w[Dockerfile railway.json default.conf.template].each do |file|
  source = File.read(File.join(__dir__, "railway", file))
  source.gsub!("__PAGE_NAMES__", pattern)
  File.write(File.join(directory, file), source.gsub("__VERSION__", version).gsub("__GA_POLICY__", ProductionSite::POLICY))
end
Dir.children(public_dir).each do |name|
  file = File.join(public_dir, name)
  allowed = name.match?(/\.(html|css|png|webp|mp4|js)\z/) || %w[sitemap.xml robots.txt museterm-agents.zip].include?(name)
  abort "Unexpected asset" unless File.file?(file) && !File.symlink?(file) && allowed
  next if name.end_with?(".mp4", ".png", ".webp", ".zip")
  abort "Unexpected private preview data" if File.read(file).match?(%r{creem_test_|creem_claim_|creem\.io/test/|window.creemTestLinks\s*=|/Users/})
end
puts "Railway site v#{version} ready"
