"use strict";

const get = id => document.getElementById(id);
const threshold = 90;
const maxBytes = 4096;
const fields = ["disk", "memory"];
const states = new Map([
  ["failed", "Failed"], ["timeout", "Timeout"], ["unknown", "Unknown"],
  ["unavailable", "N/A"], ["skipped", "Skipped"]
]);
const clients = [
  { name: "Northwind Studio", runs: [
    [["web-01", 63, 46], ["api-02", 94, 72], ["db-03", 51, "failed"], ["web-04", "timeout", "skipped"]],
    [["web-01", 64, 45], ["api-02", 95, 73], ["db-03", 51, "failed"], ["web-04", "timeout", "skipped"]],
    [["web-01", 63, 47], ["api-02", 68, 74], ["db-03", 51, 59], ["web-04", "timeout", "skipped"]]
  ] },
  { name: "Fjord Labs", runs: [
    [["edge-01", 37, 53], ["app-02", 44, 92], ["db-03", 62, 78]],
    [["edge-01", 39, 51], ["app-02", 45, 94], ["db-03", 63, 77]],
    [["edge-01", 39, 52], ["app-02", 45, 61], ["db-03", 62, 76]]
  ] }
];
const stages = ["run", "repeat", "recover"];
const paper = document.body.classList.contains("report");
let selected = 0;
let step = 0;
const anchor = () => "#" + stages[step] + (selected ? "-lab" : "");
const dataLabel = index => ["09:00", "10:00", "11:00"][index] + " UTC";
const issue = n => typeof n !== "number" || n >= threshold;

function explain() {
  const {runs} = clients[selected];
  const metric = selected ? 2 : 1;
  const first = runs[0][1], row = runs[step][1];
  const context = row[0] + (selected ? " memory" : " disk") + " usage";
  if (step === 0) return context + " is at " + first[metric] + "%. " +
    (selected ? "The other two servers passed." : "Two other servers have incomplete checks. Recheck them before reporting.") ;
  const before = runs[step - 1];
  const changes = runs[step].flatMap((values, i) => values.slice(1).map((value, j) =>
    [issue(before[i][j + 1]), issue(value)]));
  const recovered = changes.filter(([was, now]) => was && !now).length;
  const message = context + " moved from " + before[1][metric] + "% to " + row[metric] + "%. ";
  if (recovered) return message + (selected ? "The recheck confirms recovery." :
    "The disk and database memory checks recovered. web-04 still needs a recheck.");
  return message + "The same issues remain open. No duplicate alert was sent.";
}
let current;
let revision = 0;

function value(check) {
  if (check?.state === "measured" && Number.isInteger(check.percent) &&
      check.percent >= 0 && check.percent <= 100) return check.percent;
  if (states.has(check?.state) && check.percent === undefined) return check.state;
  throw Error("Invalid check");
}

function snapshot(data) {
  if (data.schema !== 1 || typeof data.checkedAt !== "string" ||
      !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(data.checkedAt) ||
      new Date(data.checkedAt).toISOString() !== data.checkedAt.replace("Z", ".000Z")) {
    throw Error("Invalid snapshot");
  }
  const [disk, memory] = fields.map(field => value(data.checks[field]));
  if (typeof disk !== "number" && memory !== "skipped") throw Error("Unexpected sequence");
  return {name: "Local snapshot", time: data.checkedAt, rows: [["local", disk, memory]]};
}

function evaluate([name, ...values]) {
  let status = "Pass";
  const notes = [];
  values.forEach((reading, i) => {
    if (typeof reading === "string") {
      status = "Incomplete";
      if (reading !== "skipped") notes.push(name + " · " + fields[i] + " check: " +
        states.get(reading) + ". Verify collection before reporting.");
      else notes.push(name + " · " + fields[i] + " was skipped. Recheck before reporting.");
    } else if (reading >= threshold) {
      if (status === "Pass") status = "Review";
      notes.push(name + " · " + fields[i] + " use reached " + reading + "%. Review capacity.");
    }
  });
  const display = values.map(v => typeof v === "number" ? v + "%" : states.get(v));
  return {cells: [name, ...display, status], status, notes};
}

function renderRows(rows) {
  get("rows").replaceChildren();
  for (const {cells, status} of rows) {
    const tr = get("rows").insertRow();
    for (const text of cells) tr.insertCell().textContent = text;
    tr.lastChild.className = status.toLowerCase();
  }
}

function renderStats(rows) {
  const counts = ["Pass", "Review", "Incomplete"].map(s => rows.filter(r => r.status === s).length);
  const cards = ["Hosts", "Passed", "Review", "Incomplete"].map((label, i) => {
    const box = document.createElement("div"), name = document.createElement("span");
    const number = document.createElement("b");
    name.textContent = label;
    number.textContent = String(i === 0 ? rows.length : counts[i - 1]);
    box.append(name, number);
    return box;
  });
  get("stats").replaceChildren(...cards);
}

function show(data) {
  const rows = data.rows.map(evaluate);
  const notes = rows.flatMap(row => row.notes);
  const summary = ["Pass", "Review", "Incomplete"].map(s =>
    rows.filter(r => r.status === s).length + " " + s.toLowerCase()).join(" · ");
  current = {data, rows, summary, notes};
  get("title").textContent = data.name;
  get("time").textContent = data.time;
  get("summary").textContent = summary;
  renderRows(rows);
  if (get("story")) get("story").textContent = data.local ? "Local snapshot · " + summary : explain();
  if (!paper) {
    get("source").textContent = data.local ? "Local data" : "Sample data";
    get("openReport").hidden = Boolean(data.local);
    get("openReport").href = "report.html" + anchor();
    const [overview, alerts, reports] = document.querySelectorAll("aside a");
    const suffix = selected ? "-lab" : "";
    overview.href = "demo.html#run" + suffix;
    alerts.href = "demo.html#repeat" + suffix;
    reports.href = get("openReport").href;
    reports.hidden = Boolean(data.local);
    overview.classList.toggle("selected", !data.local && step === 0);
    alerts.classList.toggle("selected", !data.local && step !== 0);
    renderStats(rows);
    ["studio", "lab"].forEach((id, i) => get(id).setAttribute("aria-pressed", String(!data.local && selected === i)));
  }
  if (get("error")) get("error").textContent = "";
  get("findings").replaceChildren();
  for (const text of notes.length ? notes : ["All measured values are below 90%. No follow-up needed."]) {
    const item = document.createElement("li");
    item.textContent = text;
    get("findings").append(item);
  }
  if (paper) {
    get("back").href = "demo.html" + anchor();
    get("print").onclick = () => window.print();
  } else if (get("story")) {
    get("detail").hidden = false;
    get("notice").textContent = data.local ? "" : ["New alert", "Repeat suppressed", "Recovery notice"][step];
    ["sample", "repeat", "recover"].forEach((id, i) =>
      get(id).setAttribute("aria-pressed", String(!data.local && step === i)));
  }
}

function displayRun(index, client) {
  revision++;
  step = index;
  selected = client;
  const {name, runs} = clients[selected];
  show({name, rows: runs[step], time: "Sample run · " + dataLabel(step)});
}

function fromLocation() {
  const state = location.hash.slice(1).split("-");
  displayRun(Math.max(0, stages.indexOf(state[0])), Number(state[1] === "lab"));
}
fromLocation();
window.addEventListener("hashchange", fromLocation);

if (!paper) {
  get("studio").onclick = () => displayRun(step, 0);
  get("lab").onclick = () => displayRun(step, 1);
}

if (get("import")) {
  document.querySelectorAll("aside a").forEach((link, index) => {
    if (index > 1) return;
    link.onclick = event => {
      if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      displayRun(index, selected);
    };
  });
  ["sample", "repeat", "recover"].forEach((id, i) => {
    get(id).onclick = () => displayRun(i, selected);
  });
  get("import").onclick = () => get("file").click();
  get("file").onchange = async event => {
    const file = event.target.files[0];
    if (!file) return;
    event.target.value = "";
    const attempt = ++revision;
    try {
      if (file.size > maxBytes) throw Error("Oversized file");
      const data = snapshot(JSON.parse(await file.text()));
      if (attempt === revision) show({...data, local: true});
    } catch {
      if (attempt !== revision) return;
      current = undefined;
      get("detail").hidden = true;
      get("stats").replaceChildren();
      get("openReport").hidden = true;
      document.querySelector('aside a[href*="report.html"]').hidden = true;
      get("story").textContent = "No readings available. Run a sample or choose another file.";
      for (const target of document.querySelectorAll("[aria-pressed]")) target.setAttribute("aria-pressed", "false");
      get("title").textContent = "No results";
      get("source").textContent = "Import failed";
      get("summary").textContent = "";
      get("time").textContent = "—";
      get("error").textContent = "Choose a valid MuseTerm Ops snapshot (4 KB max).";
      renderRows([]);
    }
  };

  get("export").onclick = () => {
    if (!current) return;
    const {data, rows, notes, summary} = current;
    const lines = ["# " + data.name + " · Server check report", "", data.time, "",
      !data.local ? "Fictional sample. No servers were contacted." : "Imported local measurements.",
      !data.local ? explain() : "", "", summary, "", "| Server | Disk | Memory | Result |", "|---|---|---|---|",
      ...rows.map(r => "| " + r.cells.join(" | ") + " |"), "",
      "Root disk and memory usage at one point in time. Review threshold: 90%.",
      "Incomplete checks require follow-up. This report does not verify uptime or backups.", "",
      ...notes.map(text => "- " + text), ""];
    const link = document.createElement("a");
    link.href = URL.createObjectURL(new Blob([lines.join("\n")], {type: "text/markdown"}));
    link.download = !data.local ? "sample-report.md" : "local-report.md";
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  };
}
