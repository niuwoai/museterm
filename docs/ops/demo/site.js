"use strict";
(() => {
  const shapes = {
    arrow: "M4 12h16m-6-6 6 6-6 6",
    download: "M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4",
    upload: "M12 16V4m-5 5 5-5 5 5M4 16v4h16v-4",
    menu: "M4 7h16M4 17h16",
    play: "M6 4 20 12 6 20Z",
    check: "m4 12 5 5L20 6",
    file: "M14 2H5v20h14V7Zm0 0v6h5M9 12h6m-6 4h5",
    server: "M3 4h18v6H3zM3 14h18v6H3zM7 7h1m-1 10h1",
    grid: "M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z",
    window: "M2 4h20v16H2zM8 4v16",
    calendar: "M3 5h18v16H3zM7 3v4m10-4v4M3 10h18m-14 5h3",
    bell: "M9 19h6m-5 2a3 3 0 0 0 4 0M5 11a7 7 0 1 1 14 0v3l2 3H3l2-3Z"
  };
  for (const tag of document.querySelectorAll("[data-icon]")) {
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    svg.setAttribute("viewBox", "0 0 24 24");
    svg.setAttribute("aria-hidden", "true");
    const path = document.createElementNS(svg.namespaceURI, "path");
    path.setAttribute("d", shapes[tag.dataset.icon]);
    svg.append(path);
    tag.replaceChildren(svg);
  }

  const demo = document.querySelector("#termbot");
  if (demo) {
    const examples = {
      switch: ["Switch to tab 1", "Switched to API. This tab switch stays on your Mac."],
      explain: [demo.querySelector(".botQuestion").textContent, demo.querySelector(".botAnswer").textContent],
      compare: ["Compare tabs 1 and 2", "The API in tab 1 is already listening on port 3000. Keep it running and configure the web server in tab 2 to use port 3001."]
    };
    demo.querySelector(".botSteps").hidden = false;
    const buttons = demo.querySelectorAll("[data-example]");
    for (const button of buttons) {
      button.addEventListener("click", () => {
        const key = button.dataset.example;
        const [question, answer] = examples[key];
        for (const item of buttons) item.setAttribute("aria-pressed", String(item === button));
        demo.querySelector(".botQuestion").textContent = question;
        demo.querySelector(".botAnswer").textContent = answer;
        const apiOnly = key === "switch";
        demo.querySelector(".botWeb").hidden = apiOnly;
        demo.querySelector(".botApi").hidden = key === "explain";
        const tabs = demo.querySelectorAll(".botTabs span");
        tabs[0].classList.toggle("botCurrent", apiOnly);
        tabs[1].classList.toggle("botCurrent", !apiOnly);
        demo.classList.toggle("comparing", key === "compare");
      });
    }
  }
  const menu = document.querySelector(".menu");
  const recording = document.querySelector("#tour video");
  if (recording) {
    const chapters = [
      [0, "01 · The Atlas project is ready."],
      [2.4, "02 · Input is locked while the tool controls this tab."],
      [5.2, "03 · The tool types the test command."],
      [10.2, "04 · Three routes are checked locally."],
      [15.4, "05 · Control returns to you. The output stays visible."]
    ];
    const label = document.getElementById("chapter");
    recording.addEventListener("timeupdate", () => {
      const current = chapters.filter(([start]) => recording.currentTime >= start).pop();
      if (current) label.textContent = current[1];
    });
  }
  for (const link of document.querySelectorAll('a[href="#tour"]')) {
    link.addEventListener("click", () => {
      recording.play().catch(() => {
        // Playback may require interaction with the native media controls.
        recording.focus();
      });
    });
  }
  const collapse = () => menu.setAttribute("aria-expanded", "false");
  menu.onclick = () => menu.setAttribute("aria-expanded", String(menu.getAttribute("aria-expanded") !== "true"));
  document.querySelector(".mast nav").onclick = collapse;
  document.addEventListener("keydown", e => { if (e.key === "Escape") collapse(); });

  const terrain = document.querySelector(".landscape");
  if (terrain) {
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    svg.setAttribute("viewBox","0 0 1600 700");
    svg.setAttribute("preserveAspectRatio","none");
    // A quiet stack of sampled contours sweeps behind the window.
    for (let i = 0; i < 64; i++) {
      const path = document.createElementNS(svg.namespaceURI, "path");
      const d = [];
      for (let x = -5; x < 1620; x += 10) {
        const t = i / 64, u = x / 1600;
        const hill = (c,w) => Math.exp(-(((u - c) / w) ** 2));
        const y = 494 + t * 162 - 202 * hill(0.01 + 0.26*t,0.126) -
          246 * hill(0.92 + 0.12*t,0.126) + 30 * Math.cos(u*22 + 6*t) + 9*Math.sin(u*39-4*t);
        d.push((x === -5 ? "M" : "L")+x+" "+y.toFixed(1));
      }
      path.setAttribute("d", d.join(" "));
      path.setAttribute("opacity", String(0.62 - i * 0.008));
      svg.append(path);
    }
    terrain.append(svg);
  }

  const monthly = document.getElementById("monthly");
  if (!monthly) return;
  const annual = document.getElementById("annual");
  const testLinks = window.creemTestLinks;
  if (testLinks) {
    document.getElementById("availability").textContent = "Creem test store · No real payments · Use test data only.";
  }

  function select(yearly) {
    monthly.setAttribute("aria-pressed", String(!yearly));
    annual.setAttribute("aria-pressed", String(yearly));
    for (const cost of document.querySelectorAll(".cost")) {
      const {tier, month, year} = cost.dataset;
      if (tier === "free") continue;
      cost.querySelector("strong").textContent = "$" + (yearly ? year : month);
      cost.querySelector("span").textContent = yearly ? "/ year" : "/ month";
      cost.nextElementSibling.textContent = yearly ?
        "Save $" + (12 * Number(month) - Number(year)) + " a year vs. monthly" : "Billed monthly";
      if (testLinks) {
        const link = cost.parentNode.querySelector("a.btn");
        link.href = testLinks[tier + (yearly ? "Year" : "Month")];
        link.textContent = "Test checkout with Creem";
      }
    }
  }
  monthly.onclick = () => select(false);
  annual.onclick = () => select(true);
  select(false);
})();
