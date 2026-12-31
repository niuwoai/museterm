# Agent 审批自动应答（官方插件 + 宿主受控发送）

> 更新于 2026-12-28，适用于 MuseTerm `1.281.0-rc2`（Build 465）、SDK `0.3.0-rc2` 与 AGY 优化器 `0.5.0-rc1`。
> 相关文档有[插件体系](PLUGIN_SYSTEM.md)、[Agent 屏幕探测](AGENT_SCREEN_PLUGINS.md)和[架构](../ARCHITECTURE.md)。

## 自动同意的范围

**宿主总开关默认关闭。** 开启后，MuseTerm 可自动确认本地 AGY 当前选中的肯定选项，包括工作区外文件的编辑和创建。文件删除审批和普通选择题仍需手动处理。要停止所有自动应答，请关闭宿主总开关。没有选中审批插件时，宿主按内置规则判断。已选中插件时，宿主按插件偏好查找 Bun 或 Node.js。运行环境不可用或插件执行失败时，当前审批交由用户处理，以保留插件中的禁用偏好和额外拒绝规则。

| 菜单 | 宿主判断 |
| --- | --- |
| `Run this command?` | `command` 使用命令风险分析、内置拒绝列表与自定义规则 |
| `Allow calling this tool?` | `tool` 使用 MCP 工具拒绝列表 |
| `Accept this file edit?`、`Create this file?` 等中英文标题 | `file` 仅适用于 AGY 文件编辑和创建。diff 正文中的命令和工具名不参与上述两类过滤 |

[屏幕规则](../museterm/TerminalAgentState.swift)在末尾 16 个非空行中定位唯一选中项，只用当前选项组紧邻的标题分类。旧审批标题和 diff 中的编号列表不能决定当前审批类型。泛化的文件标题还需要文件上下文或对应的操作选项。标题不明或选项冲突时跳过本次应答。

## 数据流

```mermaid
flowchart TD
  sample[sampleAgentForeground ~1s] --> detect[ScreenRules.detect]
  detect -->|blocked+approval| gate{总开关且本地且无外来租约?}
  gate -->|no| stop[不动作]
  gate -->|yes| parse[parseApprovalPrompt]
  parse --> risk{按类型应用宿主策略}
  risk -->|命令或工具被拒绝| skip[跳过]
  risk -->|通过| plugin[可选的 proposeAutoRespond]
  plugin -->|skip| skip
  plugin -->|approve 或缺插件| dedupe[按 tab、run 和屏幕指纹预留本次发送]
  dedupe --> recheck{再次读屏一致?}
  recheck -->|否| abort[取消本次发送]
  recheck -->|是| send[发送选中编号和回车]
```

## 宿主职责

### 设置

- `agentAutoRespondEnabled` 默认为 `false`。
- `agentAutoRespondDeniedTools` 按行匹配 MCP 工具的名称、前缀或子串，默认含 `secret_` 与 `museterm/secret_`。
- 危险命令检查复用 `customDangerousCommandRules`，并拦截内置拒绝列表中的发布、公证、强制推送等操作。

### 发送边界

- [协调器](../museterm/TerminalAgentAutoRespondCoordinator.swift)只负责决策。SSH、仅以 attach-only 恢复的会话、外来 AI 租约、文件传输、隧道占用终端和捷径回放期间均不自动应答。
- [终端宿主](../museterm/TerminalHostController+Agent.swift)先调用 `evaluate`，再读取实时屏幕并调用 `confirmStillSendable`。复核会比较审批类型、对象、选中编号和标签。即使长 diff 把路径推到窗口外、对象回退为标题，宿主也会比较规范化后的可见内容。变化时取消本次发送。用于复核的屏幕内容只留在宿主内存中。
- 发送内容固定为 `"\(selectedNumber)\r"`。普通本地 shell 调用 `sendToolInput`，无需占用租约。本机 Mobile Control 带有 `runtimeInfo` 时仍可使用本地 shell。此路径通过 `runtimeToolInputOwner(requested: nil)` 获取短租约，调用 `enqueueRuntimeToolInput` 后按 `releaseAfterWrite` 在收到确认时释放。
- 同一 `tabID:runID` 与屏幕指纹在决定发送时即占位，避免每秒采样导致重复发送。发送失败或复核不通过时取消占位，离开审批菜单后清除指纹。

### 权限与清单

| 字段 | 规则 |
| --- | --- |
| `permissions` | 声明 `autoRespondProviders` 必须含 `agent.auto_respond` |
| `autoRespondProviders` | 1–8 项，`id` 唯一，`kinds` 限定已知 Agent，`export` 为合法标识符，`priority` 为 0–380 |
| `galleryUploadPreview` | 必须为布尔值，启用时要求 `when` 为 `clipboard_image` 且 `to` 为 `control+char:v` |
| 旧 `state.json` | 继续核对已确认的权限。新增权限仍需重新授权 |

## 官方内置插件 AGY 优化器

[`@niuwoai/museterm-agy-optimizer`](../examples/museterm-agy-optimizer/) 来自[独立仓库](https://github.com/niuwoai/museterm-plugin-agy-optimizer)，构建时打包到 `MuseTerm.app/Contents/Resources/BundledPlugins/`。首次使用在「设置 › 插件」确认权限并启用。也可以使用本地目录覆盖安装。

[插件清单](../examples/museterm-agy-optimizer/package.json)声明的 `museterm.engines.museterm` 为 `>=1.279.0-rc1 <1.279.0 || >=1.279.1-rc1`。已发行的 `1.279.0` 无法解析预览字段，须先升级宿主。已启用 `0.3.0` 且确认过 `palette`、`agent.auto_respond`、`agent.key_remap` 三项权限的用户可沿用授权。新版本仍只请求这三项权限。

### 插件提议和审批提醒

`proposeAutoRespond` 只能返回 `approve` 或 `skip`，可附带原因。插件关闭 `enable-auto-respond`、遇到不支持的类型、危险命令或匹配 `denied-tools` 的工具时返回 `skip`。最终发送由 MuseTerm 决定。

[宿主提醒策略](../museterm/TerminalAGYReminderPolicy.swift)在官方优化器被选为 AGY 应答提供方、总开关与插件偏好均开启时处理审批通知和桌面宠物提醒。默认的 `delay` 会等待 3 秒，期间审批解决即取消。投递前如果本地 AGY 的读屏结果已失效且不再显示审批菜单，本轮不会发送过时提醒。可将 `approval-reminder-mode` 设为 `off` 立即提醒，或显式选择 `suppress` 静默。优化器不接收提醒事件，也不申请 `attention.hook`。其他插件使用提醒钩子仍需单独授权。

### 粘贴图片

- 开启 `enable-image-paste` 后，本地 AGY 会话的 `agy-image-paste` 和 `agy-command-image-paste` 规则在剪贴板有图片时将 Option+V 或 Command+V 映射为 Ctrl+V。直接按 Ctrl+V 也会预览，按键原样传给 AGY。纯文本仍按原方式粘贴。按键重复、输入法组字、SSH 和 attach-only 会话不新增预览。
- [上传预览控制器](../museterm/TerminalAgentImageUploadController.swift)在右侧 120 pt 图片栏显示可点开放大的缩略图和「上传中」。支持 PNG、TIFF、JPEG、GIF、HEIC 和 WebP，源数据上限为 20 MiB。保存到粘贴历史另受 PNG 8 MiB 及尺寸等限制。
- [上传跟踪器](../museterm/TerminalAgentImageUploadTracker.swift)按粘贴顺序处理新增附件、计数和上传提示，跨帧去重。普通输出不会清空队列。识别到完成或失败时移除对应项，单项等待满 20 秒也会清理，因此预览消失不代表上传一定成功。离开前台、进程退出或会话更替时清理临时条目，最后一张移除后图片栏收起。
- 宿主识别 `▸ 📎 2 media attached  (ctrl+o to expand)` 等带折叠箭头的附件行。若粘贴前已有一张，计数增至两张时只移除一项预览。展开或折叠同一组附件不会重复计数。
- 预览和读屏均由宿主完成，无需 `agent.screen.read`。已加入 willdeep 的 OSC 7771 图库时，宿主不创建临时预览。

## 明确不做

- 不给插件通用 `pty.write` / 任意 `send_key`。
- 不移动光标去选择 Always allow 或 Persist。
- 不在 SSH 或 attach-only 会话中自动应答。
- 不让自动应答覆盖集成上报状态机或屏幕分类结果。

## 验收

- 启用本地 AGY 自动应答，确认普通命令可以通过。用模拟菜单验证发布及公证命令仍被拦截，包括屏幕上方残留文件审批标题的情形。
- 验证中文及带边框的文件编辑、创建菜单。带编号的长 diff 应能识别。复读时替换可见内容、选择否、出现删除提示或普通问答均不得发送。
- 关闭总开关、换用 SSH 标签或持有外来租约后，确认宿主不发送按键。SDK 应拒绝未声明权限的 `autoRespondProviders`。
- 从已授权的三权限版本升级，确认启用状态保留。分别检查提醒延迟、静默和立即投递，验证延迟期间解决的审批不会再提醒。
- 连续粘贴两张图片，确认同一附件的标识和计数分帧出现时只移除一张。检查上传失败、等待超时和退出 AGY 后的清理。
