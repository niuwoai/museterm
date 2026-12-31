import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { test } from "node:test"
import { fileURLToPath } from "node:url"
import { Ajv2020 } from "ajv/dist/2020.js"

import {
  checkPluginPackage,
  definePlugin,
  pluginCommandID,
  pluginManifestSchema,
  versionRangeCovers,
} from "../dist/index.js"

const localized = (en, hans) => ({ en, "zh-Hans": hans })

test("termBot declares a complete sidecar package with tab permissions", () => {
  const file = new URL("../../../examples/museterm-termbot/package.json", import.meta.url)
  const pkg = JSON.parse(readFileSync(file, "utf8"))
  assert.deepEqual(checkPluginPackage(pkg), [])
  const validate = new Ajv2020({ strict: true }).compile(pluginManifestSchema())
  assert.ok(validate(pkg.museterm), JSON.stringify(validate.errors))
})

function command(overrides = {}) {
  return {
    id: "staging",
    title: localized("Deploy staging", "部署到预发"),
    subtitle: localized("Fill a deploy command", "填入部署命令"),
    symbol: "shippingbox",
    priority: 100,
    export: "deployStaging",
    ...overrides,
  }
}

function manifest(overrides = {}) {
  return {
    schemaVersion: 1,
    engines: { museterm: ">=1.262.0" },
    entry: "dist/index.js",
    displayName: localized("Deploy", "部署"),
    permissions: ["palette", "terminal.fill"],
    commands: [command()],
    ...overrides,
  }
}

function packageFor(museterm, overrides = {}) {
  return {
    name: "@example/museterm-deploy",
    version: "0.1.0",
    museterm,
    ...overrides,
  }
}

function paths(issues) {
  return issues.map((issue) => issue.path)
}

test("接受规划文档里的示例清单", () => {
  assert.deepEqual(checkPluginPackage(packageFor(manifest())), [])
})

test("拒绝缺字段、缺中文、非法权限和错误的 schemaVersion", () => {
  const cases = [
    ["缺 schemaVersion", manifest({ schemaVersion: undefined }), "/museterm"],
    ["缺中文", manifest({
      displayName: { en: "Deploy" },
    }), "/museterm/displayName"],
    ["非法权限", manifest({
      permissions: ["palette", "pty.read"],
    }), "/museterm/permissions/1"],
    ["错误的 schemaVersion", manifest({ schemaVersion: 2 }), "/museterm/schemaVersion"],
  ]

  for (const [name, value, path] of cases) {
    const issues = checkPluginPackage(packageFor(value))
    assert.ok(issues.length > 0, name)
    assert.ok(paths(issues).includes(path), `${name}: ${JSON.stringify(issues)}`)
  }
})

test("拒绝额外字段、空命令、越界优先级、重复权限和非法标识", () => {
  const cases = [
    manifest({ store: true }),
    manifest({ commands: [] }),
    manifest({ commands: [command({ priority: 900 })] }),
    manifest({ permissions: ["palette", "palette"] }),
    manifest({ commands: [command({ id: "Deploy" })] }),
    manifest({ commands: [command({ export: "deploy-staging" })] }),
  ]
  for (const value of cases) {
    assert.ok(checkPluginPackage(packageFor(value)).length > 0, JSON.stringify(value))
  }
})

test("命令必须带 palette，AI 和录制必须带各自的权限", () => {
  assert.ok(paths(checkPluginPackage(packageFor(manifest({
    permissions: ["terminal.fill"],
  })))).includes("/museterm/permissions"))

  assert.ok(paths(checkPluginPackage(packageFor(manifest({
    permissions: ["palette"],
    ai: { suggest: "suggest" },
  })))).includes("/museterm/ai"))

  assert.ok(paths(checkPluginPackage(packageFor(manifest({
    permissions: ["palette"],
    recording: { onFinished: "onRecording" },
  })))).includes("/museterm/recording"))
})

test("声明屏幕分类必须有 agent.screen.read，并拒绝非法声明", () => {
  const provider = {
    id: "agy-mcp",
    kinds: ["agy"],
    executables: ["agy-tui"],
    export: "classifyScreen",
    ruleVersion: 1,
    priority: 100,
  }
  const valid = manifest({
    permissions: ["palette", "agent.screen.read"],
    screenProviders: [provider],
  })
  assert.deepEqual(checkPluginPackage(packageFor(valid)), [])

  assert.ok(paths(checkPluginPackage(packageFor(manifest({
    permissions: ["palette"],
    screenProviders: [provider],
  })))).includes("/museterm/permissions"))

  const invalid = [
    manifest({
      permissions: ["palette", "agent.screen.read"],
      screenProviders: [{ ...provider, kinds: ["unknown"] }],
    }),
    manifest({
      permissions: ["palette", "agent.screen.read"],
      screenProviders: [{ ...provider, export: "classify-screen" }],
    }),
    manifest({
      permissions: ["palette", "agent.screen.read"],
      screenProviders: [{ ...provider, ruleVersion: 0 }],
    }),
    manifest({
      permissions: ["palette", "agent.screen.read"],
      screenProviders: [{ ...provider, priority: 999 }],
    }),
    manifest({
      permissions: ["palette", "agent.screen.read"],
      screenProviders: [{ ...provider, extra: true }],
    }),
    manifest({
      permissions: ["palette", "agent.screen.read"],
      screenProviders: [{ ...provider, executables: ["agy"] }],
    }),
    manifest({
      permissions: ["palette", "agent.screen.read"],
      screenProviders: [{ ...provider, kinds: ["agy", "codex"], executables: ["agy-tui"] }],
    }),
    manifest({
      permissions: ["palette", "agent.screen.read"],
      screenProviders: [provider, provider],
    }),
    manifest({
      permissions: ["palette", "agent.screen.read"],
      screenProviders: [],
    }),
  ]
  for (const value of invalid) {
    assert.ok(checkPluginPackage(packageFor(value)).length > 0, JSON.stringify(value))
  }

  const executableIssue = checkPluginPackage(packageFor(manifest({
    permissions: ["palette", "agent.screen.read"],
    screenProviders: [{ ...provider, executables: ["willdeep-custom"] }],
  })))
  assert.ok(paths(executableIssue).includes("/museterm/screenProviders/0/executables/0"))
})

test("声明自动应答必须有 agent.auto_respond，并拒绝非法声明", () => {
  const provider = {
    id: "agy-default",
    kinds: ["agy"],
    export: "proposeAutoRespond",
    priority: 100,
  }
  const valid = manifest({
    permissions: ["palette", "agent.auto_respond"],
    autoRespondProviders: [provider],
  })
  assert.deepEqual(checkPluginPackage(packageFor(valid)), [])

  assert.ok(paths(checkPluginPackage(packageFor(manifest({
    permissions: ["palette"],
    autoRespondProviders: [provider],
  })))).includes("/museterm/permissions"))

  const invalid = [
    manifest({
      permissions: ["palette", "agent.auto_respond"],
      autoRespondProviders: [{ ...provider, kinds: ["unknown"] }],
    }),
    manifest({
      permissions: ["palette", "agent.auto_respond"],
      autoRespondProviders: [{ ...provider, export: "propose-auto" }],
    }),
    manifest({
      permissions: ["palette", "agent.auto_respond"],
      autoRespondProviders: [{ ...provider, priority: 999 }],
    }),
    manifest({
      permissions: ["palette", "agent.auto_respond"],
      autoRespondProviders: [provider, provider],
    }),
    manifest({
      permissions: ["palette", "agent.auto_respond"],
      autoRespondProviders: [],
    }),
  ]
  for (const value of invalid) {
    assert.ok(checkPluginPackage(packageFor(value)).length > 0, JSON.stringify(value))
  }
})

test("声明按键映射必须有 agent.key_remap，并拒绝非法按键与绑定偏好", () => {
  const remap = {
    id: "agy-image-paste",
    kinds: ["agy"],
    from: "option+char:v",
    to: "control+char:v",
    when: "clipboard_image",
    galleryUploadPreview: true,
    preference: "enable-image-paste",
    priority: 100,
  }
  const togglePref = {
    name: "enable-image-paste",
    type: "boolean",
    title: localized("Enable Alt+V image paste", "启用 Alt+V 贴图"),
    default: true,
  }
  const valid = manifest({
    permissions: ["palette", "agent.key_remap"],
    preferences: [togglePref],
    keyRemaps: [
      remap,
      {
        ...remap,
        id: "agy-command-image-paste",
        from: "command+char:v",
      },
    ],
  })
  assert.deepEqual(checkPluginPackage(packageFor(valid)), [])

  assert.ok(paths(checkPluginPackage(packageFor(manifest({
    permissions: ["palette"],
    preferences: [togglePref],
    keyRemaps: [remap],
  })))).includes("/museterm/permissions"))

  const invalid = [
    manifest({
      permissions: ["palette", "agent.key_remap"],
      keyRemaps: [{ ...remap, preference: "missing-pref" }],
    }),
    manifest({
      permissions: ["palette", "agent.key_remap"],
      preferences: [{ name: "enable-image-paste", type: "text", title: localized("Text", "文本") }],
      keyRemaps: [remap],
    }),
    manifest({
      permissions: ["palette", "agent.key_remap"],
      keyRemaps: [{ ...remap, preference: undefined, when: "always", from: "command+char:v" }],
    }),
    manifest({
      permissions: ["palette", "agent.key_remap"],
      keyRemaps: [{ ...remap, preference: undefined, from: "command+char:c" }],
    }),
    manifest({
      permissions: ["palette", "agent.key_remap"],
      keyRemaps: [{ ...remap, preference: undefined, to: "command+char:v" }],
    }),
    manifest({
      permissions: ["palette", "agent.key_remap"],
      keyRemaps: [{ ...remap, preference: undefined, to: "shift+char:v" }],
    }),
    manifest({
      permissions: ["palette", "agent.key_remap"],
      keyRemaps: [{ ...remap, preference: undefined, from: "option+char:v", to: "option+char:v" }],
    }),
    manifest({
      permissions: ["palette", "agent.key_remap"],
      keyRemaps: [{ ...remap, preference: undefined, when: "unknown" }],
    }),
    manifest({
      permissions: ["palette", "agent.key_remap"],
      keyRemaps: [{ ...remap, preference: undefined, when: "always", galleryUploadPreview: true }],
    }),
    manifest({
      permissions: ["palette", "agent.key_remap"],
      preferences: [togglePref],
      keyRemaps: [remap, remap],
    }),
  ]
  for (const value of invalid) {
    assert.ok(checkPluginPackage(packageFor(value)).length > 0, JSON.stringify(value))
  }
})

test("JSON Schema 和 SDK 都只允许剪贴板图片映射到 Ctrl+V 时开启预览", () => {
  const validate = new Ajv2020({ strict: true }).compile(pluginManifestSchema())
  const remap = {
    id: "image-paste", kinds: ["agy"], from: "option+char:v",
    to: "control+char:v", when: "clipboard_image", galleryUploadPreview: true,
  }
  const cases = [
    [{}, true],
    [{ when: undefined }, false],
    [{ when: "always" }, false],
    [{ to: "control+char:c" }, false],
    [{ to: "control+shift+char:v" }, false],
    [{ to: "control+char:c", when: "always", galleryUploadPreview: false }, true],
    [{ to: "control+char:c", when: undefined, galleryUploadPreview: undefined }, true],
    ...[0, 1, "true", null].map((value) => [{ galleryUploadPreview: value }, false]),
  ]
  for (const [override, valid] of cases) {
    const value = manifest({
      permissions: ["palette", "agent.key_remap"],
      keyRemaps: [{ ...remap, ...override }],
    })
    assert.equal(validate(value), valid, JSON.stringify(value))
    const issues = checkPluginPackage(packageFor(value))
    if (valid) assert.deepEqual(issues, [])
    else assert.ok(paths(issues).includes("/museterm/keyRemaps/0/galleryUploadPreview"))
  }
})

test("重复的命令、导出和偏好名称会被拒绝", () => {
  const duplicated = manifest({
    commands: [command(), command({ export: "other" })],
    preferences: [
      {
        name: "region",
        type: "text",
        title: localized("Region", "区域"),
      },
      {
        name: "region",
        type: "text",
        title: localized("Region", "区域"),
      },
    ],
  })
  const found = paths(checkPluginPackage(packageFor(duplicated)))
  assert.ok(found.includes("/museterm/commands"))
  assert.ok(found.includes("/museterm/preferences"))
})

test("下拉偏好必须有选项，默认值必须是其中之一", () => {
  const missing = manifest({
    preferences: [{
      name: "region",
      type: "dropdown",
      title: localized("Region", "区域"),
    }],
  })
  assert.ok(checkPluginPackage(packageFor(missing)).length > 0)

  const unknown = manifest({
    preferences: [{
      name: "region",
      type: "dropdown",
      title: localized("Region", "区域"),
      data: [{ title: localized("East", "东"), value: "east" }],
      default: "west",
    }],
  })
  assert.ok(paths(checkPluginPackage(packageFor(unknown))).includes(
    "/museterm/preferences/0/default",
  ))
})

test("拒绝生命周期脚本和本地或 git 依赖", () => {
  assert.ok(paths(checkPluginPackage(packageFor(manifest(), {
    scripts: { postinstall: "node install.js" },
  }))).includes("/scripts"))

  for (const spec of ["file:../other", "git+https://example.com/plugin.git", "github:example/plugin"]) {
    const issues = checkPluginPackage(packageFor(manifest(), {
      dependencies: { other: spec },
    }))
    assert.ok(paths(issues).includes("/dependencies/other"), spec)
  }
})

test("版本范围按正式版高于同号 rc 比较", () => {
  assert.equal(versionRangeCovers(">=1.262.0-rc2", "1.262.0-rc2"), true)
  assert.equal(versionRangeCovers(">=1.262.0-rc2", "1.262.0-rc3"), true)
  assert.equal(versionRangeCovers(">=1.262.0-rc2", "1.262.0"), true)
  assert.equal(versionRangeCovers(">=1.262.0", "1.262.0-rc2"), false)
  assert.equal(versionRangeCovers("1.262.0-rc2", "1.262.0-rc2"), true)
  assert.equal(versionRangeCovers("1.262.0-rc2", "1.262.0-rc3"), false)
  assert.equal(versionRangeCovers("*", "1.262.0-rc2"), true)
  assert.equal(versionRangeCovers(">1.262.0", "1.262.0"), null)
  assert.equal(versionRangeCovers(">=1.262.0 || >=1.263.0", "1.262.0"), true)

  const tooOld = checkPluginPackage(packageFor(manifest()), { appVersion: "1.262.0-rc2" })
  assert.ok(paths(tooOld).includes("/museterm/engines/museterm"))
  const covered = checkPluginPackage(packageFor(manifest({
    engines: { museterm: ">=1.262.0-rc2" },
  })), { appVersion: "1.262.0-rc2" })
  assert.deepEqual(covered, [])
})

test("可组合半开区间，排除同号的旧正式版", () => {
  const range = ">=1.279.0-rc1 <1.279.0 || >=1.279.1-rc1"
  const pkg = packageFor(manifest({ engines: { museterm: range } }))
  for (const [appVersion, expected] of [
    ["1.278.9", false], ["1.279.0-rc0", false], ["1.279.0-rc1", true],
    ["1.279.0-rc2", true], ["1.279.0", false], ["1.279.1-rc0", false],
    ["1.279.1-rc1", true], ["1.279.1", true], ["1.280.0", true],
  ]) {
    assert.equal(versionRangeCovers(range, appVersion), expected, appVersion)
    assert.equal(checkPluginPackage(pkg, { appVersion }).length === 0, expected, appVersion)
  }
})

test("即使已有匹配项，非法的区间仍使整个版本声明无效", () => {
  for (const range of [
    ">1.0.0", ">=1.0.0 || >1.1.0", ">=1.0.0 ||", "|| >=1.0.0",
    ">=1.0.0 <=2.0.0", ">=1.0.0 <1.0.0", ">=1.0.0 <2.0.0 <3.0.0",
  ]) {
    assert.equal(versionRangeCovers(range, "1.1.0"), null, range)
  }
})

test("命令标识带包名命名空间", () => {
  assert.equal(
    pluginCommandID("@example/museterm-deploy", "staging"),
    "plugin:@example__museterm-deploy:staging",
  )
})

test("definePlugin 只校验清单，不连接应用", () => {
  assert.equal(definePlugin(manifest()).schemaVersion, 1)
  assert.throws(() => definePlugin(manifest({ schemaVersion: 2 })), /schemaVersion/)
})

test("内置 AGY 清单覆盖修复版及后续版本，排除旧宿主", () => {
  const url = new URL("../../../examples/museterm-agy-optimizer/package.json", import.meta.url)
  const pkg = JSON.parse(readFileSync(url, "utf8"))
  for (const appVersion of ["1.279.0-rc1", "1.279.0-rc2", "1.279.1", "1.280.0"]) {
    assert.deepEqual(checkPluginPackage(pkg, { appVersion }), [])
  }
  for (const appVersion of ["1.274.5", "1.279.0"]) {
    assert.ok(paths(checkPluginPackage(pkg, { appVersion })).includes("/museterm/engines/museterm"))
  }
})

test("侧边栏面板校验 minWidth/defaultWidth/maxWidth 范围与大小关系", () => {
  const panel = (overrides = {}) => ({
    id: "custom-pane",
    title: localized("Custom Pane", "自定义侧边栏"),
    kind: "webview",
    export: "createPane",
    webEntry: "web/index.html",
    ...overrides,
  })
  const sidecarManifest = (panelOverrides = {}, permissions = ["sidecar.panel"]) => ({
    schemaVersion: 1,
    engines: { museterm: ">=1.281.0" },
    entry: "dist/index.js",
    displayName: localized("Sidecar", "侧边栏"),
    permissions,
    sidecarPanels: [panel(panelOverrides)],
  })

  // Omitting maxWidth remains backward compatible
  assert.deepEqual(
    checkPluginPackage(packageFor(sidecarManifest({ minWidth: 320, defaultWidth: 420 }))),
    [],
  )
  // Valid full bounds
  assert.deepEqual(
    checkPluginPackage(packageFor(sidecarManifest({ minWidth: 320, defaultWidth: 480, maxWidth: 800 }))),
    [],
  )
  // Boundary values
  assert.deepEqual(
    checkPluginPackage(packageFor(sidecarManifest({ minWidth: 280, defaultWidth: 280, maxWidth: 1200 }))),
    [],
  )

  // Missing sidecar.panel permission
  assert.ok(
    paths(checkPluginPackage(packageFor(sidecarManifest({}, ["palette"])))).includes("/museterm/permissions"),
  )

  // Out-of-range maxWidth
  assert.ok(
    paths(checkPluginPackage(packageFor(sidecarManifest({ maxWidth: 200 })))).includes("/museterm/sidecarPanels/0/maxWidth"),
  )
  assert.ok(
    paths(checkPluginPackage(packageFor(sidecarManifest({ maxWidth: 1500 })))).includes("/museterm/sidecarPanels/0/maxWidth"),
  )

  // minWidth > maxWidth
  assert.ok(
    paths(checkPluginPackage(packageFor(sidecarManifest({ minWidth: 600, maxWidth: 500 })))).includes(
      "/museterm/sidecarPanels/0/maxWidth",
    ),
  )

  // defaultWidth < minWidth
  assert.ok(
    paths(checkPluginPackage(packageFor(sidecarManifest({ minWidth: 500, defaultWidth: 400, maxWidth: 700 })))).includes(
      "/museterm/sidecarPanels/0/defaultWidth",
    ),
  )

  // defaultWidth > maxWidth
  assert.ok(
    paths(checkPluginPackage(packageFor(sidecarManifest({ minWidth: 320, defaultWidth: 720, maxWidth: 600 })))).includes(
      "/museterm/sidecarPanels/0/defaultWidth",
    ),
  )
})

test("无 Worker 静态 webview 侧边栏允许省略 entry 和 export，依赖 Worker 时仍强制要求", () => {
  const validate = new Ajv2020({ strict: true }).compile(pluginManifestSchema())
  const staticPanel = (overrides = {}) => ({
    id: "info",
    kind: "webview",
    title: localized("Panel", "面板"),
    webEntry: "web/index.html",
    ...overrides,
  })
  const staticManifest = (overrides = {}) => ({
    schemaVersion: 1,
    engines: { museterm: ">=1.281.0" },
    displayName: localized("Panel", "面板"),
    permissions: ["sidecar.panel"],
    sidecarPanels: [staticPanel()],
    ...overrides,
  })

  // Issue #133 minimal static webview manifest passes Schema, checkPluginPackage and definePlugin
  const minimal = staticManifest()
  assert.equal(validate(minimal), true)
  assert.deepEqual(checkPluginPackage({
    name: "@example/panel",
    version: "1.0.0",
    museterm: minimal,
  }, { appVersion: "1.281.0" }), [])
  assert.equal(definePlugin(minimal).sidecarPanels?.[0]?.kind, "webview")

  // Uppercase .HTM and explicit empty commands array remain valid without entry
  assert.deepEqual(checkPluginPackage(packageFor(staticManifest({
    commands: [],
    sidecarPanels: [staticPanel({ webEntry: "web/index.HTM" })],
  }))), [])

  // Static webview combined with declarative attentionHook (no export) passes without entry
  const declarativeAttention = staticManifest({
    permissions: ["sidecar.panel", "attention.hook"],
    attentionHooks: [{ id: "quiet-approval", action: "suppress" }],
  })
  assert.equal(validate(declarativeAttention), true)
  assert.deepEqual(checkPluginPackage(packageFor(declarativeAttention)), [])

  // Static webview with full panel metadata (symbol, width bounds, sidebarEntry, priority) passes without entry/export
  const fullStatic = staticManifest({
    sidecarPanels: [staticPanel({
      symbol: "square.grid.3x3.fill",
      minWidth: 540,
      defaultWidth: 580,
      maxWidth: 900,
      sidebarEntry: true,
      priority: 80,
    })],
  })
  assert.equal(validate(fullStatic), true)
  assert.deepEqual(checkPluginPackage(packageFor(fullStatic), { appVersion: "1.281.0" }), [])

  // Manifest with no sidecarPanels and no attentionHooks still requires entry
  const noEntryNoCapability = {
    schemaVersion: 1,
    engines: { museterm: ">=1.281.0" },
    displayName: localized("Empty", "空"),
    permissions: ["palette"],
    commands: [],
  }
  assert.equal(validate(noEntryNoCapability), false)
  assert.ok(paths(checkPluginPackage(packageFor(noEntryNoCapability))).includes("/museterm"))

  // chat panel still requires export (even when entry is provided)
  const chatWithoutExport = staticManifest({
    entry: "dist/index.js",
    sidecarPanels: [{
      id: "assistant",
      kind: "chat",
      title: localized("Assistant", "助手"),
    }],
  })
  assert.equal(validate(chatWithoutExport), false)
  assert.ok(paths(checkPluginPackage(packageFor(chatWithoutExport))).includes("/museterm/sidecarPanels/0"))

  // chat panel with export still requires entry
  const chatWithoutEntry = staticManifest({
    sidecarPanels: [{
      id: "assistant",
      kind: "chat",
      title: localized("Assistant", "助手"),
      export: "createAssistant",
    }],
  })
  assert.equal(validate(chatWithoutEntry), false)
  assert.ok(paths(checkPluginPackage(packageFor(chatWithoutEntry))).includes("/museterm"))
  assert.deepEqual(checkPluginPackage(packageFor({ ...chatWithoutEntry, entry: "dist/index.js" })), [])

  // webview panel with export requires entry
  const workerWebviewWithoutEntry = staticManifest({
    sidecarPanels: [staticPanel(), staticPanel({ id: "interactive", export: "createInteractive" })],
  })
  assert.equal(validate(workerWebviewWithoutEntry), false)
  assert.ok(paths(checkPluginPackage(packageFor(workerWebviewWithoutEntry))).includes("/museterm"))
  assert.deepEqual(checkPluginPackage(packageFor({ ...workerWebviewWithoutEntry, entry: "dist/index.js" })), [])

  // Static webview combined with Worker capabilities still requires entry
  const workerCombinations = [
    ["commands", staticManifest({
      permissions: ["sidecar.panel", "palette"],
      commands: [command()],
    })],
    ["ai", staticManifest({
      permissions: ["sidecar.panel", "ai.suggest"],
      ai: { suggest: "suggest" },
    })],
    ["recording", staticManifest({
      permissions: ["sidecar.panel", "recording.observe"],
      recording: { onFinished: "onRecording" },
    })],
    ["screenProviders", staticManifest({
      permissions: ["sidecar.panel", "agent.screen.read"],
      screenProviders: [{ id: "agy-screen", kinds: ["agy"], export: "classifyScreen" }],
    })],
    ["autoRespondProviders", staticManifest({
      permissions: ["sidecar.panel", "agent.auto_respond"],
      autoRespondProviders: [{ id: "agy-auto", kinds: ["agy"], export: "proposeAutoRespond" }],
    })],
    ["attentionHooks with export", staticManifest({
      permissions: ["sidecar.panel", "attention.hook"],
      attentionHooks: [{ id: "hook-worker", export: "onAttention" }],
    })],
  ]
  for (const [label, value] of workerCombinations) {
    assert.equal(validate(value), false, `${label} should fail schema without entry`)
    const issues = checkPluginPackage(packageFor(value))
    assert.ok(paths(issues).includes("/museterm"), `${label}: ${JSON.stringify(issues)}`)
    assert.deepEqual(checkPluginPackage(packageFor({ ...value, entry: "dist/index.js" })), [], `${label} with entry`)
  }

  // Missing webEntry is rejected by both Schema and checkPluginPackage
  const missingWebEntry = staticManifest({
    sidecarPanels: [{
      id: "info",
      kind: "webview",
      title: localized("Panel", "面板"),
    }],
  })
  assert.equal(validate(missingWebEntry), false)
  assert.ok(paths(checkPluginPackage(packageFor(missingWebEntry))).includes("/museterm/sidecarPanels/0"))

  // Invalid webEntry paths or extensions are rejected
  for (const badWebEntry of ["", "   ", "../index.html", "/abs/index.html", "web/index.js", "web/index.txt"]) {
    const issues = checkPluginPackage(packageFor(staticManifest({
      sidecarPanels: [staticPanel({ webEntry: badWebEntry })],
    })))
    assert.ok(
      paths(issues).includes("/museterm/sidecarPanels/0/webEntry"),
      `${JSON.stringify(badWebEntry)}: ${JSON.stringify(issues)}`,
    )
  }

  // Missing sidecar.panel permission is rejected
  const missingPermission = staticManifest({ permissions: ["palette"] })
  assert.ok(paths(checkPluginPackage(packageFor(missingPermission))).includes("/museterm/permissions"))

  // Provided entry still enforces format and relative-path rules
  for (const badEntry of ["", "   ", "../dist/index.js", "/abs/index.js"]) {
    const issues = checkPluginPackage(packageFor(staticManifest({ entry: badEntry })))
    assert.ok(
      paths(issues).includes("/museterm/entry"),
      `${JSON.stringify(badEntry)}: ${JSON.stringify(issues)}`,
    )
  }

  // Provided panel.export still enforces identifier format
  for (const badExport of ["", "bad-export", "123invalid"]) {
    const issues = checkPluginPackage(packageFor(staticManifest({
      entry: "dist/index.js",
      sidecarPanels: [staticPanel({ export: badExport })],
    })))
    assert.ok(
      paths(issues).includes("/museterm/sidecarPanels/0/export"),
      `${JSON.stringify(badExport)}: ${JSON.stringify(issues)}`,
    )
  }
})

test("TypeScript 类型允许静态 webview 省略 entry/export，并拒绝缺 export 的 chat 面板", () => {
  const sdkRoot = fileURLToPath(new URL("..", import.meta.url))
  const tscBin = join(sdkRoot, "node_modules", ".bin", "tsc")
  const indexImport = join(sdkRoot, "dist", "index.js")
  const scratchDir = mkdtempSync(join(tmpdir(), "museterm-sdk-types-"))
  try {
    const probePath = join(scratchDir, "sidecar-types.ts")
    const tsconfigPath = join(scratchDir, "tsconfig.json")
    writeFileSync(probePath, `
import { definePlugin, type PluginManifest, type PluginSidecarPanel } from ${JSON.stringify(indexImport)}

const staticWebview: PluginManifest = definePlugin({
  schemaVersion: 1,
  engines: { museterm: ">=1.281.0" },
  displayName: { en: "Panel", "zh-Hans": "面板" },
  permissions: ["sidecar.panel"],
  sidecarPanels: [{
    id: "info",
    kind: "webview",
    title: { en: "Panel", "zh-Hans": "面板" },
    webEntry: "web/index.html",
  }],
})

const workerWebview: PluginSidecarPanel = {
  id: "interactive",
  kind: "webview",
  title: { en: "Interactive", "zh-Hans": "交互" },
  export: "createInteractive",
  webEntry: "web/index.html",
}

const chatPanel: PluginSidecarPanel = {
  id: "assistant",
  kind: "chat",
  title: { en: "Assistant", "zh-Hans": "助手" },
  export: "createAssistant",
}

// @ts-expect-error chat panel must declare export
const invalidChatPanel: PluginSidecarPanel = {
  id: "assistant",
  kind: "chat",
  title: { en: "Assistant", "zh-Hans": "助手" },
}

// @ts-expect-error webview panel must declare webEntry
const invalidWebviewPanel: PluginSidecarPanel = {
  id: "broken-webview",
  kind: "webview",
  title: { en: "Broken", "zh-Hans": "缺入口" },
}

void staticWebview
void workerWebview
void chatPanel
void invalidChatPanel
void invalidWebviewPanel
`)
    writeFileSync(tsconfigPath, JSON.stringify({
      compilerOptions: {
        target: "es2022",
        module: "nodenext",
        moduleResolution: "nodenext",
        strict: true,
        exactOptionalPropertyTypes: true,
        noEmit: true,
        skipLibCheck: true,
      },
      files: [probePath],
    }))
    execFileSync(tscBin, ["-p", tsconfigPath], { cwd: sdkRoot, stdio: "pipe" })
  } finally {
    rmSync(scratchDir, { recursive: true, force: true })
  }
})
