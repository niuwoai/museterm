import type {
  CachedImagePayload,
  FilterMode,
  PasteHistorySummary,
  PasteHistoryViewItem,
  PluginConfig,
} from "./types.ts"

const VALID_FILTERS: ReadonlySet<FilterMode> = new Set(["all", "text", "image", "pinned"])

export function parseConfig(preferences: Record<string, string | number | boolean> | undefined): PluginConfig {
  const prefs = preferences ?? {}

  const rawFilter = String(prefs["default-filter"] ?? "all").trim() as FilterMode
  const defaultFilter: FilterMode = VALID_FILTERS.has(rawFilter) ? rawFilter : "all"

  const rawPageSize = Number(prefs["page-size"] ?? 50)
  const pageSize =
    Number.isFinite(rawPageSize) && rawPageSize >= 10 && rawPageSize <= 200
      ? Math.floor(rawPageSize)
      : 50

  const rawRefresh = Number(prefs["auto-refresh-seconds"] ?? 3)
  const autoRefreshSeconds =
    Number.isFinite(rawRefresh) && rawRefresh >= 0 && rawRefresh <= 60
      ? Math.floor(rawRefresh)
      : 3

  return { defaultFilter, pageSize, autoRefreshSeconds }
}

export function utf8ByteLength(text: string): number {
  return Buffer.byteLength(text, "utf8")
}

export function normalizeFilter(value: unknown, fallback: FilterMode = "all"): FilterMode {
  if (typeof value === "string" && VALID_FILTERS.has(value as FilterMode)) {
    return value as FilterMode
  }
  return fallback
}

export function toViewItem(item: PasteHistorySummary, pinnedSet: ReadonlySet<string>): PasteHistoryViewItem {
  if (item.kind === "text") {
    const preview = item.preview ?? ""
    const previewComplete = !item.truncated && utf8ByteLength(preview) >= item.byteCount
    const multilinePreview = /[\r\n]/.test(preview)
    return {
      id: item.id,
      kind: "text",
      timestamp: item.timestamp,
      byteCount: item.byteCount,
      pinned: pinnedSet.has(item.id),
      preview,
      truncated: Boolean(item.truncated),
      previewComplete,
      multilinePreview,
    }
  }
  return {
    id: item.id,
    kind: "image",
    timestamp: item.timestamp,
    byteCount: item.byteCount,
    pinned: pinnedSet.has(item.id),
    imageFilename: item.imageFilename ?? "",
    width: item.width,
    height: item.height,
  }
}

export function matchesSummaryQuery(item: PasteHistorySummary, lowerQuery: string): boolean {
  if (!lowerQuery) return true
  if (item.kind === "text") {
    return (item.preview ?? "").toLowerCase().includes(lowerQuery)
  }
  const filename = (item.imageFilename ?? "").toLowerCase()
  if (filename.includes(lowerQuery)) return true
  if (item.width && item.height) {
    const dims = `${item.width}x${item.height}`
    if (dims.includes(lowerQuery)) return true
  }
  if (lowerQuery === "png" || lowerQuery === "image" || lowerQuery === "图片") {
    return true
  }
  return false
}

export type FillPreparationResult =
  | { ok: true; command: string }
  | { ok: false; code: "empty" | "multiline"; error: string }

/**
 * Validates and prepares text for `host.terminal.fill`, which strictly requires
 * a non-empty single-line string without CR/LF.
 */
export function prepareFillCommand(
  rawText: string,
  options: { firstLineOnly?: boolean } = {}
): FillPreparationResult {
  const trimmed = rawText.trim()
  if (!trimmed) {
    return { ok: false, code: "empty", error: "内容为空，无法填入终端" }
  }
  if (!/[\r\n]/.test(trimmed)) {
    return { ok: true, command: trimmed }
  }
  if (options.firstLineOnly) {
    const firstNonEmpty = trimmed
      .split(/\r?\n/)
      .map((line) => line.trim())
      .find((line) => line.length > 0)
    if (!firstNonEmpty) {
      return { ok: false, code: "empty", error: "内容为空，无法填入终端" }
    }
    return { ok: true, command: firstNonEmpty }
  }
  return {
    ok: false,
    code: "multiline",
    error: "多行内容不支持直接整段填入终端，可复制全文或选择单行填入",
  }
}

/**
 * POSIX-safe single-quoted shell path for filling an image file path into the terminal.
 */
export function shellQuotePath(filePath: string): string | null {
  const trimmed = filePath.trim()
  if (!trimmed || /[\r\n\0]/.test(trimmed)) return null
  if (/^[A-Za-z0-9_./:@%+=,-]+$/.test(trimmed)) {
    return trimmed
  }
  return `'${trimmed.replaceAll("'", "'\\''")}'`
}

export function sanitizePinnedIds(raw: unknown, maxCount = 200): string[] {
  if (!Array.isArray(raw)) return []
  const seen = new Set<string>()
  const result: string[] = []
  for (const item of raw) {
    if (typeof item !== "string") continue
    const id = item.trim()
    if (!id || seen.has(id)) continue
    seen.add(id)
    result.push(id)
    if (result.length >= maxCount) break
  }
  return result
}

export class BoundedImageCache {
  private readonly maxEntries: number
  private readonly maxBytes: number
  private readonly entries = new Map<string, { payload: CachedImagePayload; size: number }>()
  private totalBytes = 0

  constructor(maxEntries = 24, maxBytes = 16 * 1024 * 1024) {
    this.maxEntries = Math.max(1, maxEntries)
    this.maxBytes = Math.max(1024, maxBytes)
  }

  get(id: string): CachedImagePayload | undefined {
    const hit = this.entries.get(id)
    if (!hit) return undefined
    // Refresh recency
    this.entries.delete(id)
    this.entries.set(id, hit)
    return hit.payload
  }

  set(id: string, payload: CachedImagePayload): void {
    const size = payload.dataUrl ? payload.dataUrl.length : 256
    if (size > this.maxBytes) return

    const existing = this.entries.get(id)
    if (existing) {
      this.totalBytes -= existing.size
      this.entries.delete(id)
    }

    while (
      this.entries.size >= this.maxEntries ||
      (this.entries.size > 0 && this.totalBytes + size > this.maxBytes)
    ) {
      const oldestKey = this.entries.keys().next().value
      if (oldestKey === undefined) break
      const oldest = this.entries.get(oldestKey)
      this.entries.delete(oldestKey)
      if (oldest) this.totalBytes -= oldest.size
    }

    this.entries.set(id, { payload, size })
    this.totalBytes += size
  }

  clear(): void {
    this.entries.clear()
    this.totalBytes = 0
  }

  get size(): number {
    return this.entries.size
  }

  get bytes(): number {
    return this.totalBytes
  }
}
