# frozen_string_literal: true

require "fileutils"
require "json"
require_relative "site_pages"

def test_links(file)
  catalog = JSON.parse(File.read(file))
  abort "Expected a test store" unless catalog["mode"] == "test"
  products = catalog.fetch("products")
  links = {}
  products.each do |item|
    id = item.fetch("id")
    url = item.fetch("checkout")
    valid = id.match?(/\Aprod_[\w-]{1,96}\z/) &&
      url.match?(%r{\Ahttps://(?:www\.)?creem\.io/test/(?:payment|product)/#{Regexp.escape(id)}\z})
    abort "Invalid test checkout" unless valid && [true, false].include?(item.fetch("annual"))
    links[item.fetch("plan") + (item["annual"] ? "Year" : "Month")] = url
  end
  expected = %w[agencyMonth agencyYear proMonth proYear]
  abort "Expected four distinct plans" unless links.keys.sort == expected &&
    products.length == 4 && products.map { |item| item["id"] }.uniq.size == 4
  links
end

# Package only the public preview, never customer reports or local configuration.
files = %w[ops.html pricing.html demo.html report.html policies.html icon.png site.js demo.js calculators.js screen.css tool-engine.js regex-worker.js tools.js tools.css]
source = File.expand_path("../../docs/ops/demo", __dir__)
media = File.expand_path("../../media", source)
abort "Usage: ruby tools/ops/build_site.rb NEW_DIRECTORY [--creem-test CATALOG]" unless
  ARGV.size == 1 || (ARGV.size == 3 && ARGV[1] == "--creem-test")
links = test_links(ARGV[2]) if ARGV[2]

paths = files.map { |name| File.join(source, name) }
paths.concat(%w[museterm-overview-en.png mcp-ai-takeover-en.mp4].map { |name| File.join(media, name) })
home = File.read(File.join(source, "index.html"), encoding: "UTF-8").gsub("../../media/", "./")
abort "Invalid preview assets" unless paths.all? { |path| File.file?(path) && !File.symlink?(path) }

destination = File.expand_path(ARGV.fetch(0))
Dir.mkdir(destination)
FileUtils.cp(paths, destination)
File.write(File.join(destination, "index.html"), home)
SitePages.build(destination, home)
kit = File.expand_path("../../distribution/museterm-agents", __dir__)
entries = %w[README.md prompts.md examples/codex.toml examples/mcp.json check.rb
             museterm-readonly/SKILL.md museterm-readonly/agents/openai.yaml]
entries.each do |entry|
  file = File.join(kit, entry)
  abort "Invalid starter kit source" unless File.file?(file) && File.realpath(file) == file
end
archive = File.join(destination, "museterm-agents.zip")
system("zip", "-q", "-X", archive, *entries, chdir: kit, exception: true)
if links
  script = File.join(destination, "site.js")
  File.write(script, "window.creemTestLinks = #{JSON.generate(links)};\n" + File.read(script))
end
puts "Packaged #{Dir.children(destination).length} assets. #{links ? 'Creem test links only.' : 'Public site.'}"
