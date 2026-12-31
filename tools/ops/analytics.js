(() => {
  "use strict";
  const origin = "https://museterm.app";
  const canonical = document.querySelector('link[rel="canonical"]')?.href;
  if (location.origin !== origin || !canonical?.startsWith(origin + "/")) return;
  const id = "G-6VZFPFMP3W";
  const preference = "museterm.analytics.v1";
  const disabled = "ga-disable-" + id;
  const lifetime = 180 * 24 * 60 * 60;
  let started = false;
  const labels = {
    en: ["Website analytics", "Help improve MuseTerm", "May we use Google Analytics cookies to see which pages people visit and count download clicks?", "Privacy policy", "Decline", "Allow", "Cookie settings"],
    ja: ["アクセス解析", "MuseTerm の改善にご協力ください", "ページの閲覧状況とダウンロードのクリック数を調べるため、Google Analytics の Cookie を許可しますか？", "プライバシーポリシー", "拒否", "許可", "Cookie 設定"],
    de: ["Webanalyse", "MuseTerm verbessern", "Dürfen wir mit Google Analytics Cookies Seitenaufrufe und Klicks auf Downloads zählen?", "Datenschutz", "Ablehnen", "Erlauben", "Cookie-Einstellungen"]
  };
  const [notice, title, question, policy, reject, accept, preferences] = labels[document.documentElement.lang] || labels.en;

  // Never forward paths, search terms, query parameters or arbitrary hostnames.
  function referral() {
    if (!document.referrer) return "";
    const site = new URL(document.referrer);
    const sources = ["83d.me", "willdeep.com", "torows.com", "some.im", "github.com", "google.com", "bing.com"];
    if (site.protocol !== "https:" || !sources.includes(site.hostname.replace(/^www\./, ""))) return "";
    return site.origin + "/";
  }

  function readChoice() {
    try {
      return localStorage.getItem(preference);
    } catch {
      return null;
    }
  }

  function start() {
    if (started) return;
    started = true;
    window[disabled] = false;
    window.dataLayer = window.dataLayer || [];
    function gtag() { window.dataLayer.push(arguments); }
    gtag("consent", "default", {
      analytics_storage: "granted", ad_storage: "denied",
      ad_user_data: "denied", ad_personalization: "denied"
    });
    gtag("js", new Date());
    gtag("config", id, {
      page_location: canonical, page_referrer: referral(), cookie_expires: lifetime,
      allow_google_signals: false, allow_ad_personalization_signals: false
    });
    document.addEventListener("click", event => {
      const link = event.target.closest?.("a[href]");
      if (window[disabled] || link?.origin !== "https://img.niuwoai.com") return;
      if (/^\/mac-apps\/MuseTerm-[\d.]+(?:-rc\d+)?\.dmg$/.test(link.pathname)) {
        gtag("event", "museterm_download_click", { platform: "macos" });
      }
    });
    const tag = document.createElement("script");
    tag.async = true;
    tag.src = "https://www.googletagmanager.com/gtag/js?id=" + id;
    document.head.append(tag);
  }

  function stop() {
    window[disabled] = true;
    for (const name of ["_ga", "_ga_" + id.slice(2)]) {
      for (const domain of ["", "; Domain=museterm.app"]) {
        document.cookie = name + "=; Max-Age=0; Path=/; Secure" + domain;
      }
    }
    if (started) location.reload();
  }

  const panel = document.createElement("aside");
  panel.className = "analyticsNotice";
  panel.setAttribute("aria-label", notice);
  panel.innerHTML = `<p><strong>${title}</strong>${question} <a href="privacy.html">${policy}</a></p>`;
  const actions = document.createElement("div");
  panel.append(actions);
  function button(parent, label, callback) {
    const control = document.createElement("button");
    control.type = "button";
    control.textContent = label;
    control.addEventListener("click", callback);
    parent.append(control);
    return control;
  }
  function apply(choice) {
    panel.hidden = choice === "allow" || choice === "decline";
    if (choice === "allow") start();
    else if (started || choice === "decline") stop();
  }
  function choose(choice) {
    try {
      localStorage.setItem(preference, choice);
    } catch {
      // Keep the decision on this page only when browser storage is unavailable.
    }
    apply(choice);
    if (fromFooter) settings.focus();
  }
  let fromFooter = false;
  const decline = button(actions, reject, () => choose("decline"));
  button(actions, accept, () => choose("allow"));
  const settings = button(document.querySelector(".legalLine"), preferences, () => {
    fromFooter = true;
    panel.hidden = false;
    decline.focus();
  });
  document.body.append(panel);
  window.addEventListener("storage", event => {
    if (event.key === preference || event.key === null) apply(readChoice());
  });
  window.addEventListener("pageshow", event => {
    if (event.persisted) apply(readChoice());
  });
  apply(readChoice());
})();
