// One URL, one random assignment per consenting browser for the duration of the test.
(() => {
  "use strict";
  if (location.origin !== "https://museterm.app") return;
  const end = Date.parse("2027-01-29T06:00:00Z");
  const key = "museterm.home.v1";
  const preference = "museterm.analytics.v3";
  const home = location.pathname === "/";
  const valid = value => value === "A" || value === "B";
  const active = () => Date.now() < end;
  function clear() {
    try { localStorage.removeItem(key); }
    catch { /* Storage is unavailable, so no assignment can be reused. */ }
  }
  if (!active()) {
    clear();
    return;
  }
  function stored() {
    try {
      const choice = localStorage.getItem(preference);
      // Keep an existing experiment assignment while asking for updated consent.
      if (choice === "allow" || (choice === null && localStorage.getItem("museterm.analytics.v2") === "allow")) {
        return localStorage.getItem(key);
      }
    } catch { /* A private browser can still display either version. */ }
    return null;
  }
  const prior = home ? stored() : null;
  const group = valid(prior) ? prior : (home && Math.random() < 0.5 ? "A" : "B");
  if (home) document.documentElement.dataset.homeVariant = group;

  // Called only from the consent-gated analytics module. Keep the first assignment
  // if two tabs accepted analytics while displaying different versions.
  function expose() {
    if (!home || !active()) return null;
    const assigned = stored();
    if (valid(assigned) && assigned !== group) return null;
    try {
      if (localStorage.getItem(preference) === "allow") localStorage.setItem(key, group);
    } catch { /* The visible version remains valid for this page view. */ }
    return group;
  }
  window.museHomeTest = { expose, clear, active };
})();
