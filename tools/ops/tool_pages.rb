# frozen_string_literal: true

module ToolPages
  # Slug, page heading, lead, result label, practical check, related guide, inputs.
  CATALOG = [
    ["ssh-config", "SSH config generator",
     "Build a reusable OpenSSH host alias with a port, login name and optional jump host.",
     "~/.ssh/config",
     "Check for an existing Host block before merging. Put specific entries above general defaults. Use ssh -G with your alias to inspect effective settings without opening a session.",
     "help-ssh-config", [
       ["alias", "Host alias", "staging"], ["host", "Host name or IPv4", "app.example.com"],
       ["user", "SSH user", "deploy"], ["port", "Port", "22"],
       ["jump", "Jump alias (optional)", ""], ["key", "Key path (optional)", "~/.ssh/id_ed25519"]]],
    ["ssh-tunnel", "SSH tunnel generator",
     "Forward a local port through an SSH host to a service reachable from that host.",
     "Local forwarding command",
     "The listener is bound to 127.0.0.1. The destination is resolved on the SSH host. Keep the session open while using the tunnel. A successful bind does not prove the destination is reachable.",
     "help-port-forwarding", [
       ["host", "SSH host or alias", "staging"], ["user", "SSH user", "deploy"],
       ["port", "SSH port", "22"], ["local", "Local port", "15432"],
       ["target", "Destination host", "127.0.0.1"], ["remote", "Destination port", "5432"]]],
    ["cron", "Cron expression generator",
     "Create a five-field cron schedule and preview the next five runs in UTC.",
     "Minute · Hour · Day · Month · Weekday",
     "The preview assumes a UTC scheduler. Check the time zone of the host or scheduler before saving. Add your command after the five fields in a user crontab.",
     "help-schedules", [
       ["period", "Repeat", %w[Daily Weekly Monthly Hourly Minutes]],
       ["time", "Time (UTC)", "09:30", "time"], ["weekday", "Day of week", %w[Sunday Monday Tuesday Wednesday Thursday Friday Saturday]],
       ["monthday", "Day of month", "1"], ["interval", "Every N minutes", %w[5 10 15 20 30]]]],
    ["docker-compose", "Docker run to Compose",
     "Convert a single docker run command into a Compose service. Review the YAML before using it.",
     "compose.yaml",
     "Supports --name, -d, -p, -e, -v and --restart with separate values. Use sample data only. Shell expansion, networks, arbitrary flags and command overrides are outside this converter. Review host mounts and port bindings, then validate locally with docker compose config --quiet.",
     "help-docker", [
       ["run", "Docker command", "docker run -d --name web -p 127.0.0.1:8080:80 -e APP_ENV=demo --restart unless-stopped nginx:1.27-alpine", "textarea"]]],
    ["nginx", "Nginx reverse proxy generator",
     "Generate an HTTP server block that forwards a development hostname to a local app.",
     "Nginx server block",
     "Both the listener and upstream use loopback. Include this block inside the http context. Check for listener conflicts and run nginx -t before reloading. Public deployments need their own TLS and access policies.",
     "help-nginx", [
       ["host", "Server name", "app.example.test"], ["port", "Local HTTP port", "8080"], ["remote", "App port", "3000"]]],
    ["chmod", "Linux file permissions calculator",
     "Translate an octal mode into owner, group and other permissions. Toggle bits to build a chmod command.",
     "Mode and symbolic permissions",
     "Use a path you have verified. For directories, execute means traversal. This calculator covers the nine standard bits and excludes special modes, ACLs and recursive changes.",
     "help-linux-checklist", [
       ["mode", "Octal permissions", "640"], ["file", "Relative path", "config.yml"]]],
    ["regex", "JavaScript regex tester",
     "Test a regular expression against sample text. See match positions and captured groups in your browser.",
     "Matches · zero-based offsets",
     "Enter the pattern without slashes. Matching runs in a separate worker with a time limit. Results use JavaScript semantics and UTF-16 offsets. Check differences before using a pattern in grep or another engine.",
     "help-tools", [
       ["pattern", "Pattern", "status=([0-9]{3})"], ["flags", "Flags (g i m s u)", "g"],
       ["sample", "Sample text", "GET /health status=200\nGET /orders status=503", "textarea"]]],
    ["mcp", "MuseTerm MCP config generator",
     "Connect Codex CLI or Claude Code to MuseTerm over local stdio. Generate a registration command or a configuration snippet.",
     "Client configuration",
     "Install the CLI in MuseTerm settings first. Run your client’s mcp list command and check for a registration named museterm before adding one. Keep paired writes off for the first test. Terminal content read by a client may reach its model provider.",
     "agents", [
       ["client", "Client", ["Codex CLI", "Claude Code", "Codex TOML", "MCP JSON"]],
       ["path", "Executable path", "~/.local/bin/museterm"]]]
  ].freeze

  module_function

  def esc(text)
    CGI.escapeHTML(text)
  end

  def field(key, label, value, kind = nil)
    control = if value.is_a?(Array)
      "<select id=\"#{key}\">" + value.map { |s| "<option>#{esc(s)}</option>" }.join + "</select>"
    elsif kind == "textarea"
      %Q(<textarea id="#{key}" rows="5" maxlength="12000">#{esc(value)}</textarea>)
    else
      %Q(<input id="#{key}" type="#{kind || 'text'}" maxlength="512" value="#{esc(value)}">)
    end
    %Q(<label class="toolField#{' wide' if kind == 'textarea'}"><span>#{esc(label)}</span>#{control}</label>)
  end

  def card(slug, title, description, *rest)
    path = slug.start_with?("help-") ? slug.sub("#", ".html#") : "tool-#{slug}.html"
    %Q(<a class="toolCard" href="#{path}"><strong>#{esc(title)} <span aria-hidden="true">↗</span></strong><p>#{esc(description)}</p></a>)
  end

  def header(tag, title, description)
    %Q(<p class="kicker">#{tag}</p><h1>#{esc(title)}</h1><p class="intro">#{esc(description)}</p>)
  end

  INSTALL_CONTEXT = {
    "ssh-config" => "Import your SSH config in MuseTerm and connect using the host alias.",
    "ssh-tunnel" => "Forward a local port through an SSH session in MuseTerm.",
    "cron" => "Open an SSH tab in MuseTerm to check the server time zone before scheduling a job.",
    "docker-compose" => "Use a second terminal tab to follow container logs as you test your Compose file.",
    "nginx" => "Keep your Nginx config test and server logs in separate SSH tabs.",
    "chmod" => "Check the file owner and current permissions in a terminal before changing access.",
    "regex" => "Try the pattern on a small log sample before using it on a remote host.",
    "mcp" => "Connect your MCP client to a visible terminal tab in MuseTerm."
  }.freeze

  def install_prompt(slug = nil)
    hint = slug ? INSTALL_CONTEXT.fetch(slug) : "Open a local shell or connect to a server over SSH."
    <<~HTML
      <section class="installPrompt">
        <div><h2>Continue in MuseTerm for Mac</h2><p>#{esc(hint)} Your inputs stay in this browser.</p></div>
        <a class="btn primary" href="help-start.html">Install MuseTerm →</a>
      </section>
    HTML
  end

  def directory
    cards = CATALOG.map { |row| card(*row) }
    cards << card("help-tools#renewal", "SSL renewal calculator", "Choose a reminder date before a certificate expires.")
    cards << card("help-tools#pressure", "Linux load calculator", "Normalize load averages by processor count.")
    <<~HTML
      #{header("MuseTerm / Toolkit", "Free developer tools", "Build a config, check a schedule or test a pattern. Everything runs in this browser. No account or upload.")}
      <div class="toolGrid">#{cards.join}</div>
      #{install_prompt}
      <a class="textLink" href="agents.html">Get the MuseTerm agent starter kit →</a>
    HTML
  end

  def tool(slug, title, lead, caption, note, guide, fields)
    <<~HTML
      #{header("Free tool · Runs locally", title, lead)}
      <div class="workbench" data-tool="#{slug}">
        <div class="inputs"><div class="panelTitle"><h2>Settings</h2><button id="reset">Reset example</button></div>
          <div class="fields" autocomplete="off">#{fields.map { |f| field(*f) }.join}</div>
          <div id="bits"></div>
          <p class="caution">Use examples or non-sensitive values. No commands are executed.</p>
        </div>
        <div class="result"><div class="panelTitle"><h2>#{esc(caption)}</h2><button id="copy" disabled>Copy</button></div>
          <pre id="result" tabindex="0"></pre><p id="note" role="status"></p>
          <noscript>Enable JavaScript to use this local tool.</noscript>
        </div>
      </div>
      #{install_prompt(slug)}
      <div class="toolNote"><h2>Before you use the result</h2><p>#{esc(note)}</p>
        <a class="textLink" href="#{guide}.html">#{guide == 'agents' ? 'Get the agent starter kit' : 'Read the related guide'} →</a>
      </div>
    HTML
  end

  def agents
    <<~HTML
      #{header("MuseTerm / Agent kit", "Use a visible tab with your coding agent", "Connect Claude Code or Codex to a MuseTerm session. Start by reading one marker in a disposable local tab.")}
      <div class="actions">
        <a class="btn primary" href="museterm-agents.zip" download>Download starter kit ↓</a>
        <a class="btn outline" href="tool-mcp.html">Generate MCP config</a>
      </div>
      <p class="caution">ZIP · Markdown skill, setup guides, prompts, sample configurations and a local check. No installer.</p>
      <div class="toolGrid">
        <a class="toolCard" href="help-codex.html"><strong>Codex CLI ↗</strong><p>Check existing registrations, add the stdio command and verify the connection.</p></a>
        <a class="toolCard" href="help-claude-code.html"><strong>Claude Code ↗</strong><p>Register from your practice directory and inspect available tools.</p></a>
        <a class="toolCard" href="terminal-handoff.html"><strong>Watch a handoff ↗</strong><p>See a scripted MCP client run three tests and release the keyboard in 24 seconds.</p></a>
      </div>
      <div class="toolNote"><h2>First test · Read one marker</h2>
        <p>Close sensitive sessions. Keep paired writes off. Run <code>printf 'demo-824\\n'</code> yourself in a fresh local tab. Identify that tab explicitly and ask your agent to report only the marker number. Expect 824.</p>
        <p>Only share tabs you trust your client and its model provider to read. If the tab is ambiguous, stop. Unlocking a tab returns keyboard input while running processes may continue.</p>
        <a class="textLink" href="help-start.html">Install MuseTerm on Mac →</a>
      </div>
    HTML
  end

  def build(destination, shell)
    rows = CATALOG.map { |row| ["tool-#{row[0]}", row[1], row[2], tool(*row)] }
    rows << ["tools", "Free developer tools", "Build SSH, Docker, Nginx, cron and MCP configurations, calculate permissions and test regular expressions in your browser.", directory]
    rows << ["agents", "MuseTerm agent starter kit", "Download a read-only skill, sample prompts and local MCP setup examples for Claude Code and Codex on Mac.", agents]
    rows.each do |slug, title, desc, content|
      html = SitePages.document(shell, esc(title + " | MuseTerm"), esc(desc), %Q(<main id="main" class="wrap toolkit">#{content}</main>))
      scripts = slug.start_with?("tool-") ? %w[tool-engine.js tools.js] : []
      tags = scripts.map { |s| %Q(<script defer src="#{s}"></script>) }.join
      html.sub!("</head>", %Q(<link rel="stylesheet" href="tools.css">#{tags}</head>))
      html.sub!("connect-src 'none'", "worker-src 'self'; connect-src 'none'") if slug == "tool-regex"
      File.write(File.join(destination, slug + ".html"), html)
    end
  end
end
