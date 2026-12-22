# MuseTerm

**专为 AI 时代打造的 macOS 终端——快捷录制、多 Harness 管理、连按 Ctrl 出命令、会话隧道，一个都不少。**

MuseTerm 是一个轻快的 macOS 多标签终端应用，使用 SwiftUI 构建，SwiftTerm 提供终端内核。它不只是另一个终端模拟器：当你在多个 AI Agent 之间切换、在多台服务器之间跳转、在重复操作和临时命令之间反复横跳时，MuseTerm 把那些真正卡你的环节逐个解决掉。

> A lightweight macOS multi-tab terminal built for the AI era. Decoupled UI and background runtime for zero-disruption upgrades that keep all tabs and sessions alive, quick-record shortcuts, multi-agent sidebar with live status, double-Control AI command assist, session tunneling through nested SSH hops, rz/sz file transfer, and MCP-based AI takeover — all in one native app.

## 视频介绍

[![MuseTerm 视频介绍：你和 AI 的共生终端](https://img.niuwoai.com/mac-apps/media/MuseTerm-MCP-poster.jpg)](https://img.niuwoai.com/mac-apps/media/MuseTerm-MCP.mp4)

点击上方封面图或直接播放：**[观看 MuseTerm 1 分钟高清介绍视频（1080p MP4）](https://img.niuwoai.com/mac-apps/media/MuseTerm-MCP.mp4)**

- `00:00` 开场：MuseTerm · 你和 AI 的共生终端
- `00:09` **01 MCP 调度**：把已登录的终端标签交给 AI 操作，输入锁与一键解锁接管
- `00:37` **02 手机接续**：Mac 扫码配对 Android WillDeep，手机端查看与操控终端
- `00:54` **03 运维工具**：侧栏 `rz/sz` 文件传输与会话运维能力
- `01:04` 获取 MuseTerm

## 杀手锏

### 1. 快捷录制 + rz/sz 传输 + 会话隧道

运维和开发日常有三件事最烦：重复操作要一遍遍敲、文件传不上去、深层内网服务够不着。

- **终端录制捷径**：录制当前终端输入，一键回放，保留原始延迟。支持触控 ID 验证、禁止 AI 回放、JSON 编辑和标签分组。敏感输入用 AES-GCM 保护，JSON 只保存引用。
- **rz/sz 文件传输**：侧栏直接上传/下载，自动检查远端 lrzsz 依赖，传输进度实时显示。不再因为忘装 lrzsz 而中断工作流。
- **会话隧道**：手工 SSH 跳到二跳、三跳服务器后，一键把本机 `127.0.0.1` 端口转发到最深层内网的 MySQL、PostgreSQL、Redis 或任意 TCP 服务。优先自动上传 Go 静态助手，Python 3 回退。右侧检查器实时显示路由、流量和连接明细。

![MuseTerm 新版主界面：项目侧栏与终端](docs/media/museterm-overview.png)

### 2. 多 Harness / Coding Agent 统一管理

你同时在跑 Claude Code、Codex、WillDeep——它们各自在哪个标签、什么状态、有没有在等你回复？MuseTerm 的侧栏就是这个问题的答案。

- **左侧标签栏实时显示当前 Agent 身份**：品牌图标 + 运行/等待/退出状态标记，悬停可见完整名称和识别依据。标签行显示 shell 短标（zsh/bash/fish），环境标记区分 DEV/STG/PROD。
- **会话标题一眼看清**：本地显示当前目录名，SSH 保留 `user@host`，Agent 任务名可悬停查看。
- **待处理提醒不遗漏**：Agent 需要你回答或审批时，侧栏红点 + 通知联动。已查看的问题保留到明确继续工作，不会因为你瞥了一眼就消失。普通命令失败、长任务完成、进程退出也在同一列表聚合。[会话事件与 Agent 集成](docs/AGENT_STATE_EVENTS.md)

### 3. 手机端控制终端，跨标签分配会话

用已配对的兼容版 WillDeep Android，通过公网或局域网连接 Mac 上的 MuseTerm，按「1 个标签 = 1 个会话」查看各终端及 Agent 状态。

- **跨标签查看与切换**：手机上决定当前盯哪个标签、跟哪个会话继续聊，不必守在电脑前。
- **自然语言操控**：在 Mac 设备卡片开启「允许新建终端标签」和「允许对话操控终端标签」后，手机端可通过 WillDeep 中枢新建本地 Shell 标签，并用自然语言操控对应标签（切换目录、启动 `agy` / `codex` / `claude` / `willdeep` 并持续对话）。
- **权限按设备隔离**：终端输入与新建均不随扫码自动授予；密钥库、快捷方式、SSH 配置启动与鼠标事件保持隔离。旧局域网模式的查看、发送与新建仍由 Mac 按设备独立授权。

Mac 本机也支持把运行中的标签分离为**无边框悬浮面板**，进程保活，可置顶、收回主窗口或关闭——一边盯编译输出，一边跟 Agent 对话，不必挤在同一个窗口里。

[移动端接入说明](docs/MOBILE_LAN_CONTINUATION.md)

### 4. 连按两次 Ctrl：下方浮出 AI 命令辅助

终端里连按两次 `Control`，下方浮出 AI 辅助输入条。用自然语言说需求，MuseTerm 会结合当前目录、SSH 目标、用户和 shell 环境，生成最多两条可直接填入的命令候选。

例如输入「查找大于 20M 的文件」，就会得到对应的 `find` 命令，并附带解释与风险等级；点「填入当前终端」只写入文本、不自动回车，执行权始终在你手里。可在设置 › 行为改为双击 `Shift`，或关闭该快捷键。

### 5. AI 操作终端：你登服务器，AI 执行操作

通过 MCP 协议，AI Agent 可以读取终端内容、接管指定标签并执行命令——而整个过程在 MuseTerm 中**全程可见**。

典型场景：你 SSH 登录到服务器，AI Agent 在同一个标签里执行部署、跑测试、查日志；遇到需要输入密码、确认高危命令等敏感操作时，AI 把控制权交回给你，你点一下「解锁并接管输入」就能接手。解锁只收回输入权，不会终止已经运行的命令。

- **接管期间显示输入锁**，避免人工按键与 AI 输入混在一起
- **AI 可主动释放控制权**，也可以由人工随时解锁
- **120 秒无输入自动释放**，长任务可续租
- **写入默认关闭**，需逐客户端 Keychain 授权，授权可随时撤销
- **所有操作写入本地审计日志**，权限 0600

详见下方 [与 AI 共用一个终端](#与-ai-共用一个终端) 章节。

### 6. 密钥管理：AI 拿不到明文

MuseTerm 内置密钥管理，**模型永远接触不到受管密钥的明文**。

- **生成与存储**：在「设置 › 自动化 › 密钥」生成或导入密钥，保存在独立的 macOS Data Protection Keychain，禁止同步，仅本机设备可访问。
- **引用隔离**：密钥以 `muse-secret-ref:<uuid>` 引用，CLI/MCP 只能获得引用，没有任何工具可将引用兑换成明文。AI 拿到的永远是一个定位符，不是凭据。
- **写入拦截**：普通终端工具和 MCP 的写入入口在落盘前检查明文，检测到疑似凭据时拒绝请求，不回显原值。
- **读取脱敏**：屏幕快照、命令输出在交给 AI 工具层之前先做脱敏投影，常见的 token、API Key、URL 凭据和私钥块都会被遮蔽。

[密钥读写边界](docs/MUSETERM_SECRET_BOUNDARY.md)

### 7. 界面与 Runtime 分离：升级不断线，标签与会话全保留

普通终端一升级就要重启整个应用，跑了一半的构建、开了半天的 SSH 跳板、正在干活的 AI Agent 全得重来。MuseTerm 把**前端界面（UI）**和**后台终端 Runtime（守护进程）**彻底拆开：

- **独立 Runtime 托管会话**：终端的 PTY、本地 Shell、SSH 连接和运行中的任务全部由独立的后台 `museterm-runtime` 持有，不随界面窗口一起生灭。
- **只升界面、不动内核**：升级 MuseTerm 时只替换前端界面应用，不为对齐版本号而强杀或重启正在运行的后台 Runtime。
- **重开界面即无缝接回**：退出并重新打开新版界面后，所有标签页、分屏布局、输出上下文、SSH 会话和正在跑的 Agent 全都原封不动在现场；只有你明确关闭标签或分屏时，才会结束对应进程。

[升级与终端会话保留说明](docs/UPGRADING_QTERM_RUNTIME.md)

## 与 AI 共用一个终端

通过 MCP 连接 Claude Code 等 AI 工具，读取终端内容、接管指定标签并执行命令。执行过程在 MuseTerm 中可见，你也可以随时点击「解锁并接管输入」，收回键盘控制权。

![MCP 接管终端、运行测试，再由人工解锁恢复输入](docs/media/mcp-ai-takeover.gif)

演示顺序：**接管指定终端 → 运行 Ruby 示例测试 → 人工解锁 → 继续键盘输入**。GIF 由真实应用窗口录屏转换而来，使用脚本驱动产品自带的 MCP 工具桥；未调用模型，也未模拟 Claude Code 的回答。[观看 MP4](docs/media/mcp-ai-takeover.mp4) · [素材说明](docs/media/README.md)

![AI 接管状态及人工解锁按钮](docs/media/ai-input-lock.png)

接管期间，目标终端显示输入锁，避免人工按键与 AI 输入混在一起。解锁只收回输入权，不会终止已经运行的命令；AI 也可以主动释放控制权。

### 接入 Claude Code

1. 打开 MuseTerm 的「设置 → MCP 与命令行」，点击「安装 CLI」。
2. 在终端注册 MCP 服务：

   ```bash
   claude mcp add --transport stdio --scope user museterm -- "$HOME/.local/bin/museterm" mcp
   ```

3. 在 Claude Code 中执行 `/mcp`，确认 `museterm` 已连接。`--scope user` 让当前用户的所有项目都能使用这个连接。
4. 如需 AI 输入命令，在 MuseTerm 同一设置页开启「允许已配对客户端写入」，再点击「配对 museterm CLI」。

可以给 Claude Code 这样的任务：

> 使用 MuseTerm MCP，先查看标签列表并读取演示终端，确认目标后接管它；运行 `pwd` 和 `git status --short`，读取结果，最后释放控制权。不要操作其他标签。

MCP 的基本调用顺序是 `help` → `list_tabs` → `read_screen` → `takeover_tab` → `send_text` / `send_key` → `release_tab`。接管及后续操作须使用同一个明确的标签 UUID，并保持在同一个 MCP 连接中。长任务可调用 `renew_tab_control` 续租；120 秒没有成功输入或续租会自动释放。

需要操作支持鼠标的 TUI 时，可在接管后调用 `send_mouse(tab, column, row, button)`；`column` 和 `row` 是从 1 开始的终端单元格坐标，`button` 可选 `left`、`middle` 或 `right`，默认为 `left`。目标 TUI 必须已启用鼠标跟踪，并且 MuseTerm「设置 → 行为 → 转发鼠标报告」已开启。X10 编码最多表示第 223 列/行，超出时工具会明确报错；SGR-pixel 模式按目标单元格中心发送像素坐标。此工具发送终端鼠标报告，不移动或点击 macOS 系统指针。

其他支持 stdio MCP 的客户端也可以将 `$HOME/.local/bin/museterm` 配置为命令、`mcp` 配置为参数。Agent 状态与待处理事项的说明见 [会话事件与 Agent 集成](docs/AGENT_STATE_EVENTS.md)。

## 核心能力

- **多标签终端**：快捷键新建、切换和关闭标签；`Cmd+1` 到 `Cmd+9` 直达，`Cmd+Shift+[` / `]` 前后切换。
- **项目分组与分屏**：水平/垂直分屏，独立焦点、比例调整、移动及恢复；侧栏宽度 220–420pt 可拖动保存。
- **界面与 Runtime 分离（无感升级保活）**：终端 PTY 由独立后台 Runtime 托管，只升级前端界面不重启内核，退出并重开新版界面后所有标签、分屏与会话原样保留；WillDeep 原生状态、待处理与 CLI/MCP 等待共享同一会话身份。
- **原生内联图片**：Kitty Graphics Protocol、iTerm2 Inline Images 与 Sixel，每标签缓存预算可配。
- **图片与 Markdown 侧栏预览**：独立窗口、缩放、源码切换，提供 `museterm preview` / MCP 入口。[使用说明](docs/MEDIA_PREVIEW.md)
- **SSH 主机管理**：多跳、独立密钥、连接后启动命令；从 `~/.ssh/config` 导入 Host 条目，支持 Include 展开和 glob 匹配。
- **悬浮终端面板**：运行中标签可分离为无边框悬浮面板，进程保活，置顶/收回/关闭。
- **命令搜索与诊断**：结构化命令块、失败命令首条诊断行、`risk:dangerous` 等过滤 token，支持 AI Explain。
- **任务与端口面板**：本机监听端口扫描、进程搜索、PID 详情、端口扫描/进程列表/SIGTERM/SIGKILL 填入终端。
- **AI 自然语言命令辅助**：终端内连按两次 `Control`，下方浮出输入条；用自然语言描述目标（如「查找大于 20M 的文件」）生成命令候选，展示上下文、解释与风险等级，仅填入不自动执行。
- **Runbook 导出与回放**：命令块生成 Markdown，参数化回放脚本，脱敏输出，逐步确认。
- **40 款皮肤**：Catppuccin、Tokyo Night、Rosé Pine、Gruvbox 等，ANSI 16 色随皮肤联动。
- **安全确认**：多行粘贴确认、高危命令规则、右键选区菜单（复制/转义/AI 解释）。
- **CLI/MCP 工具桥**：默认只读，写入需逐客户端 Keychain 授权；AppleScript 支持标签操作与同步执行。
- **自动更新**：Sparkle 2 签名 appcast。

## 运行

1. 打开 `museterm.xcodeproj`
2. 选择 `museterm` scheme
3. 在 Xcode 中运行

## 常见操作

如果关闭运行中标签时勾选过「以后不再询问」，本机偏好会保留这个选择。要恢复关闭确认弹窗，可以运行：

```bash
defaults delete im.some.museterm terminal.skipRunningTabCloseConfirmation
```

## 版本

当前版本：`v1.274.4`

从旧版升级及现有会话保留方式见 [升级说明](docs/UPGRADING_QTERM_RUNTIME.md)。

会话事件、Agent 状态、待处理聚合与 CLI/MCP 条件等待见 [使用说明](docs/AGENT_STATE_EVENTS.md)。
