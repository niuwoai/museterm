"use strict";
(() => {
  const get = id => document.getElementById(id);
  const desk = document.querySelector("[data-tool]");
  const kind = desk.dataset.tool;
  const inputs = [...desk.querySelectorAll(".toolField :is(input,textarea,select)")];
  const initial = inputs.map(el => el.value);
  const buttons = [];
  const out = get("result"), note = get("note"), copy = get("copy");
  let worker, timeout, debounce, revision = 0;
  function display({text = "", note: hint = "", error = ""}) {
    out.textContent = text;
    note.textContent = error || hint;
    note.classList.toggle("invalid", Boolean(error));
    copy.disabled = !text;
    copy.textContent = "Copy";
  }
  function stop() {
    clearTimeout(debounce);
    clearTimeout(timeout);
    if (worker) worker.terminate();
    worker = null;
  }
  function regex(values) {
    display({note: "Matching…"});
    debounce = setTimeout(() => {
      function finish(payload) {
        stop();
        display(payload);
      }
      const error = "Worker unavailable. Open the hosted page in a modern browser.";
      try {
        worker = new Worker("regex-worker.js");
        worker.onmessage = event => finish(event.data);
        worker.onerror = () => finish({error});
        timeout = setTimeout(() => finish({error: "Time limit reached. Try a simpler pattern."}), 800);
        worker.postMessage(values);
      } catch {
        finish({error});
      }
    }, 125);
  }
  function bits() {
    for (const [index, name] of ["Owner", "Group", "Others"].entries()) {
      const line = document.createElement("div");
      line.textContent = name;
      for (const [i, label] of ["Read","Write","Execute"].entries()) {
        const button = document.createElement("button");
        const bit = 4 >> i;
        button.textContent = label;
        button.setAttribute("aria-label", name + " " + label.toLowerCase());
        button.onclick = () => {
          const digits = [...get("mode").value];
          digits[index] = String(+digits[index] ^ bit);
          get("mode").value = digits.join("");
          update();
        };
        buttons.push({index, bit, button});
        line.append(button);
      }
      get("bits").append(line);
    }
  }
  function update() {
    revision++;
    stop();
    const v = Object.fromEntries(inputs.map(el => [el.id, el.value]));
    if (kind === "cron") {
      const show = {time: v.period !== "Minutes", weekday: v.period === "Weekly", monthday: v.period === "Monthly", interval: v.period === "Minutes"};
      for (const [id, visible] of Object.entries(show)) get(id).parentElement.hidden = !visible;
      get("time").previousElementSibling.textContent = v.period === "Hourly" ? "Minute from time (hour ignored)" : "Time (UTC)";
    }
    for (const {index, bit, button} of buttons) {
      button.disabled = !/^[0-7]{3}$/.test(v.mode);
      button.setAttribute("aria-pressed", String(!button.disabled && Boolean(+v.mode[index] & bit)));
    }
    if (kind === "regex") return regex(v);
    try { display(MuseTools[kind](v)); }
    catch (error) { display({error: error.message}); }
  }
  if (kind === "chmod") bits();
  for (const el of inputs) {
    el.autocomplete = "off";
    el.spellcheck = false;
    el.addEventListener("input", update);
  }
  get("reset").onclick = () => {
    inputs.forEach((el,i) => { el.value = initial[i]; });
    update();
  };
  copy.onclick = async () => {
    const current = revision;
    try {
      await navigator.clipboard.writeText(out.textContent);
      if (current === revision) copy.textContent = "Copied";
    } catch {
      if (current !== revision) return;
      const range = document.createRange();
      range.selectNodeContents(out);
      const selection = window.getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      note.textContent = "Result selected. Use ⌘C or Ctrl+C to copy.";
    }
  };
  window.addEventListener("pagehide", stop);
  window.addEventListener("pageshow", event => { if (event.persisted) update(); });
  update();
})();
