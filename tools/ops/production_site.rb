# frozen_string_literal: true

require_relative "search_metadata"

module ProductionSite
  APP_VERSION = File.read(File.expand_path("../../museterm/AppVersion.swift", __dir__))[/static let value = "([^"]+)"/, 1]
  abort "Invalid release version" unless APP_VERSION&.match?(/\A\d+\.\d+\.\d+(?:-rc\d+)?\z/)
  # Website patches must never change the Mac installer or a subsequent release.
  SITE_REVISION = APP_VERSION == "1.307.0" ? "1.307.0-rc1" : APP_VERSION
  ORIGIN = SearchMetadata::ORIGIN
  WIDTHS = [784, 1400, 2240].freeze
  LOCAL_PAGES = %w[demo.html report.html help-tools.html tools.html agents.html].freeze
  SCRIPT = "script-src 'self' https://www.googletagmanager.com"
  CONNECT = "connect-src 'self' https://*.google-analytics.com https://*.analytics.google.com https://*.googletagmanager.com https://stats.niuwoai.com/api/send"
  POLICY = "#{SCRIPT}; #{CONNECT}"
  module_function

  def publish(directory)
    WIDTHS.each do |width|
      system("cwebp", "-quiet", "-q", "88", "-resize", width.to_s, "0",
        File.join(directory, "museterm-overview-en.png"), "-o",
        File.join(directory, "terminal-#{width}.webp"), exception: true)
    end
    pages = Dir.children(directory).grep(/\.html\z/).sort
    sitemap = pages.filter_map { |page| decorate(directory, page) }.join("\n")
    File.write(File.join(directory, "sitemap.xml"), <<~XML)
      <?xml version="1.0" encoding="UTF-8"?>
      <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:video="http://www.google.com/schemas/sitemap-video/1.1">
      #{sitemap}
      </urlset>
    XML
    File.write(File.join(directory, "robots.txt"), "User-agent: *\nAllow: /\n\nSitemap: #{ORIGIN}/sitemap.xml\n")
    %w[analytics.js analytics.css home-test.js].each { |file| FileUtils.cp(File.join(__dir__, file), directory) }
  end

  def responsive_media(html, page)
    sources = WIDTHS.map { |w| "terminal-#{w}.webp #{w}w" }.join(", ")
    hero = page == "index.html"
    loading = 'loading="lazy"'
    loading += ' width="2240" height="1360"' unless page == "index.html"
    sizes = page == "index.html" ? "min(90vw, 1000px)" : "min(90vw, 760px)"
    html.gsub!(%r{<img src="(?:\./)?museterm-overview-en.png"}) do |image|
      %Q(#{image} #{loading} decoding="async" srcset="#{sources}" sizes="#{sizes}")
    end
    html.gsub!('poster="./museterm-overview-en.png"', %Q(poster="terminal-#{hero ? 784 : 1400}.webp"))
  end

  def decorate(directory, page)
    path = File.join(directory, page)
    html = File.read(path)
    metadata = SearchMetadata.new(page, html)
    head = metadata.head
    # Avoid reusing the previous homepage styles while two hero layouts ship together.
    html.sub!('href="screen.css"', 'href="screen.css?home1"') if page == "index.html"
    html.gsub!('href="index.html"', 'href="./"')
    html.gsub!('href="index.html#', 'href="./#')
    html.sub!('<main id="main"', metadata.navigation + '<main id="main"')
    html.sub!('property="og:type" content="website"', 'property="og:type" content="video.other"') if page == SearchMetadata::WATCH
    responsive_media(html, page)
    unless LOCAL_PAGES.include?(page) || page.start_with?("tool-")
      abort "Unexpected content policy on #{page}" unless html.include?("connect-src 'none'") && html.include?("script-src 'self'")
      html.sub!("connect-src 'none'", CONNECT)
      html.sub!("script-src 'self'", SCRIPT)
      timing = page == "index.html" ? "" : " defer"
      head += %Q(\n  <script#{timing} src="home-test.js?#{SITE_REVISION}"></script>)
      head += "\n  <link rel=\"stylesheet\" href=\"analytics.css\">\n  <script defer src=\"analytics.js?#{SITE_REVISION}\"></script>"
    end
    html.sub!("</head>", "  #{head}\n</head>") || abort("No head in #{page}")
    File.write(path, html)
    metadata.sitemap_entry
  end
end
