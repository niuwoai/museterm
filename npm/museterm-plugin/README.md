# @niuwoai/museterm-plugin

MuseTerm 插件的 SDK。当前是 `0.2.0-rc1`，包含插件清单的 TypeScript 类型、JSON Schema 和校验。它不连接 MuseTerm，不下载命令行，也不执行插件代码。

应用侧的插件宿主从 `1.263.0-rc1` 起提供命令、填入、AI 候选和录制观察；Agent 屏幕分类器目前只做清单校验和权限记录，尚未接入运行时。插件的进程、权限和安装规则见仓库里的 `docs/PLUGIN_SYSTEM.md`。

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

清单是 `package.json` 的 `museterm` 字段。用户能看见的文字都要同时给出 `en` 和 `zh-Hans`。权限只有 `palette`、`terminal.fill`、`ai.suggest`、`recording.observe` 和 `agent.screen.read`。

`screenProviders` 用来声明 Agent 屏幕分类器：`id`、`kinds`（`claude`、`codex`、`agy`、`willdeep`）、可选的 `executables` 别名、`export`、可选的 `ruleVersion` 和 `priority`。声明它必须同时有 `agent.screen.read` 权限。`executables` 不能覆盖内置 Agent 的可执行名。宿主版本尚未调用分类器，当前包只校验声明；运行时接入见仓库的 `docs/AGENT_SCREEN_PLUGINS.md`。

## 许可

MuseTerm 为专有软件，本包随应用仓库分发，未授予再分发许可。
