(() => {
  "use strict";
  const byId = id => document.getElementById(id);
  const day = 86400000;
  const valid = field => field.value !== "" && field.validity.valid && Number.isFinite(field.valueAsNumber);

  function expiry() {
    const input = byId("expiry");
    const lead = byId("lead");
    if (!valid(input) || !valid(lead)) return "Enter a valid UTC date and a whole number of days from 0 to 365.";
    const end = input.valueAsNumber; // datetime-local exposes the literal wall clock as UTC milliseconds.
    const reminder = end - lead.valueAsNumber * day;
    const now = Date.now();
    const date = new Date(reminder).toISOString().slice(0, 16).replace("T", " ");
    const state = end <= now ? "Expired." : reminder <= now ? "Renewal window open." : "Before the renewal window.";
    return state + " Reminder: " + date + " UTC. " + Math.floor(Math.abs(end - now) / day) +
      (end <= now ? " full days since expiry." : " full days remaining.");
  }

  function load() {
    const fields = ["cpus", "one", "five", "fifteen"].map(byId);
    if (!fields.every(valid)) return "Enter a positive whole CPU count and three non-negative load averages.";
    const [cpus, ...averages] = fields.map(field => field.valueAsNumber);
    const results = averages.map((n, i) => [1,5,15][i] + " min: " + (100 * n / cpus).toFixed(1) + "%");
    return results.join(" · ") + (averages[0] >= cpus ? ". Review the one-minute load." : ". One-minute load below 100%.");
  }

  for (const [id, calculate] of [["renewal", expiry], ["pressure", load]]) {
    const box = byId(id);
    const output = box.querySelector("output");
    const update = () => { output.textContent = calculate(); };
    box.querySelector("button").addEventListener("click", update);
    box.addEventListener("input", () => { output.textContent = ""; });
    box.addEventListener("keydown", event => { if (event.key === "Enter" && event.target.tagName === "INPUT") update(); });
  }
})();
