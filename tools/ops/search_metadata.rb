# frozen_string_literal: true

require "cgi"
require "json"
require_relative "guide_languages"

class SearchMetadata
  ORIGIN = "https://museterm.app"
  HOME = "#{ORIGIN}/"
  WATCH = "terminal-handoff.html"
  VIDEO = "#{HOME}mcp-ai-takeover-en.mp4"
  # First Railway upload of this recording. Do not reset on subsequent site deployments.
  UPLOADED_AT = "2026-12-29T12:28:09+08:00"
  SCREEN = "#{HOME}museterm-overview-en.png"
  LOGO = "#{HOME}icon.png"
  BRAND = { "@type" => "Organization", "@id" => "#{HOME}#publisher", name: "MuseTerm",
            url: HOME, logo: LOGO, email: "support@museterm.app" }.freeze
  SITE = { "@type" => "WebSite", "@id" => "#{HOME}#website", name: "MuseTerm",
           url: HOME, inLanguage: "en", publisher: BRAND }.freeze
  SECTIONS = {
    "tools.html" => "Free developer tools", "help.html" => "Help center", "ops.html" => "MuseTerm Ops", "policies.html" => "Policies"
  }.freeze

  def initialize(page, html)
    @page = page
    @lang = GuideLanguages::FILES.key(page) || "en"
    @url = page == "index.html" ? HOME : HOME + page
    @name = CGI.unescapeHTML(html[%r{<title>(.*?)</title>}, 1])
    @desc = CGI.unescapeHTML(html[/name="description" content="([^"]+)"/, 1])
    @heading = CGI.unescapeHTML(html[%r{<h1[^>]*>(.*?)</h1>}m, 1].gsub(/<[^>]+>/, " ").split.join(" "))
  end

  def section
    return "tools.html" if @page.start_with?("tool-")
    return "help.html" if @page.start_with?("help-")
    return "ops.html" if %w[demo.html pricing.html].include?(@page)
    "policies.html" if %w[terms.html refunds.html privacy.html].include?(@page)
  end

  def parents
    list = { "./" => "MuseTerm" }
    list[section] = SECTIONS.fetch(section) if section
    list["help.html"] = GuideLanguages.label("Help center", @lang) if section == "help.html"
    list
  end

  def navigation
    return "" if @url == HOME || @page == "report.html"
    links = parents.map { |href, text| %Q(<a href="#{href}">#{text}</a>) }
    links << %Q(<span aria-current="page">#{CGI.escapeHTML(SECTIONS.fetch(@page, @heading))}</span>)
    %Q(<nav aria-label="#{GuideLanguages.label("Breadcrumb", @lang)}" class="wrap crumbs">#{links.join(' <span aria-hidden="true">/</span> ')}</nav>)
  end

  def breadcrumb
    items = parents.merge(@page => SECTIONS.fetch(@page, @heading)).map.with_index do |(href, text), index|
      { "@type" => "ListItem", position: index + 1, name: text, item: href == "./" ? HOME : HOME + href }
    end
    { "@type" => "BreadcrumbList", itemListElement: items }
  end

  def entity
    if @page == WATCH
      { "@type" => "VideoObject", name: @heading, description: @desc, contentUrl: VIDEO,
        thumbnailUrl: SCREEN, uploadDate: UPLOADED_AT, duration: "PT24S", inLanguage: "en" }
    elsif @page.start_with?("tool-")
      { "@type" => "WebApplication", name: @heading, url: @url, description: @desc,
        applicationCategory: "DeveloperApplication", operatingSystem: "Web browser", isAccessibleForFree: true }
    elsif @page.start_with?("help-")
      { "@type" => "TechArticle", headline: @heading, description: @desc, url: @url,
        inLanguage: @lang, author: { "@id" => BRAND["@id"] } }
    end
  end

  def structured_data
    kind = %w[help.html policies.html tools.html].include?(@page) ? "CollectionPage" : "WebPage"
    data = { "@type" => kind, "@id" => "#{@url}#page", url: @url, name: @name, description: @desc,
             inLanguage: @lang, isPartOf: SITE, mainEntity: entity }.compact
    data[:breadcrumb] = breadcrumb unless @url == HOME
    json = JSON.generate({ "@context" => "https://schema.org" }.merge(data)).gsub("<") { "\\u003c" }
    %Q(<script type="application/ld+json">#{json}</script>)
  end

  def head
    tags = [%Q(<link rel="canonical" href="#{@url}">)]
    if GuideLanguages::FILES.value?(@page)
      GuideLanguages::FILES.merge("x-default" => GuideLanguages::FILES.fetch("en")).each do |language, file|
        tags << %Q(<link rel="alternate" hreflang="#{language}" href="#{HOME}#{file}">)
      end
    end
    return (tags << '<meta name="robots" content="noindex">').join("\n  ") if @page == "report.html"
    screen = @url == HOME || @page == WATCH ||
      %w[help-start.html help-ssh-config.html help-port-forwarding.html help-claude-code.html].include?(@page)
    image = screen ? SCREEN : LOGO
    alt = screen ? "MuseTerm on Mac showing the Atlas terminal session" : "MuseTerm app icon"
    tags << '<meta name="robots" content="max-image-preview:large, max-video-preview:-1, max-snippet:-1">'
    tags << '<meta property="og:site_name" content="MuseTerm">'
    tags << %Q(<meta property="og:url" content="#{@url}">)
    tags << %Q(<meta property="og:image" content="#{image}">)
    tags << %Q(<meta property="og:image:alt" content="#{alt}">)
    tags << %Q(<meta name="twitter:card" content="#{screen ? 'summary_large_image' : 'summary'}">)
    tags << %Q(<meta name="twitter:image" content="#{image}">)
    tags << structured_data
    tags.join("\n  ")
  end

  def sitemap_entry
    return if @page == "report.html"
    return "  <url><loc>#{@url}</loc></url>" unless @page == WATCH
    <<~XML
      <url><loc>#{@url}</loc>
        <video:video>
          <video:thumbnail_loc>#{SCREEN}</video:thumbnail_loc>
          <video:title>#{CGI.escapeHTML(@heading)}</video:title>
          <video:description>#{CGI.escapeHTML(@desc)}</video:description>
          <video:content_loc>#{VIDEO}</video:content_loc>
          <video:duration>24</video:duration>
          <video:publication_date>#{UPLOADED_AT}</video:publication_date>
        </video:video>
      </url>
    XML
  end
end
