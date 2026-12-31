# frozen_string_literal: true

require "cgi"
require "json"
require "rexml/document"
require "time"
require "uri"

ROOT = "https://museterm.app/"
DIRECTORY = ARGV.fetch(0)
PAGES = Dir.children(DIRECTORY).grep(/\.html\z/).sort.freeze
EXCLUDED = "report.html"
WATCH = "terminal-handoff.html"

def read(file)
  File.read(File.join(DIRECTORY, file))
end

def check(ok, message)
  abort "FAIL #{message}" unless ok
end

def single(text, pattern)
  matches = text.scan(pattern).flatten
  check(matches.size == 1 && !matches.first.empty?, "Expected one #{pattern}")
  CGI.unescapeHTML(matches.first)
end

def address(page)
  page == "index.html" ? ROOT : ROOT + page
end

def audit_map
  xml = REXML::Document.new(read("sitemap.xml"))
  nodes = xml.root.get_elements("url")
  urls = nodes.map { |node| node.elements["loc"].text }
  expected = (PAGES - [EXCLUDED]).map { |page| address(page) }
  check(urls.sort == expected.sort, "Missing, excluded or duplicate sitemap URLs")
  check(read("robots.txt").include?("Sitemap: #{ROOT}sitemap.xml"), "Missing sitemap directive")
  videos = nodes.select { |node| node.elements["video:video"] }
  check(videos.size == 1 && videos.first.elements["loc"].text == address(WATCH), "Video landing page")
  videos.first.elements["video:video"]
end

def audit_graph(html, page, url, video)
  raw = html[%r{<script type="application/ld\+json">(.*?)</script>}m, 1]
  graph = JSON.parse(raw)
  lang = single(html, /<html lang="([^"]+)"/)
  check(graph["inLanguage"] == lang, "Page language on #{page}")
  localized = { "en" => "help-start.html", "ja" => "help-start-ja.html", "de" => "help-start-de.html" }
  if localized.value?(page)
    check(localized[lang] == page && graph.dig("mainEntity", "inLanguage") == lang, "Guide language on #{page}")
    localized.merge("x-default" => localized.fetch("en")).each do |code, target|
      check(html.include?(%Q(hreflang="#{code}" href="#{address(target)}")), "Alternate #{code} on #{page}")
    end
  end
  check(graph["url"] == url && graph.dig("isPartOf", "url") == ROOT, "Schema URL on #{page}")
  if url != ROOT
    crumbs = graph.dig("breadcrumb", "itemListElement")
    check(crumbs.first["item"] == ROOT && crumbs.last["item"] == url &&
      crumbs.all? { |item| html.include?(CGI.escapeHTML(item["name"])) }, "Breadcrumbs on #{page}")
  end
  type = graph.dig("mainEntity", "@type")
  check((type == "TechArticle") == page.start_with?("help-"), "Guide markup on #{page}")
  check((type == "VideoObject") == (page == WATCH), "Video markup on #{page}")
  return unless page == WATCH
  entity = graph.fetch("mainEntity")
  timestamp = entity.fetch("uploadDate")
  check(Time.iso8601(timestamp).iso8601 == timestamp &&
    video.elements["video:publication_date"].text == timestamp, "Full video publication time with zone")
  %w[thumbnail_loc content_loc].zip(%w[thumbnailUrl contentUrl]).each do |field, key|
    link = video.elements["video:#{field}"].text
    check(entity[key] == link && File.file?(File.join(DIRECTORY, link.delete_prefix(ROOT))), field)
  end
  check(entity["duration"] == "PT#{video.elements['video:duration'].text}S", "Video duration")
end

def audit_page(page, video)
  html = read(page)
  url = address(page)
  check(single(html, /rel="canonical" href="([^"]+)"/) == url, "Canonical on #{page}")
  check(html.include?('content="noindex"') == (page == EXCLUDED), "Indexability on #{page}")
  check(!html.include?('href="index.html"'), "Homepage alias on #{page}")
  return if page == EXCLUDED
  check(single(html, /property="og:url" content="([^"]+)"/) == url, "Share URL on #{page}")
  audit_graph(html, page, url, video)
  title = single(html, %r{<title>(.*?)</title>})
  desc = single(html, /name="description" content="([^"]+)"/)
  check(single(html, /property="og:title" content="([^"]+)"/) == title, "Share title on #{page}")
  check(single(html, /property="og:description" content="([^"]+)"/) == desc, "Share description on #{page}")
  { page: page, title: title, description: desc, heading: single(html, %r{<h1[^>]*>(.*?)</h1>}m).gsub(/<[^>]+>/, " ") }
end

def crawl
  depths = { "index.html" => 0 }
  queue = depths.keys
  until queue.empty?
    page = queue.shift
    read(page).scan(/<a [^>]*href="([^"]+)"/).flatten.each do |href|
      url = URI.join(address(page), href)
      next unless url.host == "museterm.app"
      dest = url.path == "/" ? "index.html" : url.path.delete_prefix("/")
      check(File.file?(File.join(DIRECTORY, dest)), "Broken link on #{page} to #{dest}")
      next if depths.key?(dest) || dest == EXCLUDED || !dest.end_with?(".html")
      depths[dest] = depths.fetch(page) + 1
      queue << dest
    end
  end
  check(depths.keys.sort == PAGES - [EXCLUDED], "Unreachable pages #{PAGES - depths.keys - [EXCLUDED]}")
  depths
end

video = audit_map
depths = crawl
rows = PAGES.filter_map { |page| audit_page(page, video) }
%i[title description heading].each do |key|
  check(rows.uniq { |row| row[key] }.length == rows.size, "Duplicate #{key}")
end
rows.each { |r| r[:depth] = depths.fetch(r[:page]) }
summary = "PASS #{rows.length} pages, max depth #{depths.values.max}, canonical, sitemap, social previews, schema, video"
if ARGV[1]
  report = ["# MuseTerm SEO", "", summary, "", "| URL | Clicks from home | Title |", "| --- | --- | --- |"]
  rows.each { |r| report << "| #{address(r[:page])} | #{r[:depth]} | #{r[:title].tr('|', '·')} |" }
  File.write(File.join(ARGV[1], "seo.json"), JSON.pretty_generate(rows))
  File.write(File.join(ARGV[1], "seo.md"), report.join("\n") + "\n")
end
puts summary
