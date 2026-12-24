# Agent 审批自动应答（官方插件 + 宿主受控发送）

> 状态：宿主权限、策略引擎、设置开关与官方示例插件已实现。默认关闭；仅本地 shell；插件只能提议，不能直接写终端。
> 基线：MuseTerm `1.274.0-rc12`（Build 445），SDK `0.2.0-rc2`。
> 相关文档：[插件体系](PLUGIN_SYSTEM.md)、[Agent 屏幕探测](AGENT_SCREEN_PLUGINS.md)、[架构](../ARCHITECTURE.md)。

## 结论

内置屏幕规则已经能识别 agy 的 `Run this command?` 与 `Allow calling this tool?` 菜单。自动选「Yes」属于**写终端**，不能交给不可信插件进程。因此：

1. 新增闭集权限 `agent.auto_respond` 与清单字段 `autoRespondProviders`。
2. 插件导出 `proposeAutoRespond`，只允许返回 `{ decision: "approve" | "skip", reason? }`。
3. 宿主在总开关开启、本地 shell、无外来租约、通过危险命令/工具黑名单后，才用短租约发送**当前选中的肯定编号 + CR**。
4. 不做 Always allow / 持久写入 agy 配置；SSH、仅 attach-only 恢复的 runtime、文件传输 / 捷径回放、外来 AI 租约中一律不动作。本机 Mobile Control 的本地 shell（带 `runtimeInfo`）可以自动应答。

## 数据流

```mermaid
flowchart TD
  sample[sampleAgentForeground ~1s] --> detect[ScreenRules.detect]
  detect -->|blocked+approval| gate{总开关且本地且无外来租约?}
  gate -->|no| stop[不动作]
  gate -->|yes| parse[parseApprovalPrompt]
  parse --> risk[CommandRisk + 内置/自定义黑名单]
  risk -->|dangerous / denied tool| skip[跳过并记日志]
  risk -->|候选可过| plugin[官方插件 proposeAutoRespond]
  plugin -->|skip| skip
  plugin -->|approve 或缺插件| recheck[再次读屏确认]
  recheck --> send[短租约发送 N+CR]
  send --> dedupe[按 tab+run+fingerprint 去重]
```

## 宿主职责

### 设置

- `agentAutoRespondEnabled`：默认 `false`。
- `agentAutoRespondDeniedTools`：按行匹配的 MCP 工具拒绝前缀/子串，默认含 `secret_` 与 `museterm/secret_`。
- 危险命令仍复用 `customDangerousCommandRules`，并叠加宿主内置针：`release_mac_apps`、`notarytool` / `notarize`、`rm -rf`、`git push --force`、`git reset --hard`、`sudo`、`curl|sh` 等。

### 发送边界

- 协调器 [`TerminalAgentAutoRespondCoordinator`](../museterm/TerminalAgentAutoRespondCoordinator.swift) **只决策**，不持有私有 `terminalView`。
- [`TerminalHostView`](../museterm/TerminalHostView.swift) 在观察完成后调用 `evaluate` → 再读存活屏幕 → `confirmStillSendable` → 发送。无 `runtimeHandle` 时走同步 `sendToolInput`（authorize owner 为 `plugin-auto-respond:<kind>`，不占租约）；本机 Mobile Control 有 runtime 时走与助手填入相同的短租约：`runtimeToolInputOwner(requested: nil)` + `enqueueRuntimeToolInput`，仅在 `releaseAfterWrite` 时于 ACK 后 `releaseAIControl(reason: "plugin-auto-respond")`，避免命名租约把 `aiRequiresTakeover` 永久顶真。
- 发送内容固定为 `"\(selectedNumber)\r"`；插件不能指定任意文本或多键序列。
- 同一 `tabID:runID` + 屏幕指纹在 `evaluate` 决定发送时即占位，避免 1s 采样双发；发送失败会清掉 pending 指纹。离开审批菜单后清除指纹。
- **不会**因为本机标签带有 `runtimeInfo` 就跳过；仅 `runtimeAttachOnly`、SSH、外来租约、文件传输/捷径回放会 ignore。

### 权限与清单

| 字段 | 规则 |
| --- | --- |
| `permissions` | 声明 `autoRespondProviders` 必须含 `agent.auto_respond` |
| `autoRespondProviders` | 1–8 项；`id` 唯一；`kinds` 闭集；`export` 合法标识符；`priority` 0–380 |
| 旧 `state.json` | 新增敏感权限不静默祖父化，需重新确认启用 |

同意文案必须写明：插件可提议自动批准命令/工具，最终按键由 MuseTerm 发送。

## 官方内置插件：AGY 优化器

仓库内：[`examples/museterm-agy-optimizer`](../examples/museterm-agy-optimizer/)（构建时自动打入 `MuseTerm.app/Contents/Resources/BundledPlugins/`，默认关闭）。

- 包名：`@niuwoai/museterm-agy-optimizer`
- 显示名：`AGY 优化器` / `AGY Optimizer`
- 权限：`palette` + `agent.auto_respond` + `agent.key_remap`
- `engines.museterm`: `>=1.274.5`
- `proposeAutoRespond`：可通过插件偏好 `enable-auto-respond` 独立开关；非 agy / dangerous command / 命中 `denied-tools` → `skip`；其余 `approve`
- `keyRemaps`：声明 `agy-image-paste`（`option+char:v` → `control+char:v`）与 `agy-command-image-paste`（`command+char:v` → `control+char:v`），均限定 `when: "clipboard_image"` 并绑定偏好 `enable-image-paste`，在本地 `agy` 会话中且剪贴板包含图片时，由 Swift 宿主将 `Option+V` / `Command+V` 原生转为 `Ctrl+V`（兼容传统模式与 Kitty 键盘协议；剪贴板无图片时 `Command+V` 保持正常文本粘贴）
- 不声明 `agent.screen.read`：读屏与菜单解析由宿主完成

应用打包时已内置到 `BundledPlugins/`，在「设置 › 插件」确认权限后即可启用；也可以继续用本地目录覆盖安装。

## 明确不做

- 不给插件通用 `pty.write` / 任意 `send_key`。
- 不自动选 Always allow / Persist。
- 不在 SSH 标签、或仅 attach-only 恢复的 runtime 标签自动应答（本机 Mobile Control runtime 的本地 shell 可以）。
- 不让自动应答覆盖集成上报状态机或屏幕分类结果。

## 验收

- 单测：样本解析 subject 与肯定选项；黑名单 skip；总开关关闭 ignore；SDK 拒绝无权限的 `autoRespondProviders`。
- 手工：本地 agy 开启开关后，无害命令自动选 Yes；`release_mac_apps` / 公证类停在菜单；SSH 标签无动作；已有外来租约时不抢键。
