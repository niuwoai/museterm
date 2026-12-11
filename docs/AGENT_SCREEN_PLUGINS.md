# Agent 屏幕探测插件扩展点（设计与 P1/P2 实现）

> 状态：P1（清单、权限、SDK、权限增长重新确认）、P2（异步限流分类器、结果白名单、降级、别名解析）、P2.5（常驻分类进程）与 P3（设置页调试按钮、开发 CLI、日志脱敏、权限变化提示、偏好编辑、CLI 更新）已实现。当前交付同时包含内置规则 v3 对 agy MCP 工具审批的识别。
> 基线：MuseTerm `1.274.0-rc6`（Build 439），SDK `0.2.0-rc1`。
> 相关文档：[插件体系](PLUGIN_SYSTEM.md)、[架构](../ARCHITECTURE.md)。

## 结论

内置规则继续负责已知 Agent 的确定性识别；插件只作为“内置规则返回 unknown 时的补充分类器”，不能覆盖集成上报、不能改变终端状态机、不能写终端。

最小扩展点是清单里新增 `screenProviders` 声明、闭集权限新增 `agent.screen.read`、宿主把当前标签的存活视口尾部（不含滚动历史）异步交给插件分类，并把返回值按白名单校验后写入现有 `TerminalAgentMonitor` 观察通道（`source = .foregroundProcess`、`confidence = .low`）。

第一版可以复用现有“一次调用一个 Node 进程”的 Runner，但必须放在后台线程并严格限流：只在屏幕 revision 变化、内置规则返回 unknown、且该 kind 被插件声明时触发，全局最多一个在途请求，同一标签最小间隔 1–2 秒。若实测冷启动延迟或进程开销不可接受，再升级为按插件懒启动、空闲退出的常驻分类进程；常驻是优化，不是第一版的前置条件。

v1 的插件只能改善**已有 Agent 种类**（`claude`、`codex`、`agy`、`willdeep`）的识别，不能引入新的 `TerminalAgentKind`。`TerminalAgentKind` 是闭集枚举，同时被快照 Codable、事件流、侧栏和 MCP 消费；允许插件定义新 Agent 身份需要另一套命名空间与契约变更，不在本方案的最小范围内。

## 现状

```mermaid
flowchart LR
  host[TerminalHostView.sampleAgentForeground<br/>每标签约 1 秒] -->|proc_name| kind[TerminalAgentKind]
  host -->|liveTail 存活视口尾部| screen[屏幕文本]
  kind --> detect[TerminalAgentScreenRules.detect]
  screen --> detect
  detect -->|activity / blockReason| observe[TerminalAgentMonitor.observe]
  observe --> snapshot[TerminalAgentSnapshot]
  snapshot --> badge[侧栏徽标 / MCP get_agent_state]
  integration[显式集成上报] -->|capability| monitor[TerminalAgentMonitor]
  monitor --> snapshot
```

- 采样与识别都在主线程同步完成，`TerminalAgentScreenRules.detect(kind:screen:)` 是纯函数（[TerminalHostView.swift:104](../museterm/TerminalHostView.swift)、[TerminalAgentState.swift:305](../museterm/TerminalAgentState.swift)）。
- 屏幕只读“存活视口尾部”：忽略用户滚动位置，最多 16 个非空行、8192 字符（[TerminalAgentScreenReader.swift](../museterm/TerminalAgentScreenReader.swift)）。
- 观察快照的 `confidence` 最高为 `.low`，15 秒过期；显式集成上报是 `.high`，并且现有状态机拒绝屏幕观察覆盖已绑定上报（[TerminalAgentState.swift:141](../museterm/TerminalAgentState.swift)）。
- 插件宿主是“一次调用一个进程”：清单只读，用户执行命令、AI 生成或录制保存后才拉起 Seatbelt 里的 Node，超时 5 / 2 / 1 秒，响应上限 64 KiB（[TerminalPluginRunner.swift:5](../museterm/TerminalPluginRunner.swift)）。
- 权限是闭集：`palette`、`terminal.fill`、`ai.suggest`、`recording.observe`；文档明确写着“没有 `pty.read`，没有读屏幕”（[PLUGIN_SYSTEM.md:133](PLUGIN_SYSTEM.md)）。
- 插件安装后默认关闭，权限变大要重新确认；不做热重载和自动更新（[PLUGIN_SYSTEM.md:248](PLUGIN_SYSTEM.md)）。

## 推荐的扩展点

### 1. 清单声明

在 `museterm` 字段新增可选的 `screenProviders`。它不是命令，不参与命令面板；只声明“哪些 Agent 种类、用哪个导出函数分类”。

```json
{
  "name": "@example/museterm-agy-detector",
  "version": "0.1.0",
  "type": "module",
  "museterm": {
    "schemaVersion": 1,
    "engines": { "museterm": ">=1.275.0-rc1" },
    "entry": "dist/index.js",
    "displayName": { "en": "AGY screen detector", "zh-Hans": "AGY 屏幕识别" },
    "permissions": ["palette", "agent.screen.read"],
    "commands": [
      {
        "id": "status",
        "title": { "en": "Detector status", "zh-Hans": "识别器状态" },
        "export": "status"
      }
    ],
    "screenProviders": [
      {
        "id": "agy-mcp",
        "kinds": ["agy"],
        "executables": ["agy-tui"],
        "export": "classifyScreen",
        "ruleVersion": 1,
        "priority": 100
      }
    ]
  }
}
```

校验规则（扩展 [TerminalPluginManifest.swift](../museterm/TerminalPluginManifest.swift) 的闭集校验）：

- `screenProviders` 最多 8 项；`id` 复用命令 id 的正则并在插件内唯一。
- `kinds` 只能取 `claude`、`codex`、`agy`、`willdeep` 中已存在的值，去重，至少 1 个；`willdeep` 仍由集成上报负责，插件声明它只允许分类 `.unknown`，不改变现状。
- `executables` 可选，0–8 个，复用可执行名白名单字符（小写字母、数字、`-`、`_`），唯一，不能与内置映射（`claude`、`codex`、`agy`、`willdeep` 及其别名）冲突。它让插件把新的可执行名映射到已有 kind（例如 `agy-tui` → `agy`），但不能创建新 kind；非空时 `kinds` 只能有一项，保证别名映射无歧义。
- `export` 复用导出名正则；同一插件内可以与命令导出同名。
- `ruleVersion` 可选，1–999 的整数，仅用于日志和调试页展示插件自己的规则版本；快照的 `ruleVersion` 仍由宿主规则决定。
- `priority` 限制 0–380，仅用于多个插件声明同一 kind 时的排序；内置规则永远先跑。
- 出现 `screenProviders` 但没有 `agent.screen.read` 权限时直接拒绝安装/加载。
- 现有校验还要求 `commands` 至少 1 条且声明命令必须带 `palette`，所以只做屏幕识别的插件第一版仍要带一条状态命令；若不想保留这个负担，需要单独放宽“必须有命令”的校验，不要在本期顺手改。
- `schemaVersion` 仍为 1，新字段作为可选键加入 Swift 允许键集、TS `PluginManifest` 接口和 JSON Schema 的 `properties`（`additionalProperties: false` 已生效），三处必须同步修改。SDK 升到 `0.2.0-rc1`；`engines.museterm` 要写实现该能力的宿主版本（示例写 `>=1.275.0-rc1`，以实际落地版本为准；注意 `>=1.274.0` 不覆盖 `1.274.0-rc1`）。

### 2. 权限与同意文案

新增第 5 个闭集权限 `agent.screen.read`：

> 读取声明过的 Agent 标签的存活屏幕尾部（最多 16 个非空行、8192 字符）。内容可能包含终端里显示的任何文字，包括你输入时回显的密码、聊天内容和文件路径。MuseTerm 不会把屏幕发给插件以外的任何地方，但插件自己的代码和日志可能保留它。

设置页在安装和权限变大时列出该文案；用户确认前插件保持关闭。该权限不能与 `pty.read` 混用：没有滚动历史、没有完整屏幕、没有按键/鼠标/回车能力。

新增一个闭集权限需要同步改五处，缺一不可（`agent.auto_respond` 同样适用，见 [AGENT_AUTO_RESPOND.md](AGENT_AUTO_RESPOND.md)）：

1. `TerminalPluginManifest.permissions` 闭集（[TerminalPluginManifest.swift:6](../museterm/TerminalPluginManifest.swift)）；
2. `SettingsView.permissionDescription` 的权限说明 switch（[SettingsView.swift](../museterm/SettingsView.swift)）；
3. `en.lproj` 与 `zh-Hans.lproj` 的 `plugin.permission.<id>` 两段文案；
4. 清单校验：出现配套声明字段但没声明该权限时拒绝；
5. 宿主运行时的权限检查：调用前再次确认权限，不能只依赖设置页展示。

另外，现有 `state.json` 只保存 `enabled` 与 `source`，重新加载只重读清单，不比较权限集合；文档承诺的“权限变大再次确认”目前没有持久化依据。启用读屏权限前必须补上权限快照，权限增长时自动禁用并重新征求同意。

### 3. 调用协议

宿主只在以下条件全部满足时调用分类器：

1. 标签是本地 shell，前台进程被识别为插件声明过的 kind；
2. 内置 `TerminalAgentScreenRules.detect` 返回 `.unknown`（已知审批菜单不再走插件）；
3. 屏幕内容 revision 变过，且距上次调用超过最小间隔（每次调用进程的第一版建议 1–2 秒；常驻进程可降到 500 ms）；
4. 该标签没有在途分类请求，且全局没有超过并发上限。

请求（NDJSON JSON-RPC 2.0，复用现有方法名风格）：

```json
{
  "jsonrpc": "2.0",
  "id": 17,
  "method": "screen",
  "params": {
    "protocol": 1,
    "export": "classifyScreen",
    "kind": "agy",
    "screen": "…存活视口尾部…",
    "bounds": { "lines": 16, "characters": 8192 },
    "hostRulesVersion": 3,
    "tab": { "id": "…", "targetKind": "local" }
  }
}
```

返回：

```json
{
  "jsonrpc": "2.0",
  "id": 17,
  "result": {
    "activity": "blocked",
    "blockReason": "approval",
    "confidence": "low"
  }
}
```

宿主校验：

- `activity` 第一版只能是 `blocked` 或 `unknown`；`working`、`idle`、`exited` 一律拒绝。屏幕文本推断“正在工作/空闲”的误报代价高于审批；等审批识别稳定后再单独设计。
- `blockReason` 仅当 `blocked` 时必填，取值 `approval`、`question`、`other`；其他 activity 带 blockReason 直接拒绝。
- `confidence` 只能是 `low` 或 `medium`；宿主最终写入 `.low`，插件不能自报 `.high`。
- 返回值上限 2 KiB；超时按进程模型取 1–2 秒（per-call 第一版）或 250–500 ms（常驻版），超时视为本次无结果。
- 结果写入现有 `observe` 通道：`source = .foregroundProcess`、`reason = .screenApproval / .screenQuestion / .unrecognizedScreen`、`ruleVersion = TerminalAgentScreenRules.version`。不新增快照字段，避免改变 MCP/移动端消费者；插件 id、插件 ruleVersion 与耗时只进宿主日志。
- 结果必须绑定采样时的 `runID` 和屏幕 revision；返回时前台进程或 revision 已变则丢弃。
- 最小代码接缝：`TerminalAgentMonitor.observe` 目前在唯一位置内联调用 `TerminalAgentScreenRules.detect`（[TerminalAgentState.swift:161](../museterm/TerminalAgentState.swift)）。把它改成带默认参数的分类闭包 `classify: (TerminalAgentKind, String) -> TerminalAgentScreenDetection = TerminalAgentScreenRules.detect`，状态迁移与字段赋值不动；内置路径行为完全不变，测试可以注入 fake 分类器。异步插件结果到达后，用同一 `runID`/revision 复核，再以预计算检测调用同一闭包入口。

### 4. 失败与降级

- 插件未安装、被禁用、缺权限、导出缺失、超时、崩溃、返回非法 JSON：一律当作 `.unknown`，内置规则继续工作，不显示错误徽标。
- 单个插件崩溃只停用它自己的分类器；同一会话内不再重试，直到用户在设置里重新加载。
- 分类进程只在存在“前台 kind 已声明且内置规则 unknown”的标签时才调用；per-call 第一版全局最多一个在途请求，常驻升级版最多同时 2 个插件分类进程，其余排队丢弃（建议丢最旧）。
- 屏幕 revision 不变时不调用；窗口不可见时不调用。
- 插件结果不得覆盖显式集成上报；现有 `TerminalAgentMonitor` 的 capability 守卫已经保证这一点，实现时不得绕过。

### 5. 进程模型：先限流复用，再按需常驻

现有 Runner 每次调用都 `Process.run()` + 动态 import，冷启动通常几十到几百毫秒，且 `run()` 同步阻塞调用线程。分类只在“内置 unknown + 屏幕变化 + 已声明 kind”时触发，不需要每秒对每个标签都跑，所以第一版可以复用现有路径：

- 在后台队列调用 `TerminalPluginRunner.run`，新增 `screen` 方法分支，超时 1–2 秒；绝不从主线程采样点同步调用。
- 全局最多一个在途分类请求，同一标签最小间隔 1–2 秒，屏幕 revision 不变不重复调用。
- 失败、超时、崩溃都静默回退内置结果；一次失败后对该插件退避 30 秒，避免反复起进程。

如果实测冷启动让徽标出现明显延迟，或进程数/CPU 不可接受，再升级为常驻模式：

- 同一份 Seatbelt 配置、同一组环境变量（`HOME`/`TMPDIR` 指向临时目录、无网络、无钥匙串、无工具桥）。
- 启动参数仍是 `node --input-type=module -e <bootstrap>`，bootstrap 只多一个循环：逐行读 stdin，按 `id` 回写一行 stdout；未知方法回 `-32601`。现有 Runner 的请求 id 恒为 1、只取第一条换行，不能直接复用为多请求协议。
- 宿主侧新增 `TerminalPluginScreenSession`：按插件 id 持有 `Process` + 写端 + 读端；请求带自增 id，250–500 ms 超时；进程退出或协议错乱时销毁并记录一次错误。现有 `run()` 在收到结果后还会无 deadline 地 `waitUntilExit()`，常驻实现必须自己管理进程生命周期，不能照搬。
- 该进程只接受 `screen` 方法，不能借它执行 `command` / `suggest` / `recording`，避免把长驻进程变成通用执行入口。

### 6. 调试与热更新

- 继续不做代码热重载。设置页“重新加载”只重读清单；权限变大再次确认。现已提供显式的“重新加载”按钮（`TerminalPluginStore.reload()` 只重读清单，不执行代码）。
- 新增“用当前屏幕测试”按钮：对当前标签的存活尾部调用一次分类器，显示返回 JSON、校验结果和耗时；不写终端，不产生快照。
- 日志只记插件 id、kind、耗时、结果枚举、错误类别；不记屏幕文本、不记插件 stderr 负载。
- 提供一个仅供开发的 CLI 子命令（例如 `museterm-plugin screen --tab <id> --plugin <id>`）读取同一条路径，方便不开界面时复现。

## 复用与新增

| 能力 | 复用现有 | 必须新增 |
| --- | --- | --- |
| 清单读取与版本门禁 | `TerminalPluginManifest.read/validate`、`engines.museterm` | `screenProviders` 字段与校验 |
| 安装、启停、权限同意 | `TerminalPluginStore`、`enabledPlugins(with:)`、设置页既有流程 | `agent.screen.read` 权限与文案 |
| 沙箱 | `TerminalPluginSandbox.profile` 原样复用 | 无（除非要单独限制屏幕进程） |
| 进程与协议 | JSON-RPC 2.0 帧、Seatbelt 启动方式、响应上限思路、现有 per-call Runner | `screen` 方法分支、后台限流调度、结果校验；常驻 session 为可选升级 |
| 异步调度 | 无（采样与 detect 都在主线程同步） | 后台分类队列、每标签/revision 去重、全局并发上限、失败退避 |
| 屏幕读取 | `TerminalAgentScreenReader.liveTail` | 无（复用同一份存活视口尾部） |
| 状态机 | `TerminalAgentMonitor.observe`、`sameEvidence`、过期与去重 | `classify` 闭包参数（默认内置 detect），异步结果按 runID/revision 复核 |
| 结果模型 | `TerminalAgentScreenDetection`、现有 activity/blockReason/reason 枚举 | 白名单校验与 confidence 上限 |
| SDK | `npm/museterm-plugin` 的类型与 JSON Schema | `screenProviders` 类型、`classifyScreen` 入参/返回值类型，版本升到 0.2.0-rc1 |
| 调试 | 设置页插件列表、宿主日志 | “用当前屏幕测试”按钮与开发 CLI |

## 示例插件

`@example/museterm-agy-screen`（源码：<https://github.com/niuwoai/museterm-plugin-agy-screen>）声明 `kinds: ["agy"]` 和 `agent.screen.read`，识别 `Allow calling this tool?` 菜单。编译结果通过索引仓库的 `plugins/@example/museterm-agy-screen/` 分发；截图正负例测试在插件仓库的 `npm test`。安装并启用后，设置页的“用当前屏幕测试”或 `museterm plugin screen --plugin @example/museterm-agy-screen` 可以直接查看分类器结果。

## 风险

- **屏幕内容泄露**：存活尾部可能包含回显中的密码、聊天正文、MCP 工具参数、`env`/`cat .env` 输出。现有 `TerminalSecretBoundary.redact` 是尽力而为，识别不了 `AWS_SECRET_ACCESS_KEY`、`MYSQL_PWD`、任意高熵串或 Base64；同意文案不能暗示已脱敏。真正的缓解手段只有：只给存活尾部、只在声明 kind 上调用、明确 opt-in、沙箱禁止网络和保险箱。
- **冷启动**：per-call 第一版每次可能增加 100–300 ms 和进程/fd 开销。缓解：native-first、只在内置 unknown 时调用、每标签 1–2 秒最小间隔、全局单飞、失败退避。实测不可接受时再上常驻进程。
- **坏插件误报**：插件可能把普通日志判成审批。缓解：低置信度、native 结果优先、唯一选中项与 affirmative/rejection 仍可由宿主二次校验；插件结果永远不能触发输入、确认或租约动作。
- **权限增长未重新确认**：现有 `state.json` 不记录权限快照，文档承诺的“权限变大再次确认”尚未实现；开读屏权限前必须补上。
- **新 Agent 身份仍要改宿主**：v1 只能把新可执行名映射到已有 kind，不能新增 `TerminalAgentKind`；真正的全新 Agent 仍需宿主枚举与契约变更。

## 被否决的方案

1. **在 Swift 进程内跑 JavaScript**：需要嵌 jiti/QuickJS，插件获得进程内权限，违背现有“插件在进程外”的边界。不做。
2. **每个标签每秒拉起一个进程**：延迟和进程数不可控，且会与命令面板的 Runner 争抢。第一版只在 native unknown + 屏幕变化时限流调用；若仍不可接受，改常驻进程，而不是提高调用频率。
3. **让插件直接返回整屏状态并替代内置规则**：任何插件回归都会让已知 Agent 的徽标失效。内置规则保持第一优先级。
4. **新增 `pty.read` 权限**：范围过大，等于把滚动历史和完整 PTY 交给插件。`agent.screen.read` 只给存活视口尾部。

## 分期与验收

- **P0（已交付）**：内置规则 v3 + 存活视口尾部修正，覆盖 agy MCP 工具审批；不含任何插件执行路径。
- **P1（已交付）**：清单 `screenProviders` + `agent.screen.read` 权限 + SDK 类型 + 设置页同意文案 + 权限增长重新确认。验收：缺权限的清单被拒绝；权限变大自动禁用并重新确认，设置页显示“权限已变化”提示；旧 `state.json` 没有权限快照时，除 `agent.screen.read` 外按当前权限一次性 grandfather，声明读屏权限的旧插件直接回到关闭状态，必须重新确认。
- **P2（已交付）**：后台限流分类入口（复用 per-call Runner）+ 结果白名单与降级。验收：插件超时/崩溃时内置规则结果不变；集成上报不被覆盖；单标签最多一个在途请求；采样主线程不被阻塞。实现细节：内置结果优先；只在内置 `unknown`、屏幕变化、前台 kind 已声明时调用；每标签 1.5 秒最小间隔、全局单飞、失败退避 30 秒；结果缓存 15 秒，同一屏不重复起进程；只接受 `blocked`/`unknown` 与 `low`/`medium` 置信度，宿主写入 `.low`；可执行名别名在未识别时映射到已有 kind。
- **P2.5（已交付）**：常驻 screen session 已接入：按插件/Node/沙箱路径复用长驻 Node，只接受 `screen` 方法；首个请求 2 秒启动超时，后续 0.75 秒；空闲 30 秒退出；进程退出或超时会移除会话并回退内置规则。测试覆盖进程复用、超时清理与空闲退出。
- **P3（已交付）**：设置页“用当前屏幕测试”按钮 + 开发 CLI + 日志脱敏检查。验收：日志与错误信息不包含屏幕文本；调试结果只包含 activity/blockReason/confidence/reason/耗时。实现细节：调试入口绕过生产限流、直接调用同一个 `screen` 导出，但不写 Agent 快照；CLI 是 `museterm plugin screen --plugin <包名> [--tab <id>]`，只允许已配对的本地 CLI，MCP scoped token 和移动端不可用；日志只记插件 id、kind、结果枚举、耗时和错误类别。

## 待决定

1. 是否接受把存活屏幕尾部交给不可信插件（即使有明确同意文案）。这是产品与安全取舍，不是实现细节。
2. 是否接受插件分类器带来的额外 Node 进程开销。第一版是限流的 per-call 进程；若不可接受，需要决定是否投入常驻进程。若不接受任何进程开销，插件化只能做到“手动触发的诊断”，无法参与每秒状态识别。
3. v1 是否只允许插件改善已有四种 Agent 的识别。若要允许插件接入全新 CLI（例如一个新的 TUI Agent），需要先设计命名空间化的 Agent 身份并改动 `TerminalAgentKind`、快照、事件、侧栏与 MCP 契约，工作量远大于本方案。
