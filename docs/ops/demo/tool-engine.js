"use strict";
const MuseTools = (() => {
  const check = (ok, message) => { if (!ok) throw new Error(message); };
  const result = (text, note = "") => ({ text, note });
  function port(value) {
    check(/^[1-9]\d{0,4}$/.test(value) && Number(value) <= 65535, "Use a port from 1 to 65535 without leading zeroes.");
    return value;
  }
  function host(value) {
    const labels = value.split(".");
    const valid = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i;
    check(value.length <= 253 && labels.every(p => valid.test(p)), "Use a DNS name or IPv4 address.");
    if (/^[0-9.]+$/.test(value)) {
      check(labels.length === 4 && labels.every(p => String(+p) === p && +p <= 255), "Check each IPv4 octet.");
    }
    return value;
  }
  function user(s) {
    check(/^[a-z_][a-z0-9_-]{0,63}$/i.test(s), "Enter a simple SSH login name.");
    return s;
  }
  function ssh(v) {
    const lines = ["Host " + host(v.alias), "  HostName " + host(v.host), "  User " + user(v.user), "  Port " + port(v.port)];
    if (v.jump) {
      check(v.jump.toLowerCase() !== v.alias.toLowerCase(), "Choose a different jump alias.");
      lines.push("  ProxyJump " + host(v.jump));
    }
    if (v.key) {
      check(/^(?:~)?\/[A-Za-z0-9._/-]+$/.test(v.key), "Use a simple absolute or ~/ key path. Do not paste a key.");
      lines.push("  IdentityFile " + v.key, "  IdentitiesOnly yes");
    }
    return result(lines.join("\n"), "Inspect with ssh -G " + v.alias);
  }
  function tunnel(v) {
    const forward = ["127.0.0.1", port(v.local), host(v.target), port(v.remote)].join(":");
    return result("ssh -N -o ExitOnForwardFailure=yes -L " + forward + " -p " + port(v.port) + " " + user(v.user) + "@" + host(v.host),
      "Connect your local client to 127.0.0.1:" + v.local);
  }
  function nginx(v) {
    check(v.port !== v.remote, "Use different listener and app ports.");
    return result([
      "server {", "    listen 127.0.0.1:" + port(v.port) + ";", "    server_name " + host(v.host) + ";",
      "", "    location / {", "        proxy_pass http://127.0.0.1:" + port(v.remote) + ";",
      "        proxy_set_header Host $host;", "        proxy_set_header X-Real-IP $remote_addr;",
      "        proxy_set_header X-Forwarded-For $remote_addr;", "        proxy_set_header X-Forwarded-Proto $scheme;",
      "    }", "}"
    ].join("\n"));
  }
  function mcp(v) {
    const home = v.path.startsWith("~/");
    check(/^~?\/[A-Za-z0-9_./-]*\/museterm$/.test(v.path), "Use a simple path ending in /museterm.");
    const executable = '"' + (home ? "$HOME" + v.path.slice(1) : v.path) + '"';
    if (v.client === "Claude Code") return result("claude mcp add --transport stdio museterm -- " + executable + " mcp", "Run from your practice project.");
    if (v.client === "Codex CLI") return result("codex mcp add museterm -- " + executable + " mcp", "This registration persists across projects.");
    check(!home, "Enter the full absolute path to the CLI. A configuration file may not expand ~.");
    if (v.client === "Codex TOML") return result('[mcp_servers.museterm]\ncommand = ' + executable + '\nargs = ["mcp"]');
    return result(JSON.stringify({mcpServers: {museterm: {command: v.path, args: ["mcp"]}}}, null, 2));
  }
  function chmod(v) {
    check(/^[0-7]{3}$/.test(v.mode), "Enter three octal digits from 0 to 7.");
    check(/^[A-Za-z0-9_.][A-Za-z0-9_./-]*$/.test(v.file) && !v.file.split("/").some(p => ["", ".", ".."].includes(p)), "Use a relative path without spaces or traversal.");
    const bits = [...v.mode].map(n => [4,2,1].map((bit,i) => bit & +n ? "rwx"[i] : "-").join("")).join("");
    return result("chmod " + v.mode + " ./" + v.file, bits + " · owner / group / others");
  }
  function cron(v, now = new Date()) {
    const minutes = v.period === "Minutes", hourly = v.period === "Hourly";
    const weekly = v.period === "Weekly", monthly = v.period === "Monthly";
    check(minutes || /^([01]\d|2[0-3]):[0-5]\d$/.test(v.time), "Select a time.");
    const [h, m] = v.time.split(":").map(Number);
    const weekday = ["Sunday","Monday","Tuesday","Wednesday","Thursday","Friday","Saturday"].indexOf(v.weekday);
    check(!monthly || (/^[1-9]\d?$/.test(v.monthday) && +v.monthday <= 31), "Use a day from 1 to 31.");
    const step = +v.interval;
    check(!minutes || [5,10,15,20,30].includes(step), "Select a supported interval.");
    const expression = [minutes ? "*/" + step : m, minutes || hourly ? "*" : h, monthly ? v.monthday : "*", "*", weekly ? weekday : "*"].join(" ");
    const next = [], cursor = new Date(now);
    cursor.setUTCSeconds(0,0);
    if (!minutes) cursor.setUTCMinutes(m);
    if (!minutes && !hourly) cursor.setUTCHours(h);
    for (let i = 0; i < 400 && next.length < 5; i++) {
      if (cursor > now && (!weekly || cursor.getUTCDay() === weekday) &&
          (!monthly || cursor.getUTCDate() === +v.monthday) && (!minutes || cursor.getUTCMinutes() % step === 0)) {
        next.push(cursor.toISOString().slice(0,16).replace("T", " "));
      }
      cursor.setUTCMinutes(cursor.getUTCMinutes() + (minutes ? 1 : hourly ? 60 : 1440));
    }
    return result(expression, "Next runs in UTC\n" + next.join("\n"));
  }
  function tokens(s) {
    check(s.length < 4096, "Shorten the example to fewer than 4096 characters.");
    const input = s.replace(/\\\r?\n/g," ");
    check(!/[\x00-\x1f\x24\x60;&|<>\\*?~#{}[\]!]/.test(input), "Use one literal command. Shell operators, expansions and escapes are unsupported.");
    let quote = "", part = "", items = [], active = false;
    for (const c of input + " ") {
      if (c === " " && !quote) {
        if (active) items.push(part);
        part = ""; active = false; continue;
      }
      active = true;
      if (quote === c) quote = "";
      else if (!quote && (c === "'" || c === '"')) quote = c;
      else part += c;
    }
    check(!quote, "Close the quoted value.");
    return items;
  }
  function compose(v) {
    const args = tokens(v.run.trim());
    check(args.shift() === "docker" && args.shift() === "run", "Start with docker run.");
    const opts = {ports: [], environment: [], volumes: []};
    const keys = new Map([["-p","ports"],["--publish","ports"],["-e","environment"],["--env","environment"],["-v","volumes"],["--volume","volumes"]]);
    let name, restart;
    while (args.length && args[0].startsWith("-")) {
      const flag = args.shift();
      if (flag === "-d" || flag === "--detach") continue;
      check(keys.has(flag) || flag === "--name" || flag === "--restart", "Unsupported option. See the supported flags below.");
      const value = args.shift();
      check(value && !value.startsWith("-"), "Add a separate value after each option.");
      if (flag === "--name") {
        check(!name && /^[a-z0-9][\w.-]+$/i.test(value), "Use one valid container name.");
        name = value;
      } else if (flag === "--restart") {
        check(!restart && /^(no|always|unless-stopped|on-failure(?::\d+)?)$/.test(value), "Check the restart policy.");
        restart = value;
      } else opts[keys.get(flag)].push(value);
    }
    const image = args.shift();
    check(!args.length && image && /^(?:[a-z0-9.-]+:\d+\/)?[a-z0-9]+(?:[._/-][a-z0-9]+)*(?::[\w][\w.-]*)?$/.test(image),
      "Use a simple image name with an optional tag and no command override.");
    for (const p of opts.ports) {
      const match = /^(?:127\.0\.0\.1:)?(\d+):(\d+)(?:\/(?:tcp|udp))?$/.exec(p);
      check(match, "Use HOST:CONTAINER ports with optional 127.0.0.1 binding.");
      port(match[1]); port(match[2]);
    }
    check(opts.environment.every(e => /^[a-z_]\w*=/i.test(e)), "Use NAME=value for environment variables.");
    check(opts.volumes.every(e => /^\/[\w./-]+:\/[\w./-]+(?::(?:ro|rw))?$/.test(e)), "Use absolute bind mounts, for example /data:/app/data:ro.");
    const lines = ["services:", "  app:", "    image: " + JSON.stringify(image)];
    if (name) lines.push("    container_name: " + JSON.stringify(name));
    if (restart) lines.push("    restart: " + JSON.stringify(restart));
    for (const [key, list] of Object.entries(opts)) {
      if (list.length) lines.push("    " + key + ":", ...list.map(value => "      - " + JSON.stringify(value)));
    }
    return result(lines.join("\n"), opts.ports.some(p => !p.startsWith("127.0.0.1:")) ? "Check exposure. A port without a host IP can listen on all interfaces." : "For detached mode, use docker compose up -d after review.");
  }
  return {"ssh-config": ssh, "ssh-tunnel": tunnel, "docker-compose": compose, cron, chmod, nginx, mcp};
})();
if (typeof module !== "undefined") module.exports = MuseTools;
