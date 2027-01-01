# frozen_string_literal: true

require "cgi"
require "open3"
require "yaml"
require_relative "guide_languages"
require_relative "tool_pages"

module SitePages
  module_function

  def pages(group)
    Dir.glob(File.expand_path("../../docs/#{group}/*.md", __dir__)).map do |file|
      header, body = File.read(file).delete_prefix("---\n").split("\n---\n", 2)
      meta = YAML.safe_load(header)
      name = File.basename(file, ".md")
      slug = name == "README" ? "help" : name.sub(/\A\d+-/, "help-")
      meta.merge("source" => name + ".md", "url" => slug + ".html", "body" => body)
    end.sort_by { |page| page.fetch("order") }
  end

  def render(page, group)
    html, error, status = Open3.capture3("pandoc", "-f", "gfm-raw_html", "-t", "html5",
      "--wrap=none", stdin_data: page.fetch("body"))
    abort error unless status.success?
    group.each { |entry| html.gsub!(%Q(href="#{entry["source"]}"), %Q(href="#{entry["url"]}")) }
    html.gsub!('src="assets/interface/', 'src="')
    html.gsub!('href="https://museterm.app/', 'href="')
    if page["url"] == "help-tools.html"
      widgets = File.read(File.expand_path("../../docs/ops/demo/calculators.inc", __dir__))
      html.sub!("<h2") { widgets + "<h2" } || abort("Missing calculator section")
    end
    abort "Unsafe document link" if html.match?(/(?:href|src)="(?:javascript:|data:|file:|\/|\.\.)/i)
    html
  end

  def link(item, current)
    active = item == current ? ' aria-current="page"' : ""
    %Q(<a href="#{item["url"]}"#{active}>#{CGI.escapeHTML(item["nav"] || item["title"])}</a>)
  end

  def article(page, group, label)
    nav = group.reject { |item| %w[ja de].include?(GuideLanguages::FILES.key(item["url"])) }
               .map { |item| link(item, page) }.join("\n")
    <<~HTML
      <div class="wrap reading">
        <div class="contents">
          <p class="kicker">#{label}</p>
          <nav aria-label="#{label}">#{nav}</nav>
          <div class="contact"><strong>Need help?</strong>
          <a href="mailto:support@museterm.app">support@museterm.app</a>
          <a href="https://creem.io/portal/login">Manage billing or cancel ↗</a></div>
        </div>
        <article>
          #{GuideLanguages.switcher(page["url"])}
          <p class="kicker">#{label} · Updated #{CGI.escapeHTML(page.fetch("updated", "December 29, 2026"))}</p>
          <h1>#{CGI.escapeHTML(page["title"])}</h1>
          <p class="abstract">#{CGI.escapeHTML(page["description"])}</p>
          #{render(page, group)}
          <p class="endnote">Questions? <a href="mailto:support@museterm.app">Email MuseTerm support</a>. Please omit credentials and private logs.</p>
        </article>
      </div>
    HTML
  end

  def watch_page(template, shell)
    video = template[%r{<video .*?</video>}m] || abort("Missing terminal recording")
    title = "MCP Terminal Handoff on Mac | MuseTerm Video"
    desc = "Watch an MCP client run three routing tests in a MuseTerm tab and return keyboard control. Follow the 24-second Mac recording with timestamped notes."
    body = <<~HTML
      <main id="main" class="wrap watch">
        <p class="kicker">MuseTerm for Mac · 24 seconds · Silent video</p>
        <h1>Watch an MCP terminal handoff</h1>
        #{video}
        <p>This English recording shows a scripted MCP client using a real MuseTerm window and a sample project. No remote AI model was involved. The client releases the tab itself.</p>
        <h2>What happens in the terminal</h2>
        <ol>
          <li><time>00:00</time> The Atlas project is open in a local shell.</li>
          <li><time>00:02</time> The client takes control of this tab. The keyboard locks to prevent overlapping input.</li>
          <li><time>00:05</time> The tool enters the Ruby test command in the visible terminal.</li>
          <li><time>00:10</time> The test checks three routes. The results remain visible in the tab.</li>
          <li><time>00:15</time> The client releases control. You can type again without losing the output.</li>
        </ol>
        <h2>How to intervene</h2>
        <p>Choose <strong>Unlock and take control</strong> to regain keyboard input. Check whether the command is still running before typing. Unlocking does not terminate it.</p>
        <a class="textLink" href="help-claude-code.html">Set up Claude Code with MuseTerm →</a>
      </main>
    HTML
    document(shell, title, desc, body)
  end

  def document(shell, title, desc, body)
    shell.sub(%r{<title>.*?</title>}) { "<title>#{title}</title>" }
         .sub(/property="og:title" content="[^"]*"/) { %Q(property="og:title" content="#{title}") }
         .gsub(/(description" content=")[^"]*"/) { $1 + desc + '"' }
         .sub(%r{<main id="main">.*?</main>}m) { body }
  end

  def build(destination, template)
    shell = template.sub(/<body class="index">/, '<body class="guide">')
                    .sub('<a href="index.html" aria-current="page">Overview</a>', '<a href="index.html">Overview</a>')
                    .sub('<a href="#features">Features</a>', '')
                    .sub('href="help-start.html">Get started', 'href="demo.html">Try the demo')
    ToolPages.build(destination, shell)
    File.write(File.join(destination, "terminal-handoff.html"), watch_page(template, shell))
    {"help" => "Help center", "legal" => "Policies"}.each do |folder, label|
      group = pages(folder)
      group.each do |page|
        title = CGI.escapeHTML(page["title"])
        title += " · MuseTerm" unless title.include?("MuseTerm")
        desc = CGI.escapeHTML(page["description"])
        html = document(shell, title, desc, %Q(<main id="main">#{article(page, group, label)}</main>))
        lang = GuideLanguages::FILES.key(page["url"])
        html = GuideLanguages.translated_article(page, group, shell, lang) if lang && lang != "en"
        File.write(File.join(destination, page["url"]), html)
      end
    end
  end
end
