(() => {
  "use strict";
  const origin = "https://museterm.app";
  const canonical = document.querySelector('link[rel="canonical"]')?.href;
  if (location.origin !== origin || !canonical?.startsWith(origin + "/")) return;
  const id = "G-6VZFPFMP3W";
  const legacyPreference = "museterm.analytics.v1";
  const preference = "museterm.analytics.v2";
  const umamiSite = "56e1b6ef-ac77-488b-a001-116931c55a2a";
  const downloadEvent = "museterm_download_click";
  const disabled = "ga-disable-" + id;
  const lifetime = 180 * 24 * 60 * 60;
  let started = false;
  const labels = {
    en: ["Website analytics", "Help improve MuseTerm", "May we use Google Analytics cookies to compare homepage designs and count visits and Mac download clicks? Our cookie-free Umami server also counts visits and clicks.", "Privacy policy", "Decline", "Allow", "Cookie settings"],
    ja: ["アクセス解析", "MuseTerm の改善にご協力ください", "Google Analytics（Cookie 使用）と自社運営の Umami（Cookie 不使用）でページ閲覧と Mac 版のダウンロードクリックを集計してもよろしいですか？", "プライバシーポリシー", "拒否", "許可", "Cookie 設定"],
    de: ["Webanalyse", "MuseTerm verbessern", "Dürfen wir Seitenaufrufe und Mac-Download-Klicks mit Google Analytics (mit Cookies) und unserem eigenen Umami-Server (ohne Cookies) zählen?", "Datenschutz", "Ablehnen", "Erlauben", "Cookie-Einstellungen"]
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
      const choice = localStorage.getItem(preference);
      if (choice !== null) return choice;
      return localStorage.getItem(legacyPreference) === "decline" ? "decline" : null;
    } catch {
      return null;
    }
  }

  function recordVisit(name) {
    if (!started || window[disabled]) return;
    const payload = {
      website: umamiSite, hostname: location.hostname,
      url: new URL(canonical).pathname, referrer: referral(), name
    };
    fetch("https://stats.niuwoai.com/api/send", {
      method: "POST", credentials: "omit", referrerPolicy: "no-referrer",
      redirect: "error", keepalive: true, headers: {"Content-Type":"application/json"},
      body: JSON.stringify({type:"event", payload})
    }).then(response => {
      if (!response.ok) console.warn("Umami rejected an event", response.status);
    }).catch(() => console.warn("Umami unavailable"));
  }

  function start() {
    if (started) return;
    started = true;
    window[disabled] = false;
    recordVisit();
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
    const test = window.museHomeTest;
    let variant;
    function reportHero() {
      if (document.visibilityState !== "visible" || window[disabled] || variant) return;
      const group = test?.expose();
      if (!group) return;
      variant = "home1_" + group;
      gtag("event", "experience_impression", {
        exp_variant_string: "MuseTerm-home1-" + group, mt_home_variant: variant
      });
    }
    if (canonical === origin + "/" && test) {
      reportHero();
      document.addEventListener("visibilitychange", reportHero);
    }
    document.addEventListener("click", event => {
      const link = event.target.closest?.("a[href]");
      if (window[disabled] || link?.origin !== "https://img.niuwoai.com") return;
      if (/^\/mac-apps\/MuseTerm-[\d.]+(?:-rc\d+)?\.dmg$/.test(link.pathname)) {
        recordVisit(downloadEvent);
        const params = { platform: "macos" };
        if (variant && test.active()) params.mt_home_variant = variant;
        gtag("event", downloadEvent, params);
      }
    });
    const tag = document.createElement("script");
    tag.async = true;
    tag.src = "https://www.googletagmanager.com/gtag/js?id=" + id;
    document.head.append(tag);
  }

  function stop() {
    window[disabled] = true;
    window.museHomeTest?.clear();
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
      localStorage.removeItem(legacyPreference);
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
