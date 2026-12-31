# @niuwoai/museterm-plugin

MuseTerm 插件 SDK 当前版本为 `0.3.0-rc2`，包含插件清单的 TypeScript 类型、JSON Schema 和校验。它不连接 MuseTerm，不下载命令行，也不执行插件代码。

应用侧的插件宿主从 `1.263.0-rc1` 起提供命令、填入、AI 候选和录制观察；Agent 屏幕分类器已接入按需异步调用：内置规则优先，只在内置无法判断时把存活屏幕尾部交给声明过的插件，结果作为低置信度观察。插件的进程、权限和安装规则见仓库里的 `docs/PLUGIN_SYSTEM.md`。

这个包与 `@niuwoai/museterm` 不是同一个东西。后者安装本机命令行，并通过 MCP 操作已经打开的 MuseTerm。

## 安装

```bash
npm install --save-dev @niuwoai/museterm-plugin@rc
```

需要 Node.js 22 或更高版本。发布标签是 `rc`，省掉 `@rc` 时 npm 会去找还不存在的 `latest`。

## 校验一份清单

```typescript
import { checkPluginPackage } from "@niuwoai/museterm-plugin"
import packageJson from "./package.json" with { type: "json" }

const issues = checkPluginPackage(packageJson, { appVersion: "1.262.0-rc2" })
```

`issues` 为空才表示这份 `package.json` 能被将来的宿主安装。校验只看传入的对象，不读插件目录，也不启动进程。

`definePlugin` 用同一套规则检查清单本身，适合写插件时提前发现缺字段。它不向应用注册任何东西。

清单是 `package.json` 的 `museterm` 字段。用户能看见的文字都要同时给出 `en` 和 `zh-Hans`。SDK 导出的 `pluginPermissions` 列出支持的权限。

`engines.museterm` 支持 `*`、精确版本、`>=下限` 和 `>=下限 <上限`，多个范围用 `||` 连接。比如 `>=1.279.0-rc1 <1.279.0 || >=1.279.1-rc1` 支持 `1.279.0-rc1` 起的同号候选版和 `1.279.1-rc1` 起的后续版本，排除已发布的 `1.279.0`。

`screenProviders` 用来声明 Agent 屏幕分类器：`id`、`kinds`（`claude`、`codex`、`agy`、`willdeep`）、可选的 `executables` 别名、`export`、可选的 `ruleVersion` 和 `priority`。声明它必须同时有 `agent.screen.read` 权限。`executables` 不能覆盖内置 Agent 的可执行名。分类器返回 `{ activity, blockReason?, confidence }`，只允许 `blocked` 或 `unknown`；宿主会做白名单校验，失败时回退内置规则。设置页的“用当前屏幕测试”和 `museterm plugin screen --plugin <包名>` 可直接查看诊断结果。运行时接入见仓库的 `docs/AGENT_SCREEN_PLUGINS.md`。

`autoRespondProviders` 用来声明审批自动应答提议器：`id`、`kinds`、`export`、可选 `priority`。声明它必须同时有 `agent.auto_respond` 权限。导出函数只能返回 `{ decision: "approve" | "skip", reason? }`；真正发送肯定编号由宿主完成。边界见仓库的 `docs/AGENT_AUTO_RESPOND.md`。

`keyRemaps` 用来声明前景 Agent 活跃时的原生按键重映射：`id`、`kinds`、`from`、`to`、可选 `when`（`"always"` 或 `"clipboard_image"`）、可选 `preference`（引用清单中的 `boolean` 偏好名）和可选 `priority`。声明它必须同时有 `agent.key_remap` 权限；`to` 只允许包含 `control` 或 `option` 的小写字母组合键（禁止 `command` 和回车），`from` 同样只允许 `control`/`option` 小写字母组合键，仅在 `when: "clipboard_image"` 时额外允许 `command+char:v`。执行完全在宿主原生完成，不在按键时启动 Node 进程。

`galleryUploadPreview` 是 `keyRemaps[]` 的可选布尔值，默认关闭。仅当 `when` 为 `"clipboard_image"` 且 `to` 为 `"control+char:v"` 时才能设为 `true`。此时宿主会在映射粘贴或直接按 Ctrl+V 时展示上传预览，沿用 `agent.key_remap` 权限。

`sidecarPanels` 用来声明右侧边栏面板（`kind` 为 `"chat"` 或 `"webview"`），声明它必须同时有 `sidecar.panel` 权限。只加载插件目录内本地 HTML（`webEntry` 为相对 `.html` / `.htm` 路径）的静态 `webview` 面板不需要启动 Worker，可以省略 `museterm.entry` 和面板的 `export`；`chat` 面板仍必须声明 `export`，任意面板声明 `export` 或清单同时声明 `commands`、`ai`、`recording`、`screenProviders`、`autoRespondProviders`、带 `export` 的 `attentionHooks` 等 Worker 能力时，仍必须提供插件目录内的相对路径 `entry`。

## 许可

MuseTerm 为专有软件，本包随应用仓库分发，未授予再分发许可。
