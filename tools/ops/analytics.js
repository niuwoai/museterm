(() => {
  "use strict";
  const origin = "https://museterm.app";
  const canonical = document.querySelector('link[rel="canonical"]')?.href;
  if (location.origin !== origin || !canonical?.startsWith(origin + "/")) return;
  const id = "G-6VZFPFMP3W";
  const legacyPreferences = ["museterm.analytics.v2", "museterm.analytics.v1"];
  const preference = "museterm.analytics.v3";
  const campaignKey = "museterm.campaign.v1";
  const campaignLifetime = 30 * 60 * 1000;
  // Names alone cannot prevent emails, search queries or identifiers in UTM values.
  // Only public campaign labels belong here. Never forward free-form keywords.
  const campaigns = {
    utm_source: ["x", "twitter", "github", "reddit", "youtube", "linkedin", "newsletter", "google", "bing"],
    utm_medium: ["social", "paid_social", "organic_social", "referral", "email", "cpc", "video"],
    utm_campaign: ["termbot_launch", "termbot", "museterm", "museterm_us_search_termbot"],
    utm_content: ["3tabs_12s", "termbot_demo", "mcp_demo", "video", "image", "text", "mac_terminal"],
    utm_term: ["termbot", "museterm", "terminal", "mac_terminal", "ssh", "ai_terminal"]
  };
  const umamiSite = "56e1b6ef-ac77-488b-a001-116931c55a2a";
  const downloadEvent = "museterm_download_click";
  const disabled = "ga-disable-" + id;
  const lifetime = 180 * 24 * 60 * 60;
  let started = false;
  const labels = {
    en: ["Website analytics", "Help improve MuseTerm", "May we use Google Analytics (cookies) and our own Umami to compare homepage designs and measure visits and Mac download clicks by campaign? We keep approved campaign labels in this tab for up to 30 minutes. Change your choice in Cookie settings.", "Privacy policy", "Decline", "Allow", "Cookie settings"],
    ja: ["アクセス解析", "MuseTerm の改善にご協力ください", "Google Analytics（Cookie 使用）と自社の Umami でホームページの比較や、キャンペーン別の訪問・Mac 版ダウンロードのクリック計測を許可しますか？承認済みのラベルをこのタブに最長 30 分保存します。Cookie 設定で変更できます。", "プライバシーポリシー", "拒否", "許可", "Cookie 設定"],
    de: ["Webanalyse", "MuseTerm verbessern", "Dürfen wir mit Google Analytics (Cookies) und unserem eigenen Umami Startseiten vergleichen und Besuche und Mac-Download-Klicks nach Kampagne zählen? Freigegebene Kampagnenangaben speichern wir bis zu 30 Minuten in diesem Tab. Die Auswahl lässt sich in den Cookie-Einstellungen ändern.", "Datenschutz", "Ablehnen", "Erlauben", "Cookie-Einstellungen"]
  };
  const [notice, title, question, policy, reject, accept, preferences] = labels[document.documentElement.lang] || labels.en;

  // Referrals are independent of campaign labels. Never forward a referrer's path or query.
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
      return legacyPreferences.some(key => localStorage.getItem(key) === "decline") ? "decline" : null;
    } catch {
      return null;
    }
  }

  function approvedQuery(params) {
    const safe = new URLSearchParams();
    for (const [key, allowed] of Object.entries(campaigns)) {
      const values = params.getAll(key);
      if (values.length === 0) continue;
      if (values.length !== 1 || !allowed.includes(values[0])) return "";
      safe.set(key, values[0]);
    }
    return safe.has("utm_source") && safe.has("utm_medium") && safe.has("utm_campaign") ? safe.toString() : "";
  }

  function clearCampaign() {
    try { sessionStorage.removeItem(campaignKey); }
    catch { /* Storage is optional. */ }
  }

  function campaignForVisit() {
    const params = new URLSearchParams(location.search);
    if (Array.from(params.keys()).some(key => key.toLowerCase().startsWith("utm_"))) {
      clearCampaign();
      const query = approvedQuery(params);
      if (!query) return null;
      const entry = {query, expires: Date.now() + campaignLifetime};
      try { sessionStorage.setItem(campaignKey, JSON.stringify(entry)); }
      catch { /* Use the approved labels only on this page. */ }
      return entry;
    }
    try {
      const entry = JSON.parse(sessionStorage.getItem(campaignKey));
      const remaining = entry?.expires - Date.now();
      if (Number.isSafeInteger(entry?.expires) && remaining > 0 && remaining <= campaignLifetime && typeof entry.query === "string" &&
          entry.query && approvedQuery(new URLSearchParams(entry.query)) === entry.query) return entry;
    } catch { /* Discard inaccessible or malformed session data. */ }
    clearCampaign();
    return null;
  }

  let campaign;
  // The Google library can read document.location independently of page_location.
  // Only keep a real on-page anchor, without navigating or changing the canonical tag.
  function prepareLocation() {
    const anchor = location.hash.slice(1);
    const hash = anchor && document.getElementById(anchor) ? location.hash : "";
    if (!location.search && hash === location.hash) return true;
    try {
      history.replaceState(history.state, "", location.pathname + hash);
      return !location.search && location.hash === hash;
    } catch {
      return false;
    }
  }

  function recordVisit(name) {
    if (!started || window[disabled]) return;
    const url = new URL(canonical);
    if (campaign && campaign.expires > Date.now()) url.search = campaign.query;
    const payload = {
      website: umamiSite, hostname: location.hostname,
      url: url.pathname + url.search, referrer: referral(), name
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
    campaign = campaignForVisit();
    recordVisit();
    const googleReady = prepareLocation();
    window.dataLayer = window.dataLayer || [];
    function gtag() { window.dataLayer.push(arguments); }
    gtag("consent", "default", {
      analytics_storage: "granted", ad_storage: "denied",
      ad_user_data: "denied", ad_personalization: "denied"
    });

    const attribution = {};
    for (const [key, value] of new URLSearchParams(campaign?.query || "")) {
      attribution[key === "utm_campaign" ? "campaign_name" : key.replace("utm_", "campaign_")] = value;
    }
    const settings = {
      ...attribution,
      page_location: canonical, page_referrer: referral(), cookie_expires: lifetime,
      allow_google_signals: false, allow_ad_personalization_signals: false
    };
    // Set safe defaults before initialization, including for automatic page views.
    gtag("set", settings);
    gtag("js", new Date());
    gtag("config", id, settings);
    function expireCampaign() {
      if (!campaign || campaign.expires > Date.now()) return;
      campaign = null;
      clearCampaign();
      const reset = Object.fromEntries(Object.keys(attribution).map(key => [key, null]));
      gtag("set", reset);
      gtag("config", id, {...reset, update:true, send_page_view:false});
    }
    if (campaign) {
      setTimeout(expireCampaign, campaign.expires - Date.now());
      window.addEventListener("pageshow", expireCampaign);
    }
    const test = window.museHomeTest;
    let variant;
    function reportHero() {
      if (document.visibilityState !== "visible" || window[disabled] || variant) return;
      const group = test?.expose();
      if (!group) return;
      expireCampaign();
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
        expireCampaign();
        recordVisit(downloadEvent);
        const params = { platform: "macos" };
        if (variant && test.active()) params.mt_home_variant = variant;
        gtag("event", downloadEvent, params);
      }
    });
    if (!googleReady) return;
    const tag = document.createElement("script");
    tag.async = true;
    tag.referrerPolicy = "no-referrer";
    tag.src = "https://www.googletagmanager.com/gtag/js?id=" + id;
    document.head.append(tag);
  }

  function stop() {
    window[disabled] = true;
    campaign = null;
    clearCampaign();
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
      for (const key of legacyPreferences) localStorage.removeItem(key);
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
