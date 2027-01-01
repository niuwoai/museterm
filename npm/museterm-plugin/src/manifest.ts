import { readFileSync } from "node:fs"

import { Ajv2020, type ErrorObject, type ValidateFunction } from "ajv/dist/2020.js"

/** Permissions a plugin may declare. There is no network, keychain, or raw-secret permission. */
export const pluginPermissions = [
  "palette",
  "terminal.fill",
  "ai.suggest",
  "recording.observe",
  "agent.screen.read",
  "agent.auto_respond",
  "agent.key_remap",
  "attention.hook",
  "sidecar.panel",
  "ai.chat",
  "terminal.read_context",
  "terminal.tabs",
  "terminal.inspect",
  "playbook.draft",
  "storage",
] as const

export type PluginPermission = (typeof pluginPermissions)[number]

export type PluginRuntimePreference = "auto" | "bun" | "node"

export type PluginSidecarPanelKind = "chat" | "webview"

interface PluginSidecarPanelBase {
  id: string
  title: LocalizedText
  symbol?: string
  priority?: number
  minWidth?: number
  defaultWidth?: number
  maxWidth?: number
  /** Whether to show a dedicated icon entry in MuseTerm's right sidebar rail (defaults to true). */
  sidebarEntry?: boolean
}

export type PluginSidecarPanel =
  | (PluginSidecarPanelBase & {
      kind: "chat"
      export: string
      webEntry?: string
    })
  | (PluginSidecarPanelBase & {
      kind: "webview"
      /** Optional Worker export name. Omit for static local-HTML panels that do not start a Worker. */
      export?: string
      /** Relative path to a local HTML file inside the plugin directory. */
      webEntry: string
    })

export type SidecarLifecycleEventType =
  | "open"
  | "close"
  | "visibilityChange"
  | "focus"
  | "blur"

export interface SidecarLifecycleEvent {
  type: SidecarLifecycleEventType
  pluginId: string
  panelId: string
  isOpen: boolean
  isVisible: boolean
  isFocused: boolean
  visible: boolean
  focused: boolean
  reason: string
}

export interface SidecarWidthOptions {
  panelId?: string
  width?: number
  minWidth?: number
  defaultWidth?: number
  maxWidth?: number
}

export interface SidecarOpenOptions extends SidecarWidthOptions {}

export interface SidecarPanelState {
  ok: boolean
  pluginId: string
  panelId: string
  isOpen: boolean
  isVisible: boolean
  isFocused: boolean
  width: number
  minWidth: number
  defaultWidth: number
  maxWidth: number
  opened?: boolean
  blockedBySessionTunnel?: boolean
}

export interface SidecarChatAction {
  id: string
  label: string
  kind: "fill" | "playbook" | "custom"
  command?: string
  payload?: unknown
}

export interface SidecarTab {
  id: string
  runID?: string
  inputRevision?: string
  shortID: string
  title: string
  targetKind: "local" | "ssh"
  environment: string
  isSelected: boolean
}

export interface SidecarTerminalContext {
  tabID: string
  title: string
  targetKind: "local" | "ssh"
  environment: string
  workingDirectory: string | null
  shell: string | null
  screenTail: string
  recentCommands: Array<{ command: string; exitCode: number | null; outputTail: string }>
}

export interface SidecarHostAPI {
  preferences: Record<string, string | number | boolean>
  ai: {
    /** Available on MuseTerm 1.300.0 and later. */
    listModels?(provider: string): Promise<{ models: string[] }>
    listProviders(): Promise<{
      current: { provider: string; model: string }
      providers: Array<{ id: string; name: string; defaultModel: string; isLocal: boolean; configured: boolean }>
    }>
    streamChat(
      req: {
        messages: Array<{ role: "system" | "user" | "assistant"; content: string }>
        systemPrompt?: string
        provider?: string
        model?: string
      },
      onChunk?: (delta: string) => void
    ): Promise<{ text: string; provider: string; model: string }>
  }
  terminal: {
    listTabs(): Promise<{ tabs: SidecarTab[] }>
    focusTab(tabID: string): Promise<SidecarTab>
    newTab(): Promise<SidecarTab>
    getContext(tabID?: string): Promise<SidecarTerminalContext | null>
    fill(command: string, tabID?: string): Promise<{ ok: boolean }>
  }
  playbook: {
    submitDraft(draft: {
      title: string
      summary?: string
      steps: Array<{ title: string; command: string; notes?: string }>
    }): Promise<{ ok: boolean }>
  }
  storage: {
    get<T = unknown>(key: string): Promise<T | null>
    set(key: string, value: unknown): Promise<void>
    delete(key: string): Promise<void>
  }
  sidecar: {
    open(options?: SidecarOpenOptions): Promise<SidecarPanelState>
    close(options?: { panelId?: string }): Promise<{
      ok: boolean
      closed: boolean
      pluginId: string
      panelId: string
    }>
    setWidth(options: SidecarWidthOptions): Promise<SidecarPanelState>
    getState(options?: { panelId?: string }): Promise<SidecarPanelState>
  }
  ui: {
    postMessage(msg: {
      id?: string
      role: "assistant" | "system"
      text: string
      streaming?: boolean
      actions?: SidecarChatAction[]
    }): void
    appendDelta(messageId: string, delta: string): void
    finishMessage(messageId: string, actions?: SidecarChatAction[]): void
    setStatus(status: string | null): void
    postWebMessage(payload: unknown): void
  }
}

export interface SidecarController {
  onInit?(): Promise<void> | void
  onOpen?(event: SidecarLifecycleEvent): Promise<void> | void
  onClose?(event: SidecarLifecycleEvent): Promise<void> | void
  onVisibilityChange?(event: SidecarLifecycleEvent): Promise<void> | void
  onFocus?(event: SidecarLifecycleEvent): Promise<void> | void
  onBlur?(event: SidecarLifecycleEvent): Promise<void> | void
  onLifecycle?(event: SidecarLifecycleEvent): Promise<void> | void
  onMessage?(input: {
    text: string
    includeTerminalContext?: boolean
    provider?: string
    model?: string
  }): Promise<void> | void
  onAction?(input: { actionId: string; command?: string; payload?: unknown }): Promise<void> | void
  onWebMessage?(payload: unknown): Promise<void> | void
  onCancel?(): Promise<void> | void
  onDispose?(): Promise<void> | void
}

export type AgentScreenKind = "claude" | "codex" | "agy" | "willdeep"

export interface PluginScreenProvider {
  id: string
  kinds: readonly AgentScreenKind[]
  /** Extra executable names mapped to one of the declared kinds. Built-in names are reserved. */
  executables?: readonly string[]
  export: string
  /** The plugin's own classifier rules version, for logs and diagnostics. */
  ruleVersion?: number
  priority?: number
}

export interface PluginAutoRespondProvider {
  id: string
  kinds: readonly AgentScreenKind[]
  export: string
  priority?: number
}

export type PluginKeyRemapCondition = "always" | "clipboard_image"

export type PluginKeyRemap = {
  id: string
  kinds: readonly AgentScreenKind[]
  /** Control or Option chord, or `command+char:v` for clipboard images only. */
  from: string
  /** Optional boolean preference name in this manifest that toggles the remap. */
  preference?: string
  priority?: number
} & (
  | { to: string; when?: PluginKeyRemapCondition; galleryUploadPreview?: false }
  /** A preview is only meaningful for a clipboard image pasted via Ctrl+V. */
  | { to: "control+char:v"; when: "clipboard_image"; galleryUploadPreview?: boolean }
)

export type PluginAttentionChannel = "notification" | "pet"
export type PluginAttentionKind =
  | "approval"
  | "question"
  | "blocked"
  | "completed"
  | "failed"
  | "bell"
  | "commandCompleted"
  | "commandFailed"
  | "processExited"
export type PluginAttentionHookAction = "delay" | "suppress"
export type PluginAttentionHookCondition = "always" | "auto_respond_enabled"

export interface PluginAttentionHook {
  id: string
  channels?: readonly PluginAttentionChannel[]
  kinds?: readonly AgentScreenKind[]
  attentionKinds?: readonly PluginAttentionKind[]
  action?: PluginAttentionHookAction
  delayMs?: number
  export?: string
  when?: PluginAttentionHookCondition
  preference?: string
  priority?: number
}

export const manifestSchemaVersion = 1

/** Highest priority a plugin command may take. Built-in palette rows stay above it. */
export const maximumCommandPriority = 380

export interface LocalizedText {
  en: string
  "zh-Hans": string
}

export interface PluginCommand {
  id: string
  title: LocalizedText
  subtitle?: LocalizedText
  symbol?: string
  priority?: number
  export: string
}

export interface PluginPreferenceChoice {
  title: LocalizedText
  value: string
}

interface PluginPreferenceBase {
  name: string
  title: LocalizedText
  description?: LocalizedText
  required?: boolean
}

export type PluginPreference =
  | (PluginPreferenceBase & {
      type: "text"
      default?: string
    })
  | (PluginPreferenceBase & {
      type: "boolean"
      default?: boolean
    })
  | (PluginPreferenceBase & {
      type: "dropdown"
      data: readonly PluginPreferenceChoice[]
      default?: string
    })

/** The `museterm` field of a plugin package.json. */
export interface PluginManifest {
  schemaVersion: typeof manifestSchemaVersion
  engines: {
    museterm: string
  }
  runtime?: PluginRuntimePreference
  /** Relative path to the Worker entrypoint. Optional for Worker-free plugins such as static webview panels. */
  entry?: string
  displayName: LocalizedText
  description?: LocalizedText
  permissions: PluginPermission[]
  commands?: PluginCommand[]
  preferences?: PluginPreference[]
  ai?: {
    suggest: string
  }
  recording?: {
    onFinished: string
  }
  screenProviders?: readonly PluginScreenProvider[]
  autoRespondProviders?: readonly PluginAutoRespondProvider[]
  keyRemaps?: readonly PluginKeyRemap[]
  attentionHooks?: readonly PluginAttentionHook[]
  sidecarPanels?: readonly PluginSidecarPanel[]
}

export interface PluginPackage {
  name: string
  version: string
  museterm: PluginManifest
}

export interface ManifestIssue {
  path: string
  message: string
}

export interface CheckPluginPackageOptions {
  /** When set, `engines.museterm` must cover this application version. */
  appVersion?: string
}

interface ParsedVersion {
  major: number
  minor: number
  patch: number
  rc: number | null
}

const schema = JSON.parse(
  readFileSync(new URL("../schema/manifest.schema.json", import.meta.url), "utf8"),
) as object

const ajv = new Ajv2020({
  allErrors: true,
  strict: true,
})
const validateManifest = ajv.compile(schema) as ValidateFunction<PluginManifest>

const packageNamePattern = /^(?:@[a-z0-9][a-z0-9._-]*\/)?[a-z0-9][a-z0-9._-]*$/
const versionPattern = /^(\d+)\.(\d+)\.(\d+)(?:-rc(\d+))?$/
const lifecycleScripts = ["preinstall", "install", "postinstall", "prepare"]
const dependencyFields = ["dependencies", "devDependencies", "optionalDependencies"]
const remoteDependencyPattern = /^(?:file:|link:|git\+|git:|github:|gitlab:|bitbucket:)/
const reservedExecutables = new Set([
  "claude",
  "codex",
  "agy",
  "willdeep",
  "claude-code",
  "codex-cli",
  "agy-cli",
  "antigravity",
  "antigravity-cli",
  "willdeep-cli",
])

/**
 * Checks a package.json value against the manifest schema and the host rules
 * JSON Schema cannot express. An empty list means the package can be installed.
 * This does not read a plugin directory, start a process, or contact the app.
 */
export function checkPluginPackage(
  value: unknown,
  options: CheckPluginPackageOptions = {},
): ManifestIssue[] {
  if (!isRecord(value)) {
    return [{ path: "", message: "package.json 必须是对象" }]
  }

  const issues: ManifestIssue[] = []
  if (!isNonEmptyString(value.name) || !packageNamePattern.test(value.name)) {
    issues.push({ path: "/name", message: "包名必须是合法的 npm 包名" })
  }
  if (!isNonEmptyString(value.version)) {
    issues.push({ path: "/version", message: "必须有版本号" })
  }
  if (hasLifecycleScripts(value.scripts)) {
    issues.push({
      path: "/scripts",
      message: "不能带 preinstall、install、postinstall 或 prepare",
    })
  }
  issues.push(...dependencyIssues(value))

  const manifest: unknown = value.museterm
  if (!validateManifest(manifest)) {
    issues.push(...schemaIssues(validateManifest.errors))
    return issues
  }

  issues.push(...entryIssues(manifest))
  issues.push(...permissionIssues(manifest))
  issues.push(...duplicateIssues(manifest))
  issues.push(...dropdownDefaultIssues(manifest))
  issues.push(...screenProviderIssues(manifest))
  issues.push(...keyRemapIssues(manifest))
  issues.push(...attentionHookIssues(manifest))
  issues.push(...engineIssues(manifest, options.appVersion))
  return issues
}

/**
 * Returns the manifest when it passes every check, otherwise throws with every
 * issue. It does not connect to MuseTerm and does not register anything.
 */
export function definePlugin(manifest: PluginManifest): PluginManifest {
  const issues = checkPluginPackage({
    name: "@example/museterm-plugin",
    version: "0.0.0",
    museterm: manifest,
  }).filter((issue) => issue.path === "/museterm" || issue.path.startsWith("/museterm/"))
  if (issues.length > 0) {
    throw new Error(issues.map((issue) => `${issue.path} ${issue.message}`).join("\n"))
  }
  return manifest
}

/** The command palette identifier. A slash in the package name becomes `__`. */
export function pluginCommandID(packageName: string, commandID: string): string {
  return `plugin:${packageName.replaceAll("/", "__")}:${commandID}`
}

/** The schema shipped with this package. A future host reads the same file. */
export function pluginManifestSchema(): unknown {
  return schema
}

function entryIssues(manifest: PluginManifest): ManifestIssue[] {
  const issues: ManifestIssue[] = []
  const commands = manifest.commands ?? []
  const sidecars = manifest.sidecarPanels ?? []
  const attentionHooks = manifest.attentionHooks ?? []
  const hasWorkerSidecars = sidecars.some(
    (panel) => panel.kind === "chat" || (panel.export !== undefined && panel.export.trim().length > 0),
  )
  const hasWorkerAttentionHooks = attentionHooks.some(
    (hook) => hook.export !== undefined && hook.export.trim().length > 0,
  )
  const requiresWorkerEntry =
    commands.length > 0
    || hasWorkerSidecars
    || hasWorkerAttentionHooks
    || manifest.ai !== undefined
    || manifest.recording !== undefined
    || manifest.screenProviders !== undefined
    || manifest.autoRespondProviders !== undefined

  if (manifest.entry === undefined) {
    if (requiresWorkerEntry || (sidecars.length === 0 && attentionHooks.length === 0)) {
      issues.push({
        path: "/museterm/entry",
        message: "entry 必须是插件目录内的相对路径",
      })
    }
    return issues
  }

  const entry = manifest.entry.trim()
  if (entry.length === 0 || entry.length > 200 || entry.includes("..") || entry.startsWith("/")) {
    issues.push({
      path: "/museterm/entry",
      message: "entry 必须是插件目录内的相对路径",
    })
  }
  return issues
}

function permissionIssues(manifest: PluginManifest): ManifestIssue[] {
  const issues: ManifestIssue[] = []
  const granted = new Set(manifest.permissions)
  if (manifest.permissions.length === 0) {
    issues.push({ path: "/museterm/permissions", message: "至少声明一项权限" })
  }
  const commands = manifest.commands ?? []
  const sidecars = manifest.sidecarPanels ?? []
  const attentionHooks = manifest.attentionHooks ?? []
  if (commands.length === 0 && sidecars.length === 0 && attentionHooks.length === 0) {
    issues.push({
      path: "/museterm/commands",
      message: "命令数量必须在 1 到 24 之间（或声明 sidecarPanels / attentionHooks）",
    })
  }
  if (commands.length > 0 && !granted.has("palette")) {
    issues.push({
      path: "/museterm/permissions",
      message: "声明了命令就必须有 palette 权限",
    })
  }
  if (sidecars.length > 0 && !granted.has("sidecar.panel")) {
    issues.push({
      path: "/museterm/permissions",
      message: "声明了侧边面板就必须有 sidecar.panel 权限",
    })
  }
  for (const [index, panel] of sidecars.entries()) {
    if (panel.kind === "webview") {
      const webEntry = (panel.webEntry ?? "").trim()
      const lower = webEntry.toLowerCase()
      if (!webEntry || webEntry.length > 200 || webEntry.includes("..") || webEntry.startsWith("/") || (!lower.endsWith(".html") && !lower.endsWith(".htm"))) {
        issues.push({
          path: `/museterm/sidecarPanels/${index}/webEntry`,
          message: "webview 面板必须声明插件目录内的相对 .html 文件路径",
        })
      }
    }
    if (panel.minWidth !== undefined && panel.maxWidth !== undefined && panel.minWidth > panel.maxWidth) {
      issues.push({
        path: `/museterm/sidecarPanels/${index}/maxWidth`,
        message: "最大宽度不能小于最小宽度",
      })
    }
    if (panel.minWidth !== undefined && panel.defaultWidth !== undefined && panel.defaultWidth < panel.minWidth) {
      issues.push({
        path: `/museterm/sidecarPanels/${index}/defaultWidth`,
        message: "默认宽度不能小于最小宽度",
      })
    }
    if (panel.maxWidth !== undefined && panel.defaultWidth !== undefined && panel.defaultWidth > panel.maxWidth) {
      issues.push({
        path: `/museterm/sidecarPanels/${index}/defaultWidth`,
        message: "默认宽度不能大于最大宽度",
      })
    }
  }
  if (manifest.ai !== undefined && !granted.has("ai.suggest")) {
    issues.push({
      path: "/museterm/ai",
      message: "声明了 AI 候选就必须有 ai.suggest 权限",
    })
  }
  if (manifest.recording !== undefined && !granted.has("recording.observe")) {
    issues.push({
      path: "/museterm/recording",
      message: "声明了录制观察就必须有 recording.observe 权限",
    })
  }
  if (manifest.screenProviders !== undefined && !granted.has("agent.screen.read")) {
    issues.push({
      path: "/museterm/permissions",
      message: "声明了屏幕分类就必须有 agent.screen.read 权限",
    })
  }
  if (manifest.autoRespondProviders !== undefined && !granted.has("agent.auto_respond")) {
    issues.push({
      path: "/museterm/permissions",
      message: "声明了自动应答就必须有 agent.auto_respond 权限",
    })
  }
  if (manifest.keyRemaps !== undefined && !granted.has("agent.key_remap")) {
    issues.push({
      path: "/museterm/permissions",
      message: "声明了按键映射就必须有 agent.key_remap 权限",
    })
  }
  if (manifest.attentionHooks !== undefined && !granted.has("attention.hook")) {
    issues.push({
      path: "/museterm/permissions",
      message: "声明了提醒钩子就必须有 attention.hook 权限",
    })
  }
  return issues
}

function duplicateIssues(manifest: PluginManifest): ManifestIssue[] {
  const issues: ManifestIssue[] = []
  const commands = manifest.commands ?? []
  issues.push(
    ...duplicates(
      commands.map((command) => command.id),
      "/museterm/commands",
      "命令 id 重复",
    ),
  )
  issues.push(
    ...duplicates(
      commands.map((command) => command.export),
      "/museterm/commands",
      "命令导出函数名重复",
    ),
  )
  issues.push(
    ...duplicates(
      manifest.sidecarPanels?.map((panel) => panel.id) ?? [],
      "/museterm/sidecarPanels",
      "侧边面板 id 重复",
    ),
  )
  const preferenceNames = manifest.preferences?.map((preference) => preference.name) ?? []
  issues.push(...duplicates(preferenceNames, "/museterm/preferences", "偏好名称重复"))
  issues.push(
    ...duplicates(
      manifest.screenProviders?.map((provider) => provider.id) ?? [],
      "/museterm/screenProviders",
      "屏幕分类器 id 重复",
    ),
  )
  issues.push(
    ...duplicates(
      manifest.autoRespondProviders?.map((provider) => provider.id) ?? [],
      "/museterm/autoRespondProviders",
      "自动应答器 id 重复",
    ),
  )
  issues.push(
    ...duplicates(
      manifest.keyRemaps?.map((remap) => remap.id) ?? [],
      "/museterm/keyRemaps",
      "按键映射 id 重复",
    ),
  )
  issues.push(
    ...duplicates(
      manifest.attentionHooks?.map((hook) => hook.id) ?? [],
      "/museterm/attentionHooks",
      "提醒钩子 id 重复",
    ),
  )
  manifest.preferences?.forEach((preference, index) => {
    if (preference.type !== "dropdown") return
    issues.push(
      ...duplicates(
        preference.data.map((choice) => choice.value),
        `/museterm/preferences/${index}/data`,
        "选项值重复",
      ),
    )
  })
  return issues
}

function screenProviderIssues(manifest: PluginManifest): ManifestIssue[] {
  const issues: ManifestIssue[] = []
  manifest.screenProviders?.forEach((provider, index) => {
    if ((provider.executables?.length ?? 0) > 0 && provider.kinds.length !== 1) {
      issues.push({
        path: `/museterm/screenProviders/${index}/kinds`,
        message: "声明 executables 时 kinds 只能有一项",
      })
    }
    provider.executables?.forEach((executable, executableIndex) => {
      if (reservedExecutables.has(executable) || executable.startsWith("willdeep-")) {
        issues.push({
          path: `/museterm/screenProviders/${index}/executables/${executableIndex}`,
          message: "不能覆盖内置 Agent 的可执行名",
        })
      }
    })
  })
  return issues
}

const allowedKeyRemapChordPattern = /^(?:control\+)?(?:option\+)?(?:shift\+)?char:[a-z]$/

function isAllowedKeyRemapChord(value: string): boolean {
  if (!allowedKeyRemapChordPattern.test(value)) return false
  return value.includes("control+") || value.includes("option+")
}

function isAllowedKeyRemapSource(value: string, when: PluginKeyRemap["when"]): boolean {
  if (isAllowedKeyRemapChord(value)) return true
  return when === "clipboard_image" && value === "command+char:v"
}

function keyRemapIssues(manifest: PluginManifest): ManifestIssue[] {
  const issues: ManifestIssue[] = []
  const booleanPreferences = new Set(
    (manifest.preferences ?? [])
      .filter((preference) => preference.type === "boolean")
      .map((preference) => preference.name),
  )
  manifest.keyRemaps?.forEach((remap, index) => {
    if (!isAllowedKeyRemapSource(remap.from, remap.when)) {
      issues.push({
        path: `/museterm/keyRemaps/${index}/from`,
        message: "按键必须包含 control 或 option 且只能是小写字母（仅 clipboard_image 允许 command+char:v）",
      })
    }
    if (!isAllowedKeyRemapChord(remap.to)) {
      issues.push({
        path: `/museterm/keyRemaps/${index}/to`,
        message: "目标按键必须包含 control 或 option 且只能是小写字母",
      })
    }
    if (remap.from === remap.to) {
      issues.push({
        path: `/museterm/keyRemaps/${index}/to`,
        message: "目标按键不能与源按键相同",
      })
    }
    if (remap.preference !== undefined && !booleanPreferences.has(remap.preference)) {
      issues.push({
        path: `/museterm/keyRemaps/${index}/preference`,
        message: "preference 必须引用已声明的 boolean 偏好",
      })
    }
  })
  return issues
}

function attentionHookIssues(manifest: PluginManifest): ManifestIssue[] {
  const issues: ManifestIssue[] = []
  const booleanPreferences = new Set(
    (manifest.preferences ?? [])
      .filter((preference) => preference.type === "boolean")
      .map((preference) => preference.name),
  )
  manifest.attentionHooks?.forEach((hook, index) => {
    if (hook.action === undefined && hook.export === undefined) {
      issues.push({
        path: `/museterm/attentionHooks/${index}`,
        message: "必须声明 action 或 export 至少一项",
      })
    }
    if (hook.preference !== undefined && !booleanPreferences.has(hook.preference)) {
      issues.push({
        path: `/museterm/attentionHooks/${index}/preference`,
        message: "preference 必须引用已声明的 boolean 偏好",
      })
    }
  })
  return issues
}

function dropdownDefaultIssues(manifest: PluginManifest): ManifestIssue[] {
  const issues: ManifestIssue[] = []
  manifest.preferences?.forEach((preference, index) => {
    if (preference.type !== "dropdown" || preference.default === undefined) return
    const values = new Set(preference.data.map((choice) => choice.value))
    if (!values.has(preference.default)) {
      issues.push({
        path: `/museterm/preferences/${index}/default`,
        message: "默认值必须是选项之一",
      })
    }
  })
  return issues
}

function engineIssues(manifest: PluginManifest, appVersion: string | undefined): ManifestIssue[] {
  if (appVersion === undefined) return []
  const range = manifest.engines.museterm
  const covered = versionRangeCovers(range, appVersion)
  if (covered === null) {
    const unreadable = parseVersion(appVersion) === null ? "应用版本号" : "版本范围"
    return [{
      path: "/museterm/engines/museterm",
      message: `${unreadable}无法识别。支持 *、精确版本、>=下限、>=下限 <上限，多个版本范围可用 || 连接`,
    }]
  }
  if (!covered) {
    return [{
      path: "/museterm/engines/museterm",
      message: `${range} 不覆盖应用版本 ${appVersion}`,
    }]
  }
  return []
}

function dependencyIssues(value: Record<string, unknown>): ManifestIssue[] {
  const issues: ManifestIssue[] = []
  for (const field of dependencyFields) {
    const dependencies = value[field]
    if (!isRecord(dependencies)) continue
    for (const [name, spec] of Object.entries(dependencies)) {
      if (typeof spec !== "string" || !remoteDependencyPattern.test(spec)) continue
      issues.push({
        path: `/${field}/${name}`,
        message: "依赖不能使用 file:、link: 或 git 地址",
      })
    }
  }
  return issues
}

function schemaIssues(errors: ErrorObject[] | null | undefined): ManifestIssue[] {
  // Ajv includes a redundant "if" summary alongside the failing field.
  return (errors ?? []).filter((error) => error.keyword !== "if").map((error) => ({
    path: error.instancePath === "" ? "/museterm" : `/museterm${error.instancePath}`,
    message: schemaMessage(error),
  }))
}

function schemaMessage(error: ErrorObject): string {
  const params = error.params
  if (error.keyword === "const" && error.instancePath.endsWith("/galleryUploadPreview")) {
    return "开启 galleryUploadPreview 需要 when 为 clipboard_image 且目标为 control+char:v"
  }
  switch (error.keyword) {
    case "required":
      return `缺少 ${stringParam(params, "missingProperty")}`
    case "additionalProperties":
      return `不能有额外字段 ${stringParam(params, "additionalProperty")}`
    case "enum":
    case "const":
      return "取值不在允许范围内"
    case "type":
      return "类型不对"
    case "minItems":
      return "不能为空"
    case "maxItems":
      return "数量超过上限"
    case "minimum":
    case "maximum":
      return "超出允许范围"
    case "minLength":
      return "不能为空"
    case "maxLength":
      return "超过长度上限"
    case "pattern":
      return "格式不对"
    case "uniqueItems":
      return "有重复项"
    default:
      return error.message ?? "不符合清单"
  }
}

function stringParam(params: unknown, key: string): string {
  if (typeof params !== "object" || params === null || !(key in params)) return ""
  const value = (params as Record<string, unknown>)[key]
  return typeof value === "string" ? value : ""
}

function duplicates(values: readonly string[], path: string, message: string): ManifestIssue[] {
  const seen = new Set<string>()
  const repeated = new Set<string>()
  for (const value of values) {
    if (seen.has(value)) repeated.add(value)
    seen.add(value)
  }
  return [...repeated].map((value) => ({ path, message: `${message}：${value}` }))
}

function hasLifecycleScripts(value: unknown): boolean {
  if (!isRecord(value)) return false
  return lifecycleScripts.some((name) => name in value)
}

/**
 * `>=1.2.3` uses SemVer ordering: a release is newer than a release candidate of
 * the same number, so `>=1.262.0` does not cover `1.262.0-rc2`.
 * Returns null when either side is not a supported version or range.
 */
export function versionRangeCovers(range: string, appVersion: string): boolean | null {
  const current = parseVersion(appVersion)
  if (current === null) return null
  if (range === "*") return true

  // Check every branch before accepting a union, including the ones after a match.
  let covered = false
  for (const clause of range.split("||")) {
    const matched = versionClauseCovers(clause, current)
    if (matched === null) return null
    covered ||= matched
  }
  return covered
}

function versionClauseCovers(clause: string, current: ParsedVersion): boolean | null {
  const [lower, upper, extra] = clause.trim().split(/\s+/)
  if (!lower || extra !== undefined) return null
  if (!lower.startsWith(">=")) {
    const exact = parseVersion(lower)
    if (!exact || upper !== undefined) return null
    return compareVersions(current, exact) === 0
  }
  const minimum = parseVersion(lower.slice(2))
  if (minimum === null) return null
  const meetsMinimum = compareVersions(current, minimum) >= 0
  if (upper === undefined) return meetsMinimum
  if (!upper.startsWith("<")) return null
  const maximum = parseVersion(upper.slice(1))
  if (!maximum || compareVersions(minimum, maximum) >= 0) return null
  return meetsMinimum && compareVersions(current, maximum) < 0
}

function parseVersion(value: string): ParsedVersion | null {
  const match = versionPattern.exec(value)
  if (match === null) return null
  const major = Number(match[1])
  const minor = Number(match[2])
  const patch = Number(match[3])
  const rc = match[4] === undefined ? null : Number(match[4])
  if ([major, minor, patch, rc ?? 0].some((part) => !Number.isSafeInteger(part))) return null
  return { major, minor, patch, rc }
}

function compareVersions(left: ParsedVersion, right: ParsedVersion): number {
  const byNumber = left.major - right.major || left.minor - right.minor || left.patch - right.patch
  if (byNumber !== 0) return byNumber
  if (left.rc === right.rc) return 0
  if (left.rc === null) return 1
  if (right.rc === null) return -1
  return left.rc - right.rc
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value)
}

function isNonEmptyString(value: unknown): value is string {
  return typeof value === "string" && value.trim().length > 0
}
