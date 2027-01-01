# MuseTerm 架构

> 当前版本：v1.307.0（Build 499） · 官网 v1.307.0-rc2

官网统计在同意后校验活动参数。Umami 接收规范路径和重建的 UTM，GA4 使用规范页面地址和独立的活动字段。浏览器按标签页限时保存已核准的活动标签，拒绝时清除。首页实验分组独立于渠道。

termBot 只从用户输入识别直接检查请求。Swift 的 `TerminalInspection` 校验插件来源、权限、完整命令、标签 UUID、进程代次、环境、输入修订和 Shell 身份。自动检查经过工具输入队列，手动建议经过原生确认后只填入一行。

`TerminalInspectionCapture` 仅在匹配的提交后接收终端字节，按 Shell 集成标记截取输出、过滤控制序列并脱敏。Bash 使用提交和结束标记，Zsh 还核对开始命令。结束事件唤醒等待的 Worker，编辑、交互、会话变化或超时终止跟踪。

termBot 的 WebView 使用随插件打包的 markdown-it 解析回复。`web/markdown.js` 根据解析结果创建 DOM 节点，禁止解析原始 HTML、链接和图片。流式更新合并渲染，完成后用 Worker 返回的全文重新解析，只有起始行和命令内容均匹配的顶层代码块能显示对应的命令卡片。

termBot 的 Worker 在当前对话内保存单个讨论目标的 UUID、类型、环境和当时选中的标签 UUID。明确指定的操作优先。`followUpReference` 将「这里」解析为发送时唯一选中的标签，将「刚才那个标签」解析为最近讨论的 UUID。其他追问要求选中状态与讨论时一致。读取前核对目标身份，切换目标后按上下文隔离问答历史。清空上下文或移除最后一个附加项时解除关联，直至再次选择或切换标签。

`PluginSidecarMount` 将同一个 `NSHostingView` 在主窗口侧栏和独立 `NSWindow` 之间移动。每个面板保留自己的宿主连接，分离时单独跟踪窗口可见性和焦点。切换容器不重启 Worker 或重新加载 WebView。停靠时恢复原侧栏宽度，关闭窗口、停用插件时清理窗口登记。

插件侧栏共用 `PluginSidecarSessionBody` 标题栏。`PluginSidecarMenuAction` 按面板类型决定「更多操作」菜单项。纯网页使用重载标识重建 WebView，带进程的插件重启时校验进程和管道归属，丢弃上一进程的残留输出。

termBot 的 `tab-intent.js` 只解析用户在聊天框提交的请求。Worker 按宿主标签列表解析序号，将操作绑定到 UUID。组合请求在切换后复查选中状态、类型和环境，再读取指定目标。重名时暂存原问题和候选，用户确认后复查目标再继续。WebView 根据 `context` 消息同步附加项。终端片段中的 `tabNumber` 表示窗口内的位置，`T1` 等代号只表示本次上下文中的顺序。

termBot 的标签和模型选择器共用 `finishSelection()` 收起弹窗并恢复输入焦点。已选标签和用户草稿独立于弹窗可见状态。见[侧栏选择器交互规范](docs/PLUGIN_SYSTEM.md#侧栏选择器交互规范)。

termBot 的模型菜单通过 Worker 调用 `host.ai.listModels(provider)`。宿主使用与聊天相同的服务地址和凭据查询模型，只向插件返回模型名。WebView 在内存中保存面板选择，Worker 在发送前检查服务商和模型 ID，按服务商隔离对话历史。

termBot 作为独立的 WebView 插件随应用打包。Worker 负责本地标签指令、上下文选择、对话历史与待确认命令。通用宿主接口按权限和 UUID 操作当前窗口的标签，模型只接收临时代号和用户选择的脱敏片段。WebView 提交建议编号，Worker 查回命令并核对目标。Swift 在原生确认后重新校验目标与环境，仅向终端发送单行命令字节。

使用统计由 `UsageLedger` 管理。本版 `UsagePolicy.detailedReporting` 固定关闭。启动时清除详细事件与旧版详细授权，仅保留单独授权的一次性安装队列及删除能力。发送前仅放行单条来源未知的安装事件或删除请求。系统地区仅在用户展开说明时本地显示，不证明所在地，不参与授权，不进入请求。当前没有通过核验的默认计数地区。

`TerminalShortcutSection.shortcutRow` 为指纹图标保留 20 点宽度，使用弹性高度对齐标题和标签的整体中心。身份验证条件和其他状态图标保持不变。

`TerminalPluginHostBridge` 校验插件权限与面板归属。`PluginSidecarHostManager` 按插件和面板标识维护会话、宽度偏好与生命周期状态。宿主把状态变更分发给 Worker 和 WebView，右侧面板与终端共享窗口的可用宽度；`@niuwoai/museterm-plugin` 的 TypeScript 类型、JSON Schema 与清单校验与宿主对齐，允许静态本地 HTML `webview` 侧栏省略 `entry` 与面板 `export`，仅在声明聊天面板、面板导出函数或 Worker 能力时要求 `entry`。

`TerminalWorkspace.swift` 按项目布局的侧栏行切换标签，同一分屏只选当前焦点。桌面挂件把命中范围上报给宿主，宿主按屏幕坐标切换窗口鼠标穿透，拖动期间保持鼠标归属。

Ops 授权使用 [Creem 客户端许可接口与订阅服务](docs/ops/CREEM.md)。Mac 从包内读取公开商品配置，直连 Creem 验证授权和设备。独立 Node 服务接收签名事件并按许可证 ID 映射当期权益，通过 `X-App-Version` 返回与客户端源码一致的版本号。服务不使用商户 API 密钥。

OpsDashboard 根据历史和当前主机身份汇总状态。OpsIncidentBook 按来源和指标跟踪未恢复问题，与调度状态一同原子保存。OpsSubscription 管理本机试用和设备订阅，OpsLicenseAPI 负责托管许可证验证。授权信息留在钥匙串，计划和品牌保存时检查额度。详见[运维总览与订阅](docs/ops/DASHBOARD.md)。

MuseTermEntry 根据启动参数选择 SwiftUI 或 OpsBackground。后者由应用包内的登录代理按分钟启动，取得 OpsLease 独占锁后读取本机状态，按相同的 SSH 批准规则执行到期计划，等待历史与通知队列完成后退出。前台持锁期间代理直接退出。OpsRoute 仅将渠道类型与随机引用写入配置，按客户分隔钥匙串条目。OpsBrand 保存报告外观，渲染时使用任务局部语言资源，自动 HTML 不包含模型输出。

MuseTerm 是 macOS SwiftUI/AppKit 应用。SwiftTerm 负责终端渲染；独立 Runtime 可以持有 PTY、会话和回放，让关闭界面不必终止终端进程。Runtime 的升级与兼容边界见 [运行时升级](docs/UPGRADING_QTERM_RUNTIME.md) 和 [事件与等待契约](docs/RUNTIME_EVENTS_WAIT.md)。产品功能及 CLI 分发见 [产品概览](PRODUCT_OVERVIEW.md)。

## 自动化剧本与健康检查

每个 TerminalWorkspace 持有一个 OperationsRun。确认页把目标和展开后的步骤固定为 OpsPlan。TabOpsTransport 复用终端的审批和写入路径，PlaybookChannel 在会话内核对写入回执、步骤标识、退出码和 Shell 身份。每台主机只有一个在途步骤。OpsHealthSelection 将勾选的模板和经过校验的证书路径编译成固定探针。OpsMetric 按类型验证数值并确定单位与复核条件。导出只使用模板说明、受限读数与状态。详见[执行契约与验收](docs/ops/NATIVE.md)。

OpsHistory 在多个窗口之间共享，通过独立 actor 读写版本化 JSON。OpsSnapshot 只保留类型化指标、状态和匹配标识。OpsComparison 以主机配置 ID、连接指纹、指标和证书范围关联记录。OpsAnalysisRequest 仅从已筛选的异常构造模型输入。OpsDelivery 在本地生成单文件 HTML，由禁用脚本的 WebKit 预览和打印。详见[历史与报告的数据边界](docs/ops/HISTORY.md)。

OpsAutomation 作为应用级调度器，在首个工作区出现时接入共享历史和通知协调器。计划仅接受 OpsHealthSelection 的内置探针。触发前先将本次占用标记与下一时点一起写入 automation-v1.json。OpsScheduledTransport 为每台主机启动独立无交互 OpenSSH 连接，通过受限 Bash 输入传递检查命令，逐条核对步骤 ID 和读数。计划之间串行，同一计划复用 OperationsRun 的并发上限与取消机制。手动和定时巡检共用 OpsHistory，按已选客户 ID 隔离比较基准。详见[调度和异常处理](docs/ops/AUTOMATION.md)。

## 技能指南

`MuseTermSkillGuide` 统一维护应用界面、命令行和 MCP 的指南内容。HTTP MCP 在初始化时返回应用版本和使用说明，并按当前身份筛选可用工具。查看帮助不增加终端访问权限。

## 自动化剧本

Issue #118 的首版自动化剧本复用录制捷径区域的 SwiftUI 入口，但使用独立 `TerminalAutomationPlaybook` 契约和 `TerminalAutomationPlaybookStore` 持久化。剧本包含步骤、变量和目标引用，SSH 目标只保存 Profile UUID 或未匹配的主机名，不保存身份文件内容、密钥、Token 或受保护输入。剧本文件位于 `~/Library/Application Support/MuseTerm/Automation/playbooks.json`，写入时创建 `0700` 目录和 `0600` 文件。

编辑器支持自然语言生成草稿、手动调整步骤、风险预览、格式/目标校验、显式运行和受限 Ansible YAML 导入/导出。生成结果先经过 JSON 解码与本地校验，不直接执行。运行器将剧本转换为短期 `TerminalShortcut`，通过 `TerminalSession.playShortcut` 向当前终端或多个 SSH Profile 会话发送步骤，并复用既有终端输入队列和命令风险分析。风险等级为会修改状态、高风险或影响未知的步骤，以及 production 环境目标，必须先经过用户确认。

当前契约明确不等待每个远端命令的真实退出码，不产生运行历史，不提供取消/重试/滚动发布，也不执行 Ansible 子进程。后续若扩展这些能力，应增加独立运行状态、每目标/每步骤结果、取消信号、等待协调和统一的 CLI/MCP/UI 执行入口，不能把 `SessionTunnel` 或 SSH `ProxyJump` 误当作多主机编排。

### 剧本草稿的来源和权限

- 编辑器独立持有 `TerminalAutomationPlaybookAssistant`。它支持在编辑界面切换 AI Provider 与模型并按服务商发现可选模型，同时用于自然语言生成草稿与基于已填步骤生成剧本用途；草稿生成只附加当前目标适用的 shell 类型，多目标或未知终端使用通用 POSIX 提示。流式客户端检查剧本回复的结束原因，取消或关闭编辑器后丢弃迟到的结果。模型不能改动选中的目标。
- stdio 和 HTTP 的 `submit_playbook_draft` 共用 `PlaybookDraftTool` 的 JSON Schema。两者都走工具桥写入开关、身份验证、请求有效期及敏感内容检查。受限令牌需 `playbook.draft`，移动控制客户端无此入口。工具不读取终端或枚举 SSH 主机，也不需要终端控制租约。
- 两种传输在写入工具桥请求文件前都会检查敏感变量名和嵌套字段。stdio 按共享 Schema 检查字段和类型，HTTP 用 `PlaybookDraft` 校验外部参数，校验失败返回 `isError` 工具结果。HTTP 请求结束、取消或超时时清理尚未处理的请求和响应文件。
- `PlaybookDraft` 在本地校验两类输入。内置 AI 只转换安全整数范围内的数字和布尔值，MCP 的变量值只接受字符串。仅接受新草稿，不允许调用方指定本地文档 ID。单份输入上限 256 KiB，MCP 最多 64 个目标。主机名在审阅时按唯一匹配解析，缺失或歧义会阻止运行。运行器先记录原选中的终端，再按配置 ID 去重并打开 SSH 标签，避免切换标签改变本次执行目标。
- `TerminalToolBridge` 持有内存中的 `PlaybookDraftInbox`，最多 8 份。侧栏折叠期间仍可接收，满时拒绝新增，退出时清空。响应不回传草稿内容。审阅窗口只允许测试和保存，保存成功才移出待审阅列表，之后由用户显式发起运行。

## 移动接入生命周期与标签目录

移动接入由 App 级 `MobileLANGatewayManager` 管理。用户意愿（`mobileLAN.accessRequested`）、连接方式和防闲置睡眠偏好分别持久化；启动时仅在用户意愿仍开启时恢复探测与网关，异常退出按有上限的指数退避重试，关闭开关清除授权代次并停止子进程。启用时关闭终端窗口只隐藏窗口，保留工作区与工具桥。完整决策见 [移动接入续启与标签目录](docs/decisions/2026-12-07-mobile-continuity.md)。

标签目录由已认证的网关连接通过 `push_tabs` 推送最小投影（标签 UUID、标题、运行状态、选择状态、Agent 类型/活动），手机专用 MCP 在 `capabilities.experimental.museterm_terminal_tabs` 中声明 `list_tabs` / `create_mobile_tab` 能力；`create_mobile_tab` 不在模型可发现工具清单中，Mac 再次校验手机身份与设备授权，只能在用户主目录创建系统 Shell，稳定 UUID 避免重复创建。网关运行时 token 走 0600 临时文件与内存授权，不依赖 Login Keychain ACL。发送终端文本、按键、接管及普通 WillDeep 会话历史均未开放。

## 发布质量检查

GitHub Actions 的 Release Checks 仅执行 Ruby 元数据／标签检查与回归测试，以 `contents: read` 运行并上传 JSON／Markdown 报告。PR 校验 head 树；历史标签手动检查由默认分支校验器读取独立标签检出，校验版本全等、干净树和默认分支祖先关系。签名、公证、安装包上传、appcast 和 GitHub Release 继续由 new83d 唯一发布引擎处理，CI 不持有发布凭据或写入 Release。操作说明见 [发布说明](docs/RELEASING.md)。

## 分支策略

MuseTerm 只维护 `main`：功能、修复、文档与发布准备均通过 feature 分支 + PR 合入 `main`；`develop` 停止接收提交，仅在需要时快进到 `main`。详见 [分支策略](docs/BRANCH_POLICY.md)。

## 文件传输

主 App 在当前终端连接上桥接本机和远端的 rz/sz。上传使用 `sz -b -e -vv -w 32768 --`，转义控制字节并限制未被接收端确认的字节窗口。单个后台 stdout 读取器按最多 16 KiB 分块读取；每块等待 `sendBackend` 回调确认后才继续读取，让本机管道产生背压。拒绝或确认超时立即停止本机发送器，不静默跳过分块。该分块上限也给 JSON Base64 编码最坏膨胀保留空间。每次手动传输生成独立 READY/MISSING/MOSH/DONE 标记；独立 `sh -c` 子进程以分段 printf 输出它们并在 EXIT 时输出 DONE，避免当前 shell 语法差异。失败恢复等待取消发送确认后再计时，DONE 后立即释放同批 shell 输出；恢复未获确认时保留原始错误并追加提示。旧传输令牌不能继续写入新传输。原生表示层与控制器分文件存放，以保持单文件不超过 3000 行。

传输统计来自独立 stderr 流，显式启用本机 sz/rz 的 `-vv`。解析器按 CR/LF 完整记录顺序消费并保留 UTF-8 尾部、当前文件总量和平均 BPS，上传另以所选文件元数据补全总量；主界面更新最多 10 Hz，进程退出前须排空统计与协议两个流。界面先收集远端路径，再选择本地文件夹；下载结果以不覆盖已有文件的移动落盘，名称冲突时递增序号，并展示实际保存文件名。

## MCP 身份、传输与终端执行上下文

`refresh_state` 读取标签、终端尺寸、隧道状态与 Agent 签名；只有最近一次成功落盘的签名和快照序号仍匹配、且 `state.json` 仍是权限 `0600` 的普通文件时，才等待串行写入队列排空并仅更新时间戳，避免反复生成、脱敏和写出完整快照。其余情况，包括签名变化、写盘失败或文件缺失／被替换，都会重新生成并原子写出脱敏快照，客户端收到响应后读取状态文件。目录 watcher 不对已经同步发布的刷新或移动标签创建再强制写第二次；其他请求的已有强制刷新行为不变。

CLI/MCP 的工具桥按 principal 鉴权：旧 Keychain 配对保留既有行为；独立 token 记录有效期、传输范围、工具权限、录制 UUID 策略与目标上下文策略，文件仅保存 bearer 摘要。stdio 可通过环境 bearer 使用 token，HTTP 入口为 `MCPHTTPManager` 管理的 loopback Streamable HTTP（`2025-11-25`，JSON 或有限 SSE，逐请求鉴权与会话隔离），默认关闭。

终端安全上下文由录制显式标记与按实际 SSH 配置目标匹配的 hook 规则合并，存于 runtime 独立的权威状态（绑定 tab UUID／generation／revision）。受限 token 在上下文冲突或 unknown 时拒绝；写入前持久化标记，冲突时撤销租约并清空待写队列；重连保留标记并降为 unknown，仅本机显式确认可清除。

## 受控密钥操作

`secret_use` 只接受本机注册的操作模板（绝对程序、固定参数、白名单参数、声明 binding slot、超时与可选输出投影）。App 读取引用对应的明文，经 value-free 审批绑定 tab UUID／generation／control epoch／模板版本／策略版本后，通过 runtime 的受保护 stdin 通道交给模板；明文不进 argv、shell、录制、回放、剪贴板、请求文件、日志或模型结果。runtime 默认只返回固定状态，原始 stdout/stderr 不可见。`secret_capture_kubernetes` 目前 fail-closed：现有 runtime 无法证明与已登录 tab 的集群身份绑定，返回 `protected_channel_unavailable`，不以本机 kubeconfig 或 shell 输出替代。

## AI 控制租约

Runtime 使用单调时钟管理 120 秒租约，AI 输入与显式续租刷新期限；普通输出、事件等待和状态查询不续租。App 按同一 generation 内的 revision 单调投影会话状态，所有回调入口都拒绝更旧的状态，避免乱序 Agent 响应覆盖接管／释放／续租。接管与续租的主线程 ACK 完成前检查当前 generation、controlEpoch、owner 和到期时间，已被较新释放状态取代的成功响应不能继续报告成功。该检查不重新接管、不延长后台租约。

## 模型工具与密钥管理

CLI/MCP 走现有本机工具桥。App 发布脱敏的工具快照，并接收结构化请求；会话后台和普通 PTY 不承载受管密钥的投递。「密钥」和快捷录制的受保护输入共用 MuseTerm 私有 AES-GCM 库，`vault.json` 在同一原子快照中保存录制引用与密文；完整录制引用在文件锁内校验，仍被引用的密钥不能删除。WillDeep 旧数据只读导入，原文件不修改；首次导入可读取旧录制服务的钥匙串值，缺失值保留未解析别名，回放遇到该步骤即停止，用户可重新绑定或删除步骤。未能持久化的录制独立保留为窗口内草稿，可手动重试，不进入工具快照。Touch ID 验证 App 内的敏感操作，不保护磁盘上的解密密钥；设置页查看／复制的同一条目可使用固定 60 秒应用内授权窗口，缓存仅保存 UUID 与单调截止时间。其他读取和所有写操作保持新建 LAContext、禁用设备解锁复用及一次性操作授权。页面退出、失活、睡眠、库变更、取消和失败撤销该窗口。明文选区由只读 NSTextView 拦截复制与剪贴板导出，统一使用本机、隐匿／临时标记和 15 秒所有权清理；Services 与拖出选区不导出明文；插件沙箱禁止访问该目录。模型可以请求生成；请求只含名称等元数据，响应只含状态和不可兑换明文的引用。固定接收端代用和专用输入通道不属于当前共同层。完整数据边界、升级行为和验收见 [密钥读写边界](docs/MUSETERM_SECRET_BOUNDARY.md)。
