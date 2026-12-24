export type PasteHistoryKind = "text" | "image"

export type FilterMode = "all" | "text" | "image" | "pinned"

export interface PasteHistoryTextSummary {
  id: string
  kind: "text"
  timestamp: number
  byteCount: number
  preview: string
  truncated: boolean
}

export interface PasteHistoryImageSummary {
  id: string
  kind: "image"
  timestamp: number
  byteCount: number
  imageFilename: string
  width?: number
  height?: number
}

export type PasteHistorySummary = PasteHistoryTextSummary | PasteHistoryImageSummary

export interface PasteHistoryPage {
  items: PasteHistorySummary[]
  total: number
  offset: number
  limit: number
  hasMore: boolean
}

export type PasteHistoryTextResult =
  | {
      found: false
      text: null
    }
  | {
      found: true
      id: string
      text: string
      byteCount: number
      truncated: boolean
      timestamp: number
    }

export type PasteHistoryImageResult =
  | {
      found: false
      path: null
    }
  | {
      found: true
      id: string
      filename: string
      path: string
      mimeType: string
      byteCount: number
      timestamp: number
      width?: number
      height?: number
    }

export type PasteHistoryCopyImageResult =
  | {
      ok: false
      found: boolean
    }
  | {
      ok: true
      found: true
      id: string
      byteCount: number
    }

export interface SidecarHostAPI {
  preferences: Record<string, string | number | boolean>
  terminal: {
    fill(command: string): Promise<{ ok: boolean }>
  }
  storage: {
    get<T = unknown>(key: string): Promise<T | null>
    set(key: string, value: unknown): Promise<void>
    delete(key: string): Promise<void>
  }
  pasteHistory: {
    list(options?: {
      offset?: number
      limit?: number
      kind?: PasteHistoryKind
    }): Promise<PasteHistoryPage>
    getText(id: string): Promise<PasteHistoryTextResult>
    getImage(id: string): Promise<PasteHistoryImageResult>
    copyImage(id: string): Promise<PasteHistoryCopyImageResult>
    clear(): Promise<void>
  }
  ui: {
    setStatus(status: string | null): void
    postWebMessage(payload: unknown): void
  }
}

export interface SidecarController {
  onInit?(): Promise<void> | void
  onWebMessage?(payload: unknown): Promise<void> | void
  onCancel?(): Promise<void> | void
  onDispose?(): Promise<void> | void
}

export interface PasteHistoryViewItem {
  id: string
  kind: PasteHistoryKind
  timestamp: number
  byteCount: number
  pinned: boolean
  preview?: string
  truncated?: boolean
  previewComplete?: boolean
  multilinePreview?: boolean
  imageFilename?: string
  width?: number
  height?: number
}

export interface PasteHistoryCounts {
  all: number
  text: number
  image: number
  pinned: number
}

export interface PluginConfig {
  defaultFilter: FilterMode
  pageSize: number
  autoRefreshSeconds: number
}

export type WebToWorkerMessage =
  | { type: "init" }
  | {
      type: "list"
      filter?: FilterMode
      query?: string
      offset?: number
      limit?: number
      append?: boolean
    }
  | { type: "checkUpdates" }
  | { type: "getText"; id: string; requestId?: string }
  | { type: "getImage"; id: string; requestId?: string }
  | { type: "togglePin"; id: string }
  | { type: "fillText"; id?: string; text?: string; firstLineOnly?: boolean }
  | { type: "fillImagePath"; id: string }
  | { type: "copyImage"; id: string }
  | { type: "clear" }

export interface CachedImagePayload {
  id: string
  filename: string
  path: string
  mimeType: string
  byteCount: number
  timestamp: number
  width?: number
  height?: number
  dataUrl: string | null
  error?: string
}
