import { readFile } from "node:fs/promises"

import {
  BoundedImageCache,
  matchesSummaryQuery,
  normalizeFilter,
  parseConfig,
  prepareFillCommand,
  sanitizePinnedIds,
  shellQuotePath,
  toViewItem,
  utf8ByteLength,
} from "./helpers.ts"
import type {
  CachedImagePayload,
  FilterMode,
  PasteHistoryCounts,
  PasteHistoryKind,
  PasteHistorySummary,
  SidecarController,
  SidecarHostAPI,
  WebToWorkerMessage,
} from "./types.ts"

const PINNED_STORAGE_KEY = "pinned_ids_v1"
const MAX_SCAN_ITEMS = 500
const SCAN_PAGE_SIZE = 200
const MAX_DEEP_TEXT_SEARCH_LOOKUPS = 60
const MAX_TEXT_CACHE_ENTRIES = 100
const MAX_IMAGE_FILE_BYTES = 10 * 1024 * 1024

export interface PasteHistorySidecarOptions {
  readImageFile?: (filePath: string) => Promise<Uint8Array>
}

export async function createPasteHistorySidecar(
  host: SidecarHostAPI,
  options: PasteHistorySidecarOptions = {}
): Promise<SidecarController> {
  const readImageFile = options.readImageFile ?? (async (filePath: string) => readFile(filePath))
  const config = parseConfig(host.preferences)

  let initialized = false
  let initPromise: Promise<void> | null = null
  let pinnedIds: string[] = []
  let lastHeadSignature: string | null = null

  const imageCache = new BoundedImageCache(24, 16 * 1024 * 1024)
  const textCache = new Map<string, string>()

  function rememberText(id: string, text: string): void {
    if (textCache.has(id)) {
      textCache.delete(id)
    } else if (textCache.size >= MAX_TEXT_CACHE_ENTRIES) {
      const oldest = textCache.keys().next().value
      if (oldest !== undefined) textCache.delete(oldest)
    }
    textCache.set(id, text)
  }

  async function ensureInitialized(): Promise<void> {
    if (initialized) return
    if (!initPromise) {
      initPromise = (async () => {
        try {
          const saved = await host.storage.get<unknown>(PINNED_STORAGE_KEY)
          pinnedIds = sanitizePinnedIds(saved)
        } catch {
          pinnedIds = []
        }
        initialized = true
      })()
    }
    await initPromise
  }

  async function savePinnedIds(): Promise<void> {
    try {
      await host.storage.set(PINNED_STORAGE_KEY, pinnedIds)
    } catch {
      // Ignore transient storage write errors so UI remains responsive
    }
  }

  async function scanAllSummaries(kind?: PasteHistoryKind): Promise<{
    items: PasteHistorySummary[]
    total: number
  }> {
    const collected: PasteHistorySummary[] = []
    let offset = 0
    let total = 0

    while (collected.length < MAX_SCAN_ITEMS) {
      const page = await host.pasteHistory.list({
        offset,
        limit: Math.min(SCAN_PAGE_SIZE, MAX_SCAN_ITEMS - collected.length),
        ...(kind ? { kind } : {}),
      })
      total = page.total
      if (!page.items.length) break
      collected.push(...page.items)
      if (!page.hasMore) break
      offset += page.items.length
    }

    return { items: collected, total }
  }

  async function pruneStalePinsAgainst(allItems: readonly PasteHistorySummary[]): Promise<void> {
    if (pinnedIds.length === 0) return
    const validIds = new Set(allItems.map((item) => item.id))
    const pruned = pinnedIds.filter((id) => validIds.has(id))
    if (pruned.length !== pinnedIds.length) {
      pinnedIds = pruned
      await savePinnedIds()
    }
  }

  function computeHeadSignature(total: number, first?: PasteHistorySummary): string {
    return `${total}:${first?.id ?? ""}:${first?.timestamp ?? 0}`
  }

  async function fetchCounts(known?: {
    all?: number
    text?: number
    image?: number
  }): Promise<PasteHistoryCounts> {
    let all = known?.all
    let text = known?.text
    let image = known?.image

    if (all === undefined) {
      const allPage = await host.pasteHistory.list({ offset: 0, limit: 1 })
      all = allPage.total
      lastHeadSignature = computeHeadSignature(allPage.total, allPage.items[0])
    }
    if (all === 0) {
      if (pinnedIds.length > 0) {
        pinnedIds = []
        await savePinnedIds()
      }
      return { all: 0, text: 0, image: 0, pinned: 0 }
    }
    if (text === undefined && image === undefined) {
      const textPage = await host.pasteHistory.list({ offset: 0, limit: 1, kind: "text" })
      text = textPage.total
      image = Math.max(0, all - text)
    } else if (text === undefined && image !== undefined) {
      text = Math.max(0, all - image)
    } else if (image === undefined && text !== undefined) {
      image = Math.max(0, all - text)
    }

    return {
      all,
      text: text ?? 0,
      image: image ?? 0,
      pinned: pinnedIds.length,
    }
  }

  async function handleList(params: {
    filter?: FilterMode
    query?: string
    offset?: number
    limit?: number
    append?: boolean
  }): Promise<void> {
    const filter = normalizeFilter(params.filter, config.defaultFilter)
    const query = typeof params.query === "string" ? params.query.trim() : ""
    const offset =
      typeof params.offset === "number" && Number.isFinite(params.offset) && params.offset >= 0
        ? Math.floor(params.offset)
        : 0
    const limit =
      typeof params.limit === "number" && Number.isFinite(params.limit) && params.limit >= 1
        ? Math.min(200, Math.floor(params.limit))
        : config.pageSize
    const append = Boolean(params.append)

    if (!query && filter !== "pinned") {
      const kind: PasteHistoryKind | undefined =
        filter === "text" ? "text" : filter === "image" ? "image" : undefined
      const page = await host.pasteHistory.list({
        offset,
        limit,
        ...(kind ? { kind } : {}),
      })
      if (!kind && offset === 0) {
        lastHeadSignature = computeHeadSignature(page.total, page.items[0])
      }
      const counts = await fetchCounts(
        kind === "text"
          ? { text: page.total }
          : kind === "image"
            ? { image: page.total }
            : { all: page.total }
      )
      const pinnedSet = new Set(pinnedIds)
      host.ui.postWebMessage({
        type: "list",
        filter,
        query,
        append,
        items: page.items.map((item) => toViewItem(item, pinnedSet)),
        total: page.total,
        offset: page.offset,
        limit: page.limit,
        hasMore: page.hasMore,
        counts,
      })
      return
    }

    // Filtered scan for search queries or pinned view
    const scanKind: PasteHistoryKind | undefined =
      filter === "text" ? "text" : filter === "image" ? "image" : undefined
    const scanned = await scanAllSummaries(scanKind)

    if (!scanKind) {
      lastHeadSignature = computeHeadSignature(scanned.total, scanned.items[0])
      await pruneStalePinsAgainst(scanned.items)
    }

    const pinnedSet = new Set(pinnedIds)
    const lowerQuery = query.toLowerCase()
    const matched: PasteHistorySummary[] = []
    let deepLookups = 0

    for (const item of scanned.items) {
      if (filter === "pinned" && !pinnedSet.has(item.id)) {
        continue
      }
      if (!lowerQuery) {
        matched.push(item)
        continue
      }
      if (matchesSummaryQuery(item, lowerQuery)) {
        matched.push(item)
        continue
      }
      // Deep full-text search for longer text entries whose preview didn't match
      if (
        item.kind === "text" &&
        item.byteCount > utf8ByteLength(item.preview ?? "") &&
        deepLookups < MAX_DEEP_TEXT_SEARCH_LOOKUPS
      ) {
        let fullText = textCache.get(item.id)
        if (fullText === undefined) {
          deepLookups += 1
          const res = await host.pasteHistory.getText(item.id)
          if (res.found) {
            fullText = res.text
            rememberText(item.id, fullText)
          }
        }
        if (fullText && fullText.toLowerCase().includes(lowerQuery)) {
          matched.push(item)
        }
      }
    }

    let counts: PasteHistoryCounts
    if (!scanKind) {
      let textCount = 0
      let imageCount = 0
      for (const item of scanned.items) {
        if (item.kind === "text") textCount += 1
        else imageCount += 1
      }
      counts = {
        all: scanned.total,
        text: textCount,
        image: imageCount,
        pinned: pinnedIds.length,
      }
    } else {
      counts = await fetchCounts(
        scanKind === "text" ? { text: scanned.total } : { image: scanned.total }
      )
    }

    const slice = matched.slice(offset, offset + limit)
    host.ui.postWebMessage({
      type: "list",
      filter,
      query,
      append,
      items: slice.map((item) => toViewItem(item, pinnedSet)),
      total: matched.length,
      offset,
      limit,
      hasMore: offset + slice.length < matched.length,
      counts,
    })
  }

  async function handleCheckUpdates(): Promise<void> {
    const page = await host.pasteHistory.list({ offset: 0, limit: 1 })
    const signature = computeHeadSignature(page.total, page.items[0])
    if (lastHeadSignature !== null && signature !== lastHeadSignature) {
      lastHeadSignature = signature
      host.ui.postWebMessage({
        type: "changed",
        total: page.total,
        latestId: page.items[0]?.id ?? null,
      })
    } else if (lastHeadSignature === null) {
      lastHeadSignature = signature
    }
  }

  async function handleGetText(id: string, requestId?: string): Promise<void> {
    const trimmed = id.trim()
    if (!trimmed) {
      host.ui.postWebMessage({
        type: "textDetail",
        requestId,
        id: trimmed,
        found: false,
        text: null,
      })
      return
    }
    const result = await host.pasteHistory.getText(trimmed)
    if (!result.found) {
      host.ui.postWebMessage({
        type: "textDetail",
        requestId,
        id: trimmed,
        found: false,
        text: null,
      })
      return
    }
    rememberText(result.id, result.text)
    host.ui.postWebMessage({
      type: "textDetail",
      requestId,
      id: result.id,
      found: true,
      text: result.text,
      byteCount: result.byteCount,
      truncated: result.truncated,
      timestamp: result.timestamp,
    })
  }

  async function loadImagePayload(id: string): Promise<CachedImagePayload | null> {
    const cached = imageCache.get(id)
    if (cached) return cached

    const result = await host.pasteHistory.getImage(id)
    if (!result.found || !result.path) {
      return null
    }

    let dataUrl: string | null = null
    let error: string | undefined
    try {
      const bytes = await readImageFile(result.path)
      if (bytes.byteLength > MAX_IMAGE_FILE_BYTES) {
        error = "图片文件过大，无法在侧边栏内联预览"
      } else {
        const mime = result.mimeType || "image/png"
        dataUrl = `data:${mime};base64,${Buffer.from(bytes).toString("base64")}`
      }
    } catch (err) {
      error = err instanceof Error ? err.message : String(err)
    }

    const payload: CachedImagePayload = {
      id: result.id,
      filename: result.filename,
      path: result.path,
      mimeType: result.mimeType || "image/png",
      byteCount: result.byteCount,
      timestamp: result.timestamp,
      width: result.width,
      height: result.height,
      dataUrl,
      ...(error ? { error } : {}),
    }
    if (dataUrl) {
      imageCache.set(id, payload)
    }
    return payload
  }

  async function handleGetImage(id: string, requestId?: string): Promise<void> {
    const trimmed = id.trim()
    if (!trimmed) {
      host.ui.postWebMessage({ type: "imageData", requestId, id: trimmed, found: false })
      return
    }
    const payload = await loadImagePayload(trimmed)
    if (!payload) {
      host.ui.postWebMessage({ type: "imageData", requestId, id: trimmed, found: false })
      return
    }
    host.ui.postWebMessage({
      type: "imageData",
      requestId,
      found: true,
      ...payload,
    })
  }

  async function handleTogglePin(id: string): Promise<void> {
    const trimmed = id.trim()
    if (!trimmed) return
    const index = pinnedIds.indexOf(trimmed)
    let pinned: boolean
    if (index >= 0) {
      pinnedIds.splice(index, 1)
      pinned = false
    } else {
      pinnedIds.unshift(trimmed)
      if (pinnedIds.length > 200) {
        pinnedIds = pinnedIds.slice(0, 200)
      }
      pinned = true
    }
    await savePinnedIds()
    host.ui.postWebMessage({
      type: "pinUpdated",
      id: trimmed,
      pinned,
      pinnedCount: pinnedIds.length,
    })
  }

  async function handleFillText(params: {
    id?: string
    text?: string
    firstLineOnly?: boolean
  }): Promise<void> {
    const id = typeof params.id === "string" ? params.id.trim() : ""
    let rawText = typeof params.text === "string" ? params.text : undefined

    if (rawText === undefined && id) {
      rawText = textCache.get(id)
      if (rawText === undefined) {
        const res = await host.pasteHistory.getText(id)
        if (!res.found) {
          host.ui.postWebMessage({
            type: "fillResult",
            ok: false,
            id,
            code: "not_found",
            error: "该粘贴记录已不存在",
          })
          return
        }
        rawText = res.text
        rememberText(res.id, rawText)
      }
    }

    const prepared = prepareFillCommand(rawText ?? "", {
      firstLineOnly: Boolean(params.firstLineOnly),
    })
    if (!prepared.ok) {
      host.ui.postWebMessage({
        type: "fillResult",
        ok: false,
        id,
        code: prepared.code,
        error: prepared.error,
      })
      return
    }

    try {
      await host.terminal.fill(prepared.command)
      host.ui.postWebMessage({
        type: "fillResult",
        ok: true,
        id,
        command: prepared.command,
      })
    } catch (err) {
      host.ui.postWebMessage({
        type: "fillResult",
        ok: false,
        id,
        code: "host_error",
        error: err instanceof Error ? err.message : String(err),
      })
    }
  }

  async function handleFillImagePath(id: string): Promise<void> {
    const trimmed = id.trim()
    if (!trimmed) return

    let path = imageCache.get(trimmed)?.path
    if (!path) {
      const res = await host.pasteHistory.getImage(trimmed)
      if (!res.found || !res.path) {
        host.ui.postWebMessage({
          type: "fillResult",
          ok: false,
          id: trimmed,
          code: "not_found",
          error: "该图片记录已不存在",
        })
        return
      }
      path = res.path
    }

    const quoted = shellQuotePath(path)
    if (!quoted) {
      host.ui.postWebMessage({
        type: "fillResult",
        ok: false,
        id: trimmed,
        code: "invalid_path",
        error: "图片路径包含非法字符，无法填入终端",
      })
      return
    }

    try {
      await host.terminal.fill(quoted)
      host.ui.postWebMessage({
        type: "fillResult",
        ok: true,
        id: trimmed,
        command: quoted,
      })
    } catch (err) {
      host.ui.postWebMessage({
        type: "fillResult",
        ok: false,
        id: trimmed,
        code: "host_error",
        error: err instanceof Error ? err.message : String(err),
      })
    }
  }

  async function handleCopyImage(id: string): Promise<void> {
    const trimmed = id.trim()
    if (!trimmed) return

    if (typeof host.pasteHistory.copyImage !== "function") {
      host.ui.postWebMessage({
        type: "copyImageResult",
        ok: false,
        id: trimmed,
        code: "unsupported",
        error: "当前版本宿主暂不支持直接复制图片，请更新 MuseTerm",
      })
      return
    }

    try {
      const res = await host.pasteHistory.copyImage(trimmed)
      if (!res.ok) {
        host.ui.postWebMessage({
          type: "copyImageResult",
          ok: false,
          id: trimmed,
          code: res.found ? "copy_failed" : "not_found",
          error: res.found ? "写入系统剪贴板失败" : "该图片记录已不存在",
        })
        return
      }
      host.ui.postWebMessage({
        type: "copyImageResult",
        ok: true,
        id: res.id,
        byteCount: res.byteCount,
      })
    } catch (err) {
      host.ui.postWebMessage({
        type: "copyImageResult",
        ok: false,
        id: trimmed,
        code: "host_error",
        error: err instanceof Error ? err.message : String(err),
      })
    }
  }

  async function handleClear(): Promise<void> {
    await host.pasteHistory.clear()
    imageCache.clear()
    textCache.clear()
    pinnedIds = []
    lastHeadSignature = computeHeadSignature(0)
    await savePinnedIds()

    host.ui.postWebMessage({ type: "cleared" })
    host.ui.postWebMessage({
      type: "list",
      filter: config.defaultFilter,
      query: "",
      append: false,
      items: [],
      total: 0,
      offset: 0,
      limit: config.pageSize,
      hasMore: false,
      counts: { all: 0, text: 0, image: 0, pinned: 0 },
    })
  }

  return {
    async onInit() {
      await ensureInitialized()
    },

    async onWebMessage(payload: unknown) {
      await ensureInitialized()
      const msg = (payload && typeof payload === "object" ? payload : {}) as Partial<WebToWorkerMessage>
      try {
        switch (msg.type) {
          case "init":
            host.ui.postWebMessage({ type: "config", config })
            await handleList({ filter: config.defaultFilter, query: "", offset: 0, limit: config.pageSize })
            break
          case "list":
            await handleList({
              filter: msg.filter,
              query: msg.query,
              offset: msg.offset,
              limit: msg.limit,
              append: msg.append,
            })
            break
          case "checkUpdates":
            await handleCheckUpdates()
            break
          case "getText":
            await handleGetText(typeof msg.id === "string" ? msg.id : "", msg.requestId)
            break
          case "getImage":
            await handleGetImage(typeof msg.id === "string" ? msg.id : "", msg.requestId)
            break
          case "togglePin":
            await handleTogglePin(typeof msg.id === "string" ? msg.id : "")
            break
          case "fillText":
            await handleFillText({
              id: msg.id,
              text: msg.text,
              firstLineOnly: msg.firstLineOnly,
            })
            break
          case "fillImagePath":
            await handleFillImagePath(typeof msg.id === "string" ? msg.id : "")
            break
          case "copyImage":
            await handleCopyImage(typeof msg.id === "string" ? msg.id : "")
            break
          case "clear":
            await handleClear()
            break
          default:
            break
        }
      } catch (err) {
        host.ui.postWebMessage({
          type: "error",
          message: err instanceof Error ? err.message : String(err),
        })
      }
    },

    onDispose() {
      imageCache.clear()
      textCache.clear()
    },
  }
}

export default createPasteHistorySidecar
