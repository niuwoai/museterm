(() => {
  "use strict";

  const bridge = window.museterm;
  if (bridge && (bridge.theme === "dark" || bridge.theme === "light")) {
    document.documentElement.dataset.theme = bridge.theme;
  }

  const MAX_IMAGE_CACHE = 30;
  const MAX_CONCURRENT_THUMBS = 2;

  const state = {
    config: {
      defaultFilter: "all",
      pageSize: 50,
      autoRefreshSeconds: 3,
    },
    filter: "all",
    query: "",
    items: [],
    total: 0,
    hasMore: false,
    counts: { all: 0, text: 0, image: 0, pinned: 0 },
    initialized: false,
    loading: true,
    loadingMore: false,
    listRequestInFlight: false,
    reqSeq: 0,
    refreshTimer: null,
    searchDebounceTimer: null,
    toastTimer: null,
    toastActionHandler: null,
    textModal: {
      open: false,
      id: null,
      requestId: null,
      text: null,
      pinned: false,
    },
    lightbox: {
      open: false,
      id: null,
      requestId: null,
      zoomed: false,
      pinned: false,
      found: false,
    },
    imageCache: new Map(),
    thumbQueue: [],
    thumbInFlight: new Set(),
  };

  // DOM references
  const els = {
    refreshBtn: document.getElementById("refreshBtn"),
    clearBtn: document.getElementById("clearBtn"),
    searchInput: document.getElementById("searchInput"),
    searchClearBtn: document.getElementById("searchClearBtn"),
    filterTabs: Array.from(document.querySelectorAll(".filter-tab")),
    countBadges: {
      all: document.querySelector('[data-count="all"]'),
      text: document.querySelector('[data-count="text"]'),
      image: document.querySelector('[data-count="image"]'),
      pinned: document.querySelector('[data-count="pinned"]'),
    },
    errorBanner: document.getElementById("errorBanner"),
    errorBannerText: document.getElementById("errorBannerText"),
    errorBannerClose: document.getElementById("errorBannerClose"),
    listContainer: document.getElementById("listContainer"),
    loadingState: document.getElementById("loadingState"),
    emptyState: document.getElementById("emptyState"),
    emptyStateTitle: document.getElementById("emptyStateTitle"),
    emptyStateDesc: document.getElementById("emptyStateDesc"),
    listItems: document.getElementById("listItems"),
    loadMoreWrap: document.getElementById("loadMoreWrap"),
    loadMoreBtn: document.getElementById("loadMoreBtn"),
    scrollSentinel: document.getElementById("scrollSentinel"),
    listFooter: document.getElementById("listFooter"),

    textModal: document.getElementById("textModal"),
    textModalTitle: document.getElementById("textModalTitle"),
    textModalMeta: document.getElementById("textModalMeta"),
    textModalClose: document.getElementById("textModalClose"),
    textModalLoading: document.getElementById("textModalLoading"),
    textModalError: document.getElementById("textModalError"),
    textModalPre: document.getElementById("textModalPre"),
    textModalFillBtn: document.getElementById("textModalFillBtn"),
    textModalFillFirstLineBtn: document.getElementById("textModalFillFirstLineBtn"),
    textModalCopyBtn: document.getElementById("textModalCopyBtn"),
    textModalPinBtn: document.getElementById("textModalPinBtn"),

    imageLightbox: document.getElementById("imageLightbox"),
    lightboxTitle: document.getElementById("lightboxTitle"),
    lightboxMeta: document.getElementById("lightboxMeta"),
    lightboxClose: document.getElementById("lightboxClose"),
    lightboxStage: document.getElementById("lightboxStage"),
    lightboxLoading: document.getElementById("lightboxLoading"),
    lightboxError: document.getElementById("lightboxError"),
    lightboxImg: document.getElementById("lightboxImg"),
    lightboxCopyBtn: document.getElementById("lightboxCopyBtn"),
    lightboxFillPathBtn: document.getElementById("lightboxFillPathBtn"),
    lightboxPinBtn: document.getElementById("lightboxPinBtn"),
    lightboxZoomBtn: document.getElementById("lightboxZoomBtn"),

    clearModal: document.getElementById("clearModal"),
    clearModalClose: document.getElementById("clearModalClose"),
    clearCancelBtn: document.getElementById("clearCancelBtn"),
    clearConfirmBtn: document.getElementById("clearConfirmBtn"),

    toast: document.getElementById("toast"),
    toastText: document.getElementById("toastText"),
    toastAction: document.getElementById("toastAction"),
    toastClose: document.getElementById("toastClose"),
  };

  function postToWorker(payload) {
    if (!bridge || typeof bridge.postMessage !== "function") {
      showErrorBanner("MuseTerm sidecar bridge (window.museterm) is unavailable.");
      return false;
    }
    bridge.postMessage(payload);
    return true;
  }

  function nextRequestId(prefix) {
    state.reqSeq += 1;
    return `${prefix}:${state.reqSeq}`;
  }

  function toMillis(timestamp) {
    if (typeof timestamp !== "number" || !Number.isFinite(timestamp) || timestamp <= 0) {
      return 0;
    }
    return timestamp < 1e12 ? timestamp * 1000 : timestamp;
  }

  function formatRelativeTime(timestamp) {
    const ms = toMillis(timestamp);
    if (!ms) return "";
    const diffSec = Math.max(0, Math.floor((Date.now() - ms) / 1000));
    if (diffSec < 10) return "刚刚";
    if (diffSec < 60) return `${diffSec}s ago`;
    const diffMin = Math.floor(diffSec / 60);
    if (diffMin < 60) return `${diffMin}m ago`;
    const diffHour = Math.floor(diffMin / 60);
    if (diffHour < 24) return `${diffHour}h ago`;
    const d = new Date(ms);
    const mm = String(d.getMonth() + 1).padStart(2, "0");
    const dd = String(d.getDate()).padStart(2, "0");
    const hh = String(d.getHours()).padStart(2, "0");
    const mi = String(d.getMinutes()).padStart(2, "0");
    return `${mm}-${dd} ${hh}:${mi}`;
  }

  function formatFullTime(timestamp) {
    const ms = toMillis(timestamp);
    if (!ms) return "";
    const d = new Date(ms);
    const yyyy = d.getFullYear();
    const mm = String(d.getMonth() + 1).padStart(2, "0");
    const dd = String(d.getDate()).padStart(2, "0");
    const hh = String(d.getHours()).padStart(2, "0");
    const mi = String(d.getMinutes()).padStart(2, "0");
    const ss = String(d.getSeconds()).padStart(2, "0");
    return `${yyyy}-${mm}-${dd} ${hh}:${mi}:${ss}`;
  }

  function formatBytes(bytes) {
    if (typeof bytes !== "number" || !Number.isFinite(bytes) || bytes < 0) return "0 B";
    if (bytes < 1024) return `${bytes} B`;
    if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
    return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
  }

  function rememberImage(id, payload) {
    if (!id) return;
    if (state.imageCache.has(id)) {
      state.imageCache.delete(id);
    } else if (state.imageCache.size >= MAX_IMAGE_CACHE) {
      const oldest = state.imageCache.keys().next().value;
      if (oldest !== undefined) state.imageCache.delete(oldest);
    }
    state.imageCache.set(id, payload);
  }

  // Banner & Toast
  function showErrorBanner(message) {
    els.errorBannerText.textContent = message || "Unknown error";
    els.errorBanner.classList.remove("hidden");
  }

  function hideErrorBanner() {
    els.errorBanner.classList.add("hidden");
    els.errorBannerText.textContent = "";
  }

  function hideToast() {
    if (state.toastTimer) {
      clearTimeout(state.toastTimer);
      state.toastTimer = null;
    }
    state.toastActionHandler = null;
    els.toast.classList.add("hidden");
    els.toast.classList.remove("toast-success", "toast-error", "toast-warning");
    els.toastAction.classList.add("hidden");
    els.toastAction.textContent = "";
  }

  function showToast(message, options = {}) {
    const { variant = "info", duration = 3400, actionLabel = null, onAction = null } = options;
    hideToast();
    els.toastText.textContent = message;
    if (variant === "success") els.toast.classList.add("toast-success");
    else if (variant === "error") els.toast.classList.add("toast-error");
    else if (variant === "warning") els.toast.classList.add("toast-warning");

    if (actionLabel && typeof onAction === "function") {
      state.toastActionHandler = onAction;
      els.toastAction.textContent = actionLabel;
      els.toastAction.classList.remove("hidden");
    }

    els.toast.classList.remove("hidden");
    if (duration > 0) {
      state.toastTimer = setTimeout(hideToast, duration);
    }
  }

  // Auto-refresh
  function restartAutoRefresh() {
    if (state.refreshTimer) {
      clearInterval(state.refreshTimer);
      state.refreshTimer = null;
    }
    const seconds = Number(state.config.autoRefreshSeconds);
    if (!Number.isFinite(seconds) || seconds <= 0) return;
    state.refreshTimer = setInterval(() => {
      if (document.hidden || state.listRequestInFlight) return;
      postToWorker({ type: "checkUpdates" });
    }, seconds * 1000);
  }

  // List requests
  function requestList(options = {}) {
    const append = Boolean(options.append);
    const offset = append ? state.items.length : 0;
    const limit = typeof options.limit === "number" ? options.limit : state.config.pageSize;

    if (append) {
      if (!state.hasMore || state.loadingMore || state.loading) return;
      state.loadingMore = true;
      updateLoadMoreUI();
    } else if (!options.silent) {
      state.loading = !state.initialized;
    }
    state.listRequestInFlight = true;

    postToWorker({
      type: "list",
      filter: state.filter,
      query: state.query,
      offset,
      limit,
      append,
    });
  }

  // Thumbnail lazy loading
  function enqueueThumb(id) {
    if (!id) return;
    if (state.imageCache.has(id) || state.thumbInFlight.has(id)) return;
    if (!state.thumbQueue.includes(id)) {
      state.thumbQueue.push(id);
    }
    pumpThumbQueue();
  }

  function pumpThumbQueue() {
    while (state.thumbInFlight.size < MAX_CONCURRENT_THUMBS && state.thumbQueue.length > 0) {
      const id = state.thumbQueue.shift();
      if (!id || state.imageCache.has(id) || state.thumbInFlight.has(id)) continue;
      state.thumbInFlight.add(id);
      postToWorker({ type: "getImage", id, requestId: nextRequestId("thumb") });
    }
  }

  const thumbObserver =
    typeof IntersectionObserver !== "undefined"
      ? new IntersectionObserver(
          (entries) => {
            for (const entry of entries) {
              if (!entry.isIntersecting) continue;
              const id = entry.target.dataset.imageId;
              thumbObserver.unobserve(entry.target);
              if (id) enqueueThumb(id);
            }
          },
          { root: els.listContainer, rootMargin: "120px 0px" }
        )
      : null;

  const infiniteScrollObserver =
    typeof IntersectionObserver !== "undefined"
      ? new IntersectionObserver(
          (entries) => {
            for (const entry of entries) {
              if (entry.isIntersecting && state.hasMore && !state.loadingMore && !state.loading) {
                requestList({ append: true });
              }
            }
          },
          { root: els.listContainer, rootMargin: "140px 0px" }
        )
      : null;

  if (infiniteScrollObserver && els.scrollSentinel) {
    infiniteScrollObserver.observe(els.scrollSentinel);
  }

  // Tabs & counts UI
  function syncTabsUI() {
    for (const tab of els.filterTabs) {
      const active = tab.dataset.filter === state.filter;
      tab.classList.toggle("active", active);
      tab.setAttribute("aria-selected", active ? "true" : "false");
    }
    const keys = ["all", "text", "image", "pinned"];
    for (const key of keys) {
      const badge = els.countBadges[key];
      if (badge) {
        const n = state.counts[key];
        badge.textContent = String(typeof n === "number" ? n : 0);
      }
    }
  }

  function updateLoadMoreUI() {
    if (state.hasMore && state.items.length > 0) {
      els.loadMoreWrap.classList.remove("hidden");
      const remaining = Math.max(0, state.total - state.items.length);
      els.loadMoreBtn.disabled = state.loadingMore;
      els.loadMoreBtn.textContent = state.loadingMore
        ? "加载中… / Loading…"
        : remaining > 0
          ? `加载更多 / Load more (${remaining})`
          : "加载更多 / Load more";
    } else {
      els.loadMoreWrap.classList.add("hidden");
    }

    if (!state.loading && state.items.length > 0 && !state.hasMore) {
      els.listFooter.textContent = `已显示 ${state.items.length} / ${state.total} 条 · Showing ${state.items.length} of ${state.total}`;
      els.listFooter.classList.remove("hidden");
    } else {
      els.listFooter.classList.add("hidden");
    }
  }

  function updateEmptyAndLoadingUI() {
    if (state.loading) {
      els.loadingState.classList.remove("hidden");
      els.emptyState.classList.add("hidden");
      return;
    }
    els.loadingState.classList.add("hidden");

    if (state.items.length === 0) {
      els.emptyState.classList.remove("hidden");
      if (state.query) {
        els.emptyStateTitle.textContent = "未找到匹配项 · No matches";
        els.emptyStateDesc.textContent = `没有与 “${state.query}” 匹配的粘贴记录`;
      } else if (state.filter === "pinned") {
        els.emptyStateTitle.textContent = "暂无置顶记录 · No pinned items";
        els.emptyStateDesc.textContent = "点击卡片上的置顶按钮可固定常用内容";
      } else if (state.filter === "image") {
        els.emptyStateTitle.textContent = "暂无图片记录 · No images";
        els.emptyStateDesc.textContent = "在终端粘贴图片后会出现在这里";
      } else if (state.filter === "text") {
        els.emptyStateTitle.textContent = "暂无文本记录 · No text items";
        els.emptyStateDesc.textContent = "在终端粘贴文本后会出现在这里";
      } else {
        els.emptyStateTitle.textContent = "暂无粘贴历史 · Empty history";
        els.emptyStateDesc.textContent = "在终端粘贴文本或图片后会显示在这里";
      }
    } else {
      els.emptyState.classList.add("hidden");
    }
  }

  function applyThumbToSlot(slot, cached) {
    if (!slot) return;
    slot.textContent = "";
    if (cached && cached.found && cached.dataUrl) {
      const img = document.createElement("img");
      img.className = "image-thumb";
      img.src = cached.dataUrl;
      img.alt = cached.filename || "Pasted image";
      slot.appendChild(img);
    } else {
      const placeholder = document.createElement("div");
      placeholder.className = "image-placeholder";
      const label = document.createElement("span");
      label.textContent =
        cached && cached.error
          ? cached.error
          : cached && cached.found === false
            ? "图片已失效 / Image unavailable"
            : "点击查看大图 / Click to view image";
      placeholder.appendChild(label);
      slot.appendChild(placeholder);
    }
  }

  function updateCardThumbInDOM(id, cached) {
    const slot = els.listItems.querySelector(`.image-preview-box[data-image-id="${CSS.escape(id)}"]`);
    if (slot) {
      applyThumbToSlot(slot, cached);
    }
  }

  function createItemCard(item) {
    const card = document.createElement("article");
    card.className = "item-card" + (item.pinned ? " is-pinned" : "");
    card.dataset.itemId = item.id;
    card.setAttribute("role", "listitem");

    const main = document.createElement("div");
    main.className = "card-main";

    // Meta row
    const meta = document.createElement("div");
    meta.className = "card-meta";

    const metaLeft = document.createElement("div");
    metaLeft.className = "meta-left";

    const kindBadge = document.createElement("span");
    kindBadge.className = `kind-badge kind-${item.kind}`;
    kindBadge.textContent = item.kind === "image" ? "IMG" : "TXT";
    metaLeft.appendChild(kindBadge);

    if (item.pinned) {
      const pinBadge = document.createElement("span");
      pinBadge.className = "flag-badge flag-pinned";
      pinBadge.textContent = "置顶";
      metaLeft.appendChild(pinBadge);
    }

    if (item.kind === "text") {
      if (item.multilinePreview) {
        const multiBadge = document.createElement("span");
        multiBadge.className = "flag-badge";
        multiBadge.textContent = "多行";
        metaLeft.appendChild(multiBadge);
      }
      if (item.truncated) {
        const truncBadge = document.createElement("span");
        truncBadge.className = "flag-badge";
        truncBadge.textContent = "已截断";
        metaLeft.appendChild(truncBadge);
      }
    } else if (item.width && item.height) {
      const dimBadge = document.createElement("span");
      dimBadge.className = "flag-badge";
      dimBadge.textContent = `${item.width}×${item.height}`;
      metaLeft.appendChild(dimBadge);
    }

    const metaRight = document.createElement("div");
    metaRight.className = "meta-right";

    const sizeEl = document.createElement("span");
    sizeEl.className = "meta-stat";
    sizeEl.textContent = formatBytes(item.byteCount);
    metaRight.appendChild(sizeEl);

    const timeEl = document.createElement("span");
    timeEl.className = "meta-stat";
    timeEl.textContent = formatRelativeTime(item.timestamp);
    timeEl.title = formatFullTime(item.timestamp);
    metaRight.appendChild(timeEl);

    meta.appendChild(metaLeft);
    meta.appendChild(metaRight);
    main.appendChild(meta);

    // Body
    if (item.kind === "text") {
      const pre = document.createElement("pre");
      pre.className = "text-preview" + (item.truncated ? " is-truncated" : "");
      pre.textContent = item.preview ?? "";
      main.appendChild(pre);
      main.title = "点击查看全文 / Click to view full text";
      main.addEventListener("click", () => openTextDetail(item));
    } else {
      const previewBox = document.createElement("div");
      previewBox.className = "image-preview-box";
      previewBox.dataset.imageId = item.id;

      const cached = state.imageCache.get(item.id);
      if (cached) {
        applyThumbToSlot(previewBox, cached);
      } else {
        applyThumbToSlot(previewBox, null);
        if (thumbObserver) {
          thumbObserver.observe(previewBox);
        } else {
          enqueueThumb(item.id);
        }
      }
      main.appendChild(previewBox);

      const caption = document.createElement("div");
      caption.className = "image-caption";

      const fname = document.createElement("span");
      fname.className = "image-filename";
      fname.textContent = item.imageFilename || item.id;
      fname.title = item.imageFilename || item.id;

      const hint = document.createElement("span");
      hint.className = "image-hint";
      hint.textContent = "查看大图";

      caption.appendChild(fname);
      caption.appendChild(hint);
      main.appendChild(caption);

      main.title = "点击查看大图 / Click to open lightbox";
      main.addEventListener("click", () => openImageLightbox(item));
    }

    card.appendChild(main);

    // Footer actions
    const actions = document.createElement("div");
    actions.className = "card-actions";

    const actionsLeft = document.createElement("div");
    actionsLeft.className = "card-actions-left";

    if (item.kind === "text") {
      const fillBtn = document.createElement("button");
      fillBtn.type = "button";
      fillBtn.className = "action-btn primary";
      fillBtn.textContent = "填入终端 Fill";
      fillBtn.addEventListener("click", (e) => {
        e.stopPropagation();
        postToWorker({ type: "fillText", id: item.id });
      });
      actionsLeft.appendChild(fillBtn);
    } else {
      const copyImgBtn = document.createElement("button");
      copyImgBtn.type = "button";
      copyImgBtn.className = "action-btn primary";
      copyImgBtn.textContent = "复制 Copy";
      copyImgBtn.title = "复制图片数据到剪贴板 / Copy image to clipboard";
      copyImgBtn.addEventListener("click", (e) => {
        e.stopPropagation();
        postToWorker({ type: "copyImage", id: item.id });
      });
      actionsLeft.appendChild(copyImgBtn);

      const fillPathBtn = document.createElement("button");
      fillPathBtn.type = "button";
      fillPathBtn.className = "action-btn";
      fillPathBtn.textContent = "填入路径 Fill Path";
      fillPathBtn.addEventListener("click", (e) => {
        e.stopPropagation();
        postToWorker({ type: "fillImagePath", id: item.id });
      });
      actionsLeft.appendChild(fillPathBtn);
    }

    const actionsRight = document.createElement("div");
    actionsRight.className = "card-actions-right";

    const pinBtn = document.createElement("button");
    pinBtn.type = "button";
    pinBtn.className = "action-btn pin-btn" + (item.pinned ? " pinned-active" : "");
    pinBtn.textContent = item.pinned ? "已置顶 Pinned" : "置顶 Pin";
    pinBtn.addEventListener("click", (e) => {
      e.stopPropagation();
      postToWorker({ type: "togglePin", id: item.id });
    });
    actionsRight.appendChild(pinBtn);

    actions.appendChild(actionsLeft);
    actions.appendChild(actionsRight);
    card.appendChild(actions);

    return card;
  }

  function renderList(appendStartIndex = 0) {
    if (appendStartIndex === 0) {
      if (thumbObserver) thumbObserver.disconnect();
      els.listItems.textContent = "";
    }
    const frag = document.createDocumentFragment();
    for (let i = appendStartIndex; i < state.items.length; i += 1) {
      frag.appendChild(createItemCard(state.items[i]));
    }
    els.listItems.appendChild(frag);
    updateEmptyAndLoadingUI();
    updateLoadMoreUI();
  }

  function updateCardPinInDOM(id, pinned) {
    const card = els.listItems.querySelector(`.item-card[data-item-id="${CSS.escape(id)}"]`);
    if (!card) return;
    card.classList.toggle("is-pinned", pinned);
    const metaLeft = card.querySelector(".meta-left");
    if (metaLeft) {
      const existing = metaLeft.querySelector(".flag-pinned");
      if (pinned && !existing) {
        const pinBadge = document.createElement("span");
        pinBadge.className = "flag-badge flag-pinned";
        pinBadge.textContent = "置顶";
        const kindBadge = metaLeft.querySelector(".kind-badge");
        if (kindBadge && kindBadge.nextSibling) {
          metaLeft.insertBefore(pinBadge, kindBadge.nextSibling);
        } else {
          metaLeft.appendChild(pinBadge);
        }
      } else if (!pinned && existing) {
        existing.remove();
      }
    }
    const pinBtn = card.querySelector(".pin-btn");
    if (pinBtn) {
      pinBtn.classList.toggle("pinned-active", pinned);
      pinBtn.textContent = pinned ? "已置顶 Pinned" : "置顶 Pin";
    }
  }

  // Text Detail Modal
  function setModalPinButton(btn, pinned) {
    btn.classList.toggle("pinned-active", pinned);
    btn.textContent = pinned ? "取消置顶 Unpin" : "置顶 Pin";
  }

  function renderMetaChips(container, chips) {
    container.textContent = "";
    for (const text of chips) {
      if (!text) continue;
      const span = document.createElement("span");
      span.textContent = text;
      container.appendChild(span);
    }
  }

  function openTextDetail(item) {
    const requestId = nextRequestId("text");
    state.textModal = {
      open: true,
      id: item.id,
      requestId,
      text: null,
      pinned: Boolean(item.pinned),
    };

    els.textModalTitle.textContent = "文本详情 · Text Detail";
    renderMetaChips(els.textModalMeta, [
      formatFullTime(item.timestamp),
      formatBytes(item.byteCount),
      item.truncated ? "已截断 Truncated" : "",
    ]);

    els.textModalLoading.classList.remove("hidden");
    els.textModalError.classList.add("hidden");
    els.textModalPre.classList.add("hidden");
    els.textModalPre.textContent = "";

    els.textModalFillBtn.disabled = true;
    els.textModalCopyBtn.disabled = true;
    els.textModalFillFirstLineBtn.classList.add("hidden");
    setModalPinButton(els.textModalPinBtn, state.textModal.pinned);

    els.textModal.classList.remove("hidden");
    postToWorker({ type: "getText", id: item.id, requestId });
  }

  function closeTextModal() {
    state.textModal.open = false;
    state.textModal.id = null;
    state.textModal.requestId = null;
    state.textModal.text = null;
    els.textModal.classList.add("hidden");
  }

  function handleTextDetail(msg) {
    if (!state.textModal.open) return;
    if (msg.requestId && msg.requestId !== state.textModal.requestId) return;
    if (msg.id && state.textModal.id && msg.id !== state.textModal.id) return;

    els.textModalLoading.classList.add("hidden");

    if (!msg.found) {
      els.textModalError.textContent = "该粘贴记录已不存在 / Record not found.";
      els.textModalError.classList.remove("hidden");
      els.textModalFillBtn.disabled = true;
      els.textModalCopyBtn.disabled = true;
      return;
    }

    const fullText = typeof msg.text === "string" ? msg.text : "";
    state.textModal.text = fullText;

    const lineCount = fullText ? fullText.split(/\r?\n/).length : 0;
    renderMetaChips(els.textModalMeta, [
      formatFullTime(msg.timestamp),
      formatBytes(msg.byteCount),
      lineCount > 0 ? `${lineCount} 行` : "",
      msg.truncated ? "已截断 Truncated" : "",
    ]);

    els.textModalPre.textContent = fullText;
    els.textModalPre.classList.remove("hidden");
    els.textModalFillBtn.disabled = false;
    els.textModalCopyBtn.disabled = false;

    const isMultiline = /[\r\n]/.test(fullText.trim());
    els.textModalFillFirstLineBtn.classList.toggle("hidden", !isMultiline);
  }

  // Image Lightbox Modal
  function setLightboxZoom(zoomed) {
    state.lightbox.zoomed = zoomed;
    els.lightboxStage.classList.toggle("is-zoomed", zoomed);
    els.lightboxZoomBtn.textContent = zoomed ? "适应 Fit" : "100%";
  }

  function openImageLightbox(item) {
    const requestId = nextRequestId("lightbox");
    state.lightbox = {
      open: true,
      id: item.id,
      requestId,
      zoomed: false,
      pinned: Boolean(item.pinned),
      found: false,
    };

    els.lightboxTitle.textContent = item.imageFilename || "图片预览 · Image";
    renderMetaChips(els.lightboxMeta, [
      item.width && item.height ? `${item.width}×${item.height}` : "",
      formatBytes(item.byteCount),
      formatFullTime(item.timestamp),
    ]);

    setLightboxZoom(false);
    setModalPinButton(els.lightboxPinBtn, state.lightbox.pinned);

    const cached = state.imageCache.get(item.id);
    if (cached && cached.found && cached.dataUrl) {
      state.lightbox.found = true;
      els.lightboxLoading.classList.add("hidden");
      els.lightboxError.classList.add("hidden");
      els.lightboxImg.src = cached.dataUrl;
      els.lightboxImg.alt = cached.filename || item.imageFilename || "Pasted image";
      els.lightboxImg.classList.remove("hidden");
      els.lightboxCopyBtn.disabled = false;
      els.lightboxFillPathBtn.disabled = false;
      els.lightboxZoomBtn.disabled = false;
    } else {
      els.lightboxLoading.classList.remove("hidden");
      els.lightboxError.classList.add("hidden");
      els.lightboxImg.classList.add("hidden");
      els.lightboxImg.removeAttribute("src");
      els.lightboxCopyBtn.disabled = false;
      els.lightboxFillPathBtn.disabled = false;
      els.lightboxZoomBtn.disabled = true;
    }

    els.imageLightbox.classList.remove("hidden");
    // Always query worker on click as required by the plugin contract
    postToWorker({ type: "getImage", id: item.id, requestId });
  }

  function closeImageLightbox() {
    state.lightbox.open = false;
    state.lightbox.id = null;
    state.lightbox.requestId = null;
    els.imageLightbox.classList.add("hidden");
  }

  function handleImageData(msg) {
    const id = typeof msg.id === "string" ? msg.id : "";
    if (id) {
      state.thumbInFlight.delete(id);
      pumpThumbQueue();

      const cached = {
        found: Boolean(msg.found),
        dataUrl: msg.dataUrl || null,
        mimeType: msg.mimeType || "image/png",
        filename: msg.filename || "",
        width: msg.width,
        height: msg.height,
        byteCount: msg.byteCount,
        timestamp: msg.timestamp,
        error: msg.error,
      };
      if (cached.found) {
        rememberImage(id, cached);
      }
      updateCardThumbInDOM(id, cached);
    }

    if (!state.lightbox.open) return;
    if (msg.requestId && msg.requestId !== state.lightbox.requestId) return;
    if (id && state.lightbox.id && id !== state.lightbox.id) return;

    els.lightboxLoading.classList.add("hidden");

    if (!msg.found) {
      state.lightbox.found = false;
      els.lightboxImg.classList.add("hidden");
      els.lightboxError.textContent = "该图片记录已不存在 / Image record not found.";
      els.lightboxError.classList.remove("hidden");
      els.lightboxCopyBtn.disabled = true;
      els.lightboxFillPathBtn.disabled = true;
      els.lightboxZoomBtn.disabled = true;
      return;
    }

    state.lightbox.found = true;
    if (msg.filename) {
      els.lightboxTitle.textContent = msg.filename;
    }
    renderMetaChips(els.lightboxMeta, [
      msg.width && msg.height ? `${msg.width}×${msg.height}` : "",
      formatBytes(msg.byteCount),
      msg.mimeType || "",
      formatFullTime(msg.timestamp),
    ]);

    if (msg.dataUrl) {
      els.lightboxError.classList.add("hidden");
      els.lightboxImg.src = msg.dataUrl;
      els.lightboxImg.alt = msg.filename || "Pasted image";
      els.lightboxImg.classList.remove("hidden");
      els.lightboxCopyBtn.disabled = false;
      els.lightboxFillPathBtn.disabled = false;
      els.lightboxZoomBtn.disabled = false;
    } else {
      els.lightboxImg.classList.add("hidden");
      els.lightboxError.textContent = msg.error || "无法内联预览该图片 / Unable to preview image.";
      els.lightboxError.classList.remove("hidden");
      els.lightboxCopyBtn.disabled = false;
      els.lightboxFillPathBtn.disabled = false;
      els.lightboxZoomBtn.disabled = true;
    }
  }

  // Clear Confirmation Modal
  function openClearModal() {
    els.clearModal.classList.remove("hidden");
  }

  function closeClearModal() {
    els.clearModal.classList.add("hidden");
  }

  // Clipboard copy helper
  async function copyTextToClipboard(text) {
    if (navigator.clipboard && typeof navigator.clipboard.writeText === "function") {
      try {
        await navigator.clipboard.writeText(text);
        return true;
      } catch {
        // Fallback below
      }
    }
    try {
      const ta = document.createElement("textarea");
      ta.value = text;
      ta.setAttribute("readonly", "");
      ta.style.position = "fixed";
      ta.style.opacity = "0";
      document.body.appendChild(ta);
      ta.select();
      const ok = document.execCommand("copy");
      document.body.removeChild(ta);
      return ok;
    } catch {
      return false;
    }
  }

  // Worker message dispatcher
  function handleWorkerMessage(msg) {
    if (!msg || typeof msg !== "object") return;

    switch (msg.type) {
      case "config": {
        if (msg.config && typeof msg.config === "object") {
          state.config = {
            defaultFilter: msg.config.defaultFilter || "all",
            pageSize: typeof msg.config.pageSize === "number" ? msg.config.pageSize : 50,
            autoRefreshSeconds:
              typeof msg.config.autoRefreshSeconds === "number" ? msg.config.autoRefreshSeconds : 3,
          };
          if (!state.initialized) {
            state.filter = state.config.defaultFilter;
            syncTabsUI();
          }
          restartAutoRefresh();
        }
        break;
      }

      case "list": {
        state.initialized = true;
        state.loading = false;
        state.loadingMore = false;
        state.listRequestInFlight = false;

        if (typeof msg.filter === "string") {
          state.filter = msg.filter;
        }
        if (typeof msg.query === "string") {
          state.query = msg.query;
          if (msg.query === "" && document.activeElement !== els.searchInput) {
            els.searchInput.value = "";
            els.searchClearBtn.classList.add("hidden");
          }
        }
        if (msg.counts && typeof msg.counts === "object") {
          state.counts = {
            all: Number(msg.counts.all) || 0,
            text: Number(msg.counts.text) || 0,
            image: Number(msg.counts.image) || 0,
            pinned: Number(msg.counts.pinned) || 0,
          };
        }
        state.total = typeof msg.total === "number" ? msg.total : 0;
        state.hasMore = Boolean(msg.hasMore);

        const incoming = Array.isArray(msg.items) ? msg.items : [];
        if (msg.append) {
          const existingIds = new Set(state.items.map((item) => item.id));
          const startIndex = state.items.length;
          for (const item of incoming) {
            if (!existingIds.has(item.id)) {
              state.items.push(item);
              existingIds.add(item.id);
            }
          }
          syncTabsUI();
          renderList(startIndex);
        } else {
          state.items = incoming;
          syncTabsUI();
          renderList(0);
        }
        break;
      }

      case "changed": {
        const refreshLimit = Math.min(200, Math.max(state.config.pageSize, state.items.length || state.config.pageSize));
        requestList({ append: false, silent: true, limit: refreshLimit });
        break;
      }

      case "textDetail": {
        handleTextDetail(msg);
        break;
      }

      case "imageData": {
        handleImageData(msg);
        break;
      }

      case "pinUpdated": {
        const id = typeof msg.id === "string" ? msg.id : "";
        const pinned = Boolean(msg.pinned);
        if (typeof msg.pinnedCount === "number") {
          state.counts.pinned = msg.pinnedCount;
        }
        for (const item of state.items) {
          if (item.id === id) {
            item.pinned = pinned;
            break;
          }
        }
        if (state.filter === "pinned" && !pinned) {
          state.items = state.items.filter((item) => item.id !== id);
          state.total = Math.max(0, state.total - 1);
          syncTabsUI();
          renderList(0);
        } else {
          syncTabsUI();
          updateCardPinInDOM(id, pinned);
        }

        if (state.textModal.open && state.textModal.id === id) {
          state.textModal.pinned = pinned;
          setModalPinButton(els.textModalPinBtn, pinned);
        }
        if (state.lightbox.open && state.lightbox.id === id) {
          state.lightbox.pinned = pinned;
          setModalPinButton(els.lightboxPinBtn, pinned);
        }
        break;
      }

      case "copyImageResult": {
        if (msg.ok) {
          showToast("已复制图片到剪贴板 / Image copied", {
            variant: "success",
            duration: 2400,
          });
        } else {
          showToast(msg.error || "复制图片失败 / Failed to copy image", {
            variant: "error",
            duration: 4200,
          });
        }
        break;
      }

      case "fillResult": {
        if (msg.ok) {
          const cmd = typeof msg.command === "string" ? msg.command : "";
          const snippet = cmd.length > 48 ? cmd.slice(0, 48) + "…" : cmd;
          showToast(snippet ? `已填入终端: ${snippet}` : "已填入终端 / Filled to terminal", {
            variant: "success",
            duration: 2800,
          });
        } else if (msg.code === "multiline" && msg.id) {
          const targetId = msg.id;
          showToast(msg.error || "多行内容不支持直接整段填入终端", {
            variant: "warning",
            duration: 6000,
            actionLabel: "填入首行 1st Line",
            onAction: () => {
              postToWorker({ type: "fillText", id: targetId, firstLineOnly: true });
            },
          });
        } else {
          showToast(msg.error || "填入终端失败 / Failed to fill terminal", {
            variant: "error",
            duration: 4500,
          });
        }
        break;
      }

      case "cleared": {
        closeTextModal();
        closeImageLightbox();
        closeClearModal();
        hideErrorBanner();
        state.imageCache.clear();
        state.thumbQueue.length = 0;
        state.thumbInFlight.clear();
        state.query = "";
        els.searchInput.value = "";
        els.searchClearBtn.classList.add("hidden");
        state.filter = state.config.defaultFilter;
        syncTabsUI();
        showToast("已清空粘贴历史 / Paste history cleared", {
          variant: "success",
          duration: 2800,
        });
        break;
      }

      case "error": {
        state.loading = false;
        state.loadingMore = false;
        state.listRequestInFlight = false;
        updateEmptyAndLoadingUI();
        updateLoadMoreUI();
        const message = typeof msg.message === "string" ? msg.message : "Worker error";
        showErrorBanner(message);
        showToast(message, { variant: "error", duration: 5000 });
        break;
      }

      default:
        break;
    }
  }

  // Bind UI events
  for (const tab of els.filterTabs) {
    tab.addEventListener("click", () => {
      const nextFilter = tab.dataset.filter;
      if (!nextFilter || nextFilter === state.filter) return;
      state.filter = nextFilter;
      syncTabsUI();
      els.listContainer.scrollTop = 0;
      requestList({ append: false });
    });
  }

  function triggerSearch(immediate = false) {
    const val = els.searchInput.value;
    els.searchClearBtn.classList.toggle("hidden", val.length === 0);
    if (state.searchDebounceTimer) {
      clearTimeout(state.searchDebounceTimer);
      state.searchDebounceTimer = null;
    }
    const run = () => {
      const trimmed = els.searchInput.value.trim();
      if (trimmed === state.query && !immediate) return;
      state.query = trimmed;
      els.listContainer.scrollTop = 0;
      requestList({ append: false });
    };
    if (immediate) run();
    else state.searchDebounceTimer = setTimeout(run, 180);
  }

  els.searchInput.addEventListener("input", () => triggerSearch(false));
  els.searchInput.addEventListener("keydown", (e) => {
    if (e.key === "Enter") {
      e.preventDefault();
      triggerSearch(true);
    } else if (e.key === "Escape" && els.searchInput.value) {
      e.stopPropagation();
      els.searchInput.value = "";
      triggerSearch(true);
    }
  });

  els.searchClearBtn.addEventListener("click", () => {
    els.searchInput.value = "";
    triggerSearch(true);
    els.searchInput.focus();
  });

  els.refreshBtn.addEventListener("click", () => {
    hideErrorBanner();
    requestList({ append: false });
  });

  els.clearBtn.addEventListener("click", () => {
    openClearModal();
  });

  els.clearModalClose.addEventListener("click", closeClearModal);
  els.clearCancelBtn.addEventListener("click", closeClearModal);
  els.clearConfirmBtn.addEventListener("click", () => {
    closeClearModal();
    postToWorker({ type: "clear" });
  });

  els.loadMoreBtn.addEventListener("click", () => {
    requestList({ append: true });
  });

  els.errorBannerClose.addEventListener("click", hideErrorBanner);

  // Text Modal events
  els.textModalClose.addEventListener("click", closeTextModal);
  els.textModalFillBtn.addEventListener("click", () => {
    if (!state.textModal.id) return;
    postToWorker({ type: "fillText", id: state.textModal.id });
  });
  els.textModalFillFirstLineBtn.addEventListener("click", () => {
    if (!state.textModal.id) return;
    postToWorker({ type: "fillText", id: state.textModal.id, firstLineOnly: true });
  });
  els.textModalCopyBtn.addEventListener("click", async () => {
    if (typeof state.textModal.text !== "string") return;
    const ok = await copyTextToClipboard(state.textModal.text);
    showToast(ok ? "已复制到剪贴板 / Copied" : "复制失败 / Copy failed", {
      variant: ok ? "success" : "error",
      duration: 2200,
    });
  });
  els.textModalPinBtn.addEventListener("click", () => {
    if (!state.textModal.id) return;
    postToWorker({ type: "togglePin", id: state.textModal.id });
  });

  // Image Lightbox events
  els.lightboxClose.addEventListener("click", closeImageLightbox);
  els.lightboxImg.addEventListener("click", () => {
    setLightboxZoom(!state.lightbox.zoomed);
  });
  els.lightboxZoomBtn.addEventListener("click", () => {
    setLightboxZoom(!state.lightbox.zoomed);
  });
  els.lightboxCopyBtn.addEventListener("click", () => {
    if (!state.lightbox.id) return;
    postToWorker({ type: "copyImage", id: state.lightbox.id });
  });
  els.lightboxFillPathBtn.addEventListener("click", () => {
    if (!state.lightbox.id) return;
    postToWorker({ type: "fillImagePath", id: state.lightbox.id });
  });
  els.lightboxPinBtn.addEventListener("click", () => {
    if (!state.lightbox.id) return;
    postToWorker({ type: "togglePin", id: state.lightbox.id });
  });

  // Backdrop click closes modals
  document.querySelectorAll("[data-close-modal]").forEach((backdrop) => {
    backdrop.addEventListener("click", () => {
      const target = backdrop.getAttribute("data-close-modal");
      if (target === "textModal") closeTextModal();
      else if (target === "imageLightbox") closeImageLightbox();
      else if (target === "clearModal") closeClearModal();
    });
  });

  // Toast events
  els.toastClose.addEventListener("click", hideToast);
  els.toastAction.addEventListener("click", () => {
    const fn = state.toastActionHandler;
    hideToast();
    if (typeof fn === "function") fn();
  });

  // Global keyboard shortcuts
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape") {
      if (!els.clearModal.classList.contains("hidden")) {
        closeClearModal();
      } else if (state.lightbox.open) {
        closeImageLightbox();
      } else if (state.textModal.open) {
        closeTextModal();
      }
      return;
    }

    const modalOpen =
      state.textModal.open || state.lightbox.open || !els.clearModal.classList.contains("hidden");
    if (!modalOpen && (e.key === "/" || ((e.metaKey || e.ctrlKey) && (e.key === "k" || e.key === "f")))) {
      if (document.activeElement !== els.searchInput) {
        e.preventDefault();
        els.searchInput.focus();
        els.searchInput.select();
      }
    }
  });

  // Bootstrap bridge
  if (bridge && typeof bridge.onMessage === "function") {
    bridge.onMessage(handleWorkerMessage);
    postToWorker({ type: "init" });
  } else {
    state.loading = false;
    updateEmptyAndLoadingUI();
    showErrorBanner("未检测到 MuseTerm WebView 桥接 (window.museterm)。请在 MuseTerm 侧边栏中打开此插件。");
  }
})();
