# Changelog

### 官网 [1.307.0-rc2] - 2027-01-02

- 修复美国 Google 搜索广告的活动名和素材名未登记导致来源丢失的问题。增加访问和下载点击归因测试，保持访客同意和参数过滤规则不变。

### 官网 [1.307.0-rc1] - 2027-01-02

- 修复 Umami 和 GA4 丢失推广渠道的问题，在访客明确同意后对访问和 Mac 下载点击使用已登记的 UTM 标签。
- 更新统计说明和隐私政策，保留拒绝选择，限制活动归因时间并过滤未核准的参数。Mac 稳定版下载保持 1.307.0。

## [1.307.0] - 2027-01-01

### Added
- MuseTerm 1.307.0（Build 499）内置 termBot 0.5.0，可在非生产终端按明确请求检查磁盘、工作目录、运行时间和指定文件。
- 自动检查或确认填入后手动按回车的命令结束时，termBot 显示退出码和脱敏输出，并主动分析。支持停止等待。

### Changed
- 官网下载入口、安装指南、termBot 使用说明与隐私说明同步到 1.307.0。

### Security
- 插件 SDK 0.6.0 增加 `terminal.inspect` 权限声明。升级后需重新确认权限，自动回车仅限内置 termBot 的固定命令。生产环境和模型建议保留手动确认。

### Fixed
- 修复流式和完整回复中 Markdown 表格、标题、列表和引用显示为原文的问题。表格遵循列对齐设置，过宽时可在表格内横向滚动。
- 命令卡片按代码块所在行和命令内容匹配，避免相同的示例代码误显示确认按钮。

## [1.306.0] - 2027-01-01

### Added
- MuseTerm 1.306.0（Build 498）官网按 50/50 展示原有 AI agents and SSH 首屏和新版 termBot 首屏，仅在访客同意后保存分组，并在 GA4 中按组比较首页曝光和 Mac 下载点击。
- 更新网站隐私说明，撤回同意后清除分组，实验到期恢复 termBot 首屏。Mac 正式版仍为 1.303.0。

## [1.305.0] - 2027-01-01

### Added
- MuseTerm 1.305.0（Build 497）英文官网新增 termBot 交互示例与使用指南，演示切换标签、解释错误和对比输出。

### Changed
- 工具目录与八个工具页提供按场景引导的安装入口，语言切换集中到安装指南。Mac 下载仍为 1.303.0。

## [1.304.0] - 2027-01-01

### Added
- MuseTerm 1.304.0（Build 496）官网在访客同意后通过自托管 Umami 统计页面访问和 Mac 下载点击。
- 同步线上工具目录、八个独立工具和 Agent 资源包到当前发布基线，保留 1.303.0 正式版下载。

### Changed
- 更新英、日、德三种语言的统计授权及英文隐私政策。保留旧拒绝选择，旧授权需重新确认，撤回同时停止两项统计。

## [1.303.0] - 2027-01-01

### Added
- MuseTerm 1.303.0（Build 495）内置 termBot 0.4.0。在插件中心启用后，可直接用聊天切换标签、新建本地终端、查看输出或对比最多四个标签。
- termBot 支持选择服务商和模型。手动切换后问「这里为什么报错了」会分析当前标签，问「刚才那个标签」会按之前的标签 ID 查找。
- 右侧栏插件可分离为独立窗口，也能放回侧栏。切换时保留会话、草稿和网页状态。

### Changed
- 官网下载入口和英文、日文、德文安装指南同步到 MuseTerm 1.303.0。
- 插件日志、重启和重新加载统一收进「更多」菜单。选定标签或模型后，选择框自动收起。

### Security
- 只切换标签不会发送终端内容。附加标签或追问终端时会向所选模型发送脱敏片段，切换分析目标后隔离问答历史。
- 建议命令经确认后仅填入指定终端，仍需用户按回车执行。

## [1.303.0-rc1] - 2027-01-01

### Fixed
- 调试版 Build 494 修正手动切换标签后的追问目标，保留基于 UUID 的标签关联。

## [1.302.0] - 2027-01-01

### Added
- MuseTerm 1.302.0（Build 492）内置 termBot 0.3.0。可以在聊天中切换并查看标签、附加或移除上下文、对比指定标签，也能切换后追问当前标签的内容。
- 明确点名分析时，输入框会更新为本次指定的标签。重名时先列出候选，点选或回复候选序号后继续原问题。

### Fixed
- 修复「切到第二个标签，然后看一下第二个标签的内容是什么」被当成一个长标签名、切换后仍缺少终端上下文的问题。

## [1.301.0-rc1] - 2027-01-01

### Changed
- MuseTerm 1.301.0-rc1（Build 491）内置 termBot 0.2.0-rc2。模型面板的服务商菜单跟随插件主题，勾选当前服务商，选中后收起并聚焦搜索框。
- 刷新列表改为图标按钮，搜索框使用主题色细边框，去掉重复的悬浮提示。

## [1.301.0] - 2027-01-01

### Added
- MuseTerm 1.301.0（Build 490）支持从右侧栏把插件移到独立 macOS 窗口，再用窗口内的停靠按钮放回右侧栏。移动时复用原视图和会话，保留聊天、草稿和网页状态。
- 独立窗口可以移动、调整大小和最小化。点击已分离的插件入口会唤回其窗口，其他插件仍可在右侧栏打开。

## [1.300.0-rc2] - 2027-01-01

### Changed
- MuseTerm 1.300.0-rc2（Build 489）统一插件侧栏标题栏，右侧只保留「更多操作」和关闭按钮。查看日志、重启插件、重新加载页面和清空对话按面板类型显示在菜单中。

### Fixed
- 重启插件后忽略旧进程延迟到达的输出和退出通知，避免新会话被误判为已停止。

## [1.300.0-rc1] - 2027-01-01

### Fixed
- MuseTerm 1.300.0-rc1（Build 488）内置 termBot 0.2.0-rc1。选择或移除标签、选定模型后立即收起弹窗，焦点回到输入框，无需再点「完成」。
- 跨标签对比保留已选项，选满两个标签后可直接编辑问题。选择操作不会覆盖草稿或发送消息。

## [1.300.0] - 2027-01-01

### Added
- MuseTerm 1.300.0（Build 487）内置 termBot 0.2.0。点击输入框底部的模型名可选择服务商、刷新或搜索模型，也可输入自定义模型 ID。
- 模型选择只影响当前 termBot 面板，可随时恢复跟随 MuseTerm 设置。切换服务商时不转发此前的问答历史。
- 插件 SDK 0.5.0 为已启用且具有 `ai.chat` 权限的插件提供 `host.ai.listModels(provider)`，由宿主查询模型列表。

## [1.299.0] - 2027-01-01

### Added
- MuseTerm 1.299.0（Build 486）内置默认关闭的 termBot 0.1.0 侧栏插件，可聊天、列出和切换标签、新建本地标签，以及对比最多四个手选终端。
- 插件 SDK 0.4.0 新增 `terminal.tabs` 权限及标签列表、切换、新建和按 UUID 指定目标的接口。

### Security
- termBot 默认不附加终端内容。用户发送问题时，仅为已选标签提供脱敏片段。
- 单行命令需预览并通过宿主确认，填入前复核目标和环境。用户自行按回车，控制符和换行符会被拒绝。

## [1.298.0] - 2026-12-31

### Added
- MuseTerm 1.298.0（Build 485）新增独立的一次性安装统计。所有地区均需用户主动同意，未操作或拒绝时不发送，支持撤回和删除。
- 根据本次是否触发首次引导估算首启或存量接入。系统地区仅供本机查看，不参与授权，不随事件上传。
- 本版暂停详细行为统计，升级时丢弃待发送的详细事件。保留历史记录删除入口。

### Changed
- 未选择过的用户默认关闭性能报告，保留此前明确保存的偏好。旧草案未获授权的待发统计不会上传。
- 隐私政策和客户端说明列明杭州若然科技有限公司、some.im 自营关系、处理地区和用途。更新三语安装指南并修正隐私政策更新日期。

## [1.297.0] - 2026-12-31

### Added
- MuseTerm 1.297.0（Build 481）集成 Ops 多主机巡检、调度、报告与可选本地试用，未开放真实收款。
- 使用统计默认关闭。用户同意后区分估算首启、存量接入和升级，支持关闭与删除。
- 官网、帮助与安装指南同步新版下载，保留插件侧栏、标签切换及 AGY、指纹图标修复。

## [1.296.0] - 2026-12-29

### Added
- MuseTerm 1.296.0（Build 480）本地测试版新增独立、默认关闭的使用统计，支持自选来源、离线重试、撤回及删除。
- 官网隐私政策说明统计字段、用途、保存期和删除方式。Mac 正式版尚未发布。

## [1.295.0] - 2026-12-29

### Added
- MuseTerm 1.295.0（Build 479）新增 Mac 终端迁移对比、Codex MCP、Docker、Nginx 和证书诊断指南，安装指南支持英文、日文和德文。
- 官网新增在浏览器本地计算的证书续期和系统负载工具。工具页面不加载统计脚本。
- 经用户同意后记录 Mac 下载点击和指定来源站域名，不传递来源路径和查询参数。

## [1.294.0-rc1] - 2026-12-29

### Fixed
- MuseTerm 1.294.0-rc1（Build 478）使用录屏首次上传 Railway 的完整时间和时区，修正 Google 实时测试指出的两项上传时间提示，发布检查校验时间格式。

## [1.294.0] - 2026-12-29

### Added
- MuseTerm 1.294.0（Build 477）为官网加入 SSH 配置与跳板机、端口转发、Claude Code MCP、Linux 巡检解读四篇英文指南和带时间说明的独立录屏页。
- 构建时生成可见面包屑、结构化数据、视频站点地图、社交预览与分尺寸 WebP 截图，增加站内链接和搜索元数据测试。

### Changed
- 官网首页别名、无扩展名及尾斜杠页面永久重定向到规范网址，限制备用域名索引，修正证书巡检说明。

## [1.293.0] - 2026-12-29

### Added
- MuseTerm 1.293.0（Build 476）为官网生成规范网址、robots.txt 和站点地图，示例报告不参与索引。
- 官网增加可选的 Google Analytics 页面统计，支持拒绝和撤回，排除交互演示及报告页。

### Changed
- 更新英文隐私政策及 Railway 发布检查，离线演示包不加载分析脚本。

## [1.292.0-rc2] - 2026-12-29

### Fixed
- MuseTerm 1.292.0-rc2（Build 475）统一官网入口到 museterm.app，修复 www 域名重复展示页面的问题，跳转时保留路径和查询参数。

### Changed
- 记录 Railway 自定义域名和 Cloudflare 三个收信别名的配置范围。

## [1.292.0-rc1] - 2026-12-29

### Added
- MuseTerm 1.292.0-rc1（Build 474）新增英文帮助中心、隐私政策、服务条款、退款政策和独立的 Railway 静态站点部署包。
- 官网接入稳定版安装包，Mac 订阅页与网站提供统一的支持邮箱、帮助和 Creem 订阅管理入口。

### Changed
- 区分可下载的终端稳定版和 Ops 预览版，明确免费试用、自动续费、首次购买 14 天退款和续费个案审核规则。

## [1.291.0-rc1] - 2026-12-29

### Added
- MuseTerm 1.291.0-rc1（Build 473）新增 Creem 订阅服务的单实例 Docker 部署、独立配置卷与数据卷、健康检查和本地验收工具。
- 增加测试商店下单、拒付、签名回调同步、设备验证、退款及取消订阅的端到端检查。

## [1.290.0-rc1] - 2026-12-28

### Added
- MuseTerm 1.290.0-rc1（Build 472）新增独立的 Creem 订阅状态服务，验签并处理续费、方案切换、取消、到期、退款与争议。官网可单独打包 Creem 测试商店。

### Changed
- Ops 购买、设备激活、验证、解绑和账单管理改用 Creem。保留本机试用时间，旧授权码不会转发给新服务。
- 英文主站使用隔离示例工程的英文终端截图与操作录屏，预览包默认不接入支付。

## [1.289.0-rc1] - 2026-12-28

### Added
- MuseTerm 1.289.0-rc1（Build 470）新增 MuseTerm 英文主站，展示原生终端界面、SSH、快捷操作和 AI 接管录屏。

### Changed
- MuseTerm Ops 使用独立产品页和导航。运维演示、定价和客户报告保留原有链接，点击主品牌可返回主站。

## [1.288.0-rc1] - 2026-12-28

### Added
- MuseTerm 1.288.0-rc1（Build 469）新增英文官网预览、月付与年付定价对比、预览条款和可打印的英文示例报告。
- 离线演示支持切换两家虚构客户、重放三次巡检并展示去重和恢复，保留本地快照导入与 Markdown 导出。未接通收款。

## [1.287.0-rc1] - 2026-12-28

### Added
- MuseTerm 1.287.0-rc1（Build 468）将运维总览设为客户与定时巡检的默认页，可按客户筛选主机结果、查看批次趋势和展开待处理问题。
- 同一问题在 24 小时内去重。状态变化和确认恢复可触发系统及外部提醒，清空收件箱后仍保留问题状态。
- 新增 Free、Ops Pro、Agency 额度检查、14 天本地试用和可配置的 Lemon Squeezy 授权激活、验证、解绑与订阅管理入口。当前版本未配置收费商店。

## [1.286.0-rc1] - 2026-12-28

### Added
- MuseTerm 1.286.0-rc1（Build 467）可按需注册 macOS 登录代理，在应用退出、用户仍登录且电脑唤醒时执行已启用的巡检计划。
- 每个客户可单独启用 HTTPS Webhook、Slack、Telegram 或 Resend 邮件中的一个通知渠道，查看提交状态并发送测试摘要。
- 客户报告可预设标志、署名、页脚、主题色和中英文语言。可按计划自动在本机更新最新一份 HTML，手动预览支持打印为 PDF。

### Security
- 前后台共享独占文件锁和审批状态。外部通知凭据与地址写入钥匙串，通知仅含事件摘要，默认关闭。

## [1.285.0-rc1] - 2026-12-28

### Added
- MuseTerm 1.285.0-rc1（Build 466）在 SSH 主机侧栏新增客户分组、按客户筛选的手动巡检与历史，以及按小时、每天和每周运行的本机计划。
- 定时巡检使用无交互 SSH 和已确认的内置只读模板。计划默认关闭，成员或关键连接信息变化后需要重新核对。
- 异常和漏检会汇总到应用内收件箱。可选的 macOS 通知只显示数量或调度状态。

## [1.284.0-rc1] - 2026-12-27

### Added
- MuseTerm 1.284.0-rc1（Build 465）保留最近 100 次本机健康检查，支持删除、按主机筛选、自动或手选基准和逐项对比。
- 巡检异常可在核对匿名证据后调用当前配置的 AI 模型，建议需人工审阅，不执行指令。
- 客户交付报告支持自定义名称、别名和说明，可离线预览、导出 HTML、打印或通过系统打印面板另存 PDF。

## [1.283.0-rc1] - 2026-12-27

### Added
- MuseTerm 1.283.0-rc1（Build 464）原生多机巡检新增 Docker、Nginx、SSL 证书有效期和系统负载模板，支持按需组合与命令预览。
- 结果面板和匿名 Markdown 按指标显示数量、天数或比例，区分异常、工具不可用和采集不完整。

### Changed
- 基础资源保持默认勾选。可选探针收到明确的非零退出码时保留原因并继续独立检查，回执不明或连接中断仍会停止该主机。

## [1.282.0-rc1] - 2026-12-27

### Added
- MuseTerm 1.282.0-rc1（Build 463）在 SSH 主机侧栏增加 Linux 多机巡检，支持根分区空间、inode、内存读数和匿名 Markdown 导出。
- 自动化剧本支持逐主机、逐步骤状态查看、超时和取消后续步骤，生产目标需要额外确认。

### Fixed
- 新的剧本执行器等待写入确认、匹配的步骤退出码和 Shell 完成事件，不再把发送完毕当作命令成功。
- SSH 命令追踪脚本按行分段发送并检查会话代次。自动化连接独立生成 SSH 配置，避免改写手动连接的转发设置。

## [1.281.0-rc3] - 2026-12-31

### Fixed
- Build 466 放大侧栏「录制捷径」中需要身份验证的指纹图标，修复带标签时图标偏上的问题（#137）。

## [1.281.0-rc2] - 2026-12-28

### Fixed
- Build 465 修复 AGY 显示 `▸ 📎 2 media attached` 后右侧仍提示「上传中」的问题。宿主按新增附件数移除预览，最后一张移除后自动收起图片栏（#135）。

## [1.281.0-rc1] - 2026-12-27

### Added
- Ops 分支新增离线巡检演示和只读本机检查原型。

### Fixed
- Build 464 修复插件 SDK `0.3.0-rc2` 的 TypeScript 类型、JSON Schema 与清单校验误拒绝只含静态本地 HTML WebView 侧栏面板（省略 `entry` 和面板 `export`）的问题（#133）；聊天面板仍强制要求 `export`，面板声明 `export` 或清单声明 Worker 能力时仍要求有效 `entry`，同时继续拒绝缺失或非法的 `webEntry` 与缺失 `sidecar.panel` 权限。

## [1.281.0] - 2026-12-27

### Added
- Build 463 允许插件通过命令、Worker 或 WebView 打开和关闭自己的右侧面板，调整宽度并接收打开、关闭、可见性和焦点事件（#126、#127）。
- 插件 SDK 0.3.0-rc1 增加侧栏接口类型及最大宽度校验，未声明最大宽度的面板沿用原有规则。

## [1.280.0-rc1] - 2026-12-27

### Fixed
- Build 462 修复桌面宠物透明窗口挡住下方点击、滚动和拖选的问题，保留宠物、气泡和弹出面板交互（#130）。
- 上一个和下一个标签按侧栏项目顺序循环，跳过隐藏或折叠的行，分屏只占一行（#121）。

## [1.280.0] - 2026-12-27

### Added
- MuseTerm 1.280.0（Build 461）内置 AGY 优化器，新增文件编辑与创建审批、连续贴图上传预览，并支持按偏好延迟或静默审批提醒。
- 支持插件按授权处理系统通知与桌面宠物提醒。MCP HTTP 初始化响应同步显示应用版本。
- 增加应用内技能指南，支持在设置与菜单中预览或复制。CLI、stdio MCP、移动端和 HTTP MCP 可按主题查询帮助，HTTP 工具列表遵循现有权限。
- 增加法语 README，并在其他语言版本中补充入口。

### Fixed
- 修复 MCP 帮助中内置示例占位符被误遮盖的问题，动态工具结果仍执行原有脱敏规则。
- 修复完整 CLI 帮助和批量 MCP 回归测试在输出超过管道容量时卡住的问题。
- AGY 审批仅匹配当前菜单，拒绝普通问答、删除及冲突选项。支持中文编辑提示和带编号的 diff，发送前复核可见变更。
- 贴图预览不再被普通输出快照清空。按运行实例管理上传队列，识别附件图标、媒体计数和文件名，避免重复结算或误认聊天文本。
- 仅允许图片条件下指向 Ctrl+V 的预览规则。Swift、SDK `0.2.0-rc3` 和 JSON Schema 对类型与条件执行相同校验。
- 内置与独立 AGY 优化器同步至 `0.5.0-rc1`。沿用 `0.3.0` 的三项授权，宿主本地处理审批提醒，清单排除不兼容的旧宿主。

## [1.279.0] - 2026-12-24

### Added
- **三列布局与右侧竖排插件 Icon 入口栏（`PluginSidecarRailView`）**：
  - `sidecarPanels` 清单新增布尔字段 `sidebarEntry`（默认 `true`，允许显式声明 `false` 隐藏），同步更新 Swift 宿主校验与 `@niuwoai/museterm-plugin` SDK / Schema，内置侧边栏插件（粘贴历史、俄罗斯方块、经典游戏厅）显式声明侧边栏入口，纯后台插件（如 AGY 优化器）不占用图标栏。
  - 在「左：标签列表 / 中：终端 / 右：插件侧边栏」三列结构中，于右侧边栏左边缘新增 `38pt` 竖排插件 Icon 条：没有任何带入口插件启用时自动隐藏；启用后点击图标按插件声明的 `defaultWidth` / 记忆宽度展开对应面板，再点收起，点其他图标原地切换并自动适配宽度，底部附直达插件中心入口；同时移除左下角重复的旧侧边栏切换图标。
- **「粘贴历史」图片一键复制回剪贴板（`@niuwoai/museterm-paste-history` v0.2.0）**：
  - 宿主新增 `TerminalPasteHistory.copyImageToPasteboard` 与 `host.pasteHistory.copyImage`（复用 `paste.history` 权限），直接将原始 PNG 与 TIFF 二进制数据写入系统剪贴板（不混入文本/路径）。
  - 图片卡片底部与大图预览弹窗新增「复制 / 复制图片」按钮，复制后可直接向 AGY 或其他应用贴图。
- **「AGY 优化器」支持 `Command+V → Ctrl+V` 贴图转发（`@niuwoai/museterm-agy-optimizer` v0.3.0）**：
  - `agent.key_remap` 严格限定放行 `when: "clipboard_image"` 下的 `from: "command+char:v"`（禁止通用 `Command` 劫持或 `always` 触发），并清理合成事件的设备级修饰键位、补充 `com.compuserve.gif` 剪贴板图片检测。
  - 在本地 `agy` 标签且剪贴板含图片时，`Option+V` 与 `Command+V` 均原生转为 `Ctrl+V`；剪贴板为普通文本、非 AGY 标签或 SSH 下 `Command+V` 保持正常粘贴。

### Changed
- 版本更新为 **1.279.0**（Build **459**）。

## [1.278.0] - 2026-12-24

### Added
- **插件化新手引导 Todo 清单与全屏撒花**：
  - 扩展插件平台：新增 `modalSurfaces`（居中浮层）、`stageWidgets`（全桌面透明点击穿透悬浮挂件）、零 Worker 纯 WebView 模式与 `app.guide` 脱敏状态桥接，支持 40 套皮肤 CSS 变量实时同步；仅内置官方插件允许声明 `defaultEnabled: true`，第三方插件仍保持默认关闭并需手动确认权限。
  - 内置 `@niuwoai/museterm-onboarding`：包含 8 项自动打勾核心体验任务（AI 服务配置、双击 Control AI 生成 Shell 命令、`⇧⌘P` 命令面板、会话隧道、rz/sz 文件传输、快捷录制与剧本、插件安装、终端皮肤），每项附带 `?` 图文说明与一键体验入口，全部完成后触发全屏撒花庆祝。
- **全桌面悬浮宠物伴侣（26 款可选，默认「熊耳妹」）与免配对 WillDeep 对话**：
  - 内置 `@niuwoai/museterm-pet-gummy-bunny`：跨桌面空间悬浮，支持点击窗体任意区域平滑拖拽与多屏边缘磁吸，内置从 Xedit 移植的 25 款像素风宠物（默认「熊耳妹」）与原版矢量「软糖小兔」共 26 款一键切换。
  - 宠物卡片内置「AI 对话」页签：本机安装 `willdeep` CLI 即可直接与当前 MuseTerm 标签对话（无需扫码配对），默认收起 Provider / Model 抽屉并可按需展开切换。
- **内置粘贴历史与 Xedit 经典游戏侧边栏插件**：
  - 内置 `@niuwoai/museterm-paste-history`（修复 Seatbelt 沙箱下 Bun ESM 解析），并新增左下角设置图标旁的「侧边栏」(`sidebar.right`) 与「桌面宠物」(`pawprint`) 快捷入口。
  - `sidecarPanels` 新增 `minWidth` / `defaultWidth` 声明与纯 WebView 零 Worker 模式及 `museterm-plugin://` 本地沙箱协议；内置 Xedit 移植的 **俄罗斯方块**（`@niuwoai/museterm-tetris`）与 **经典游戏厅**（`@niuwoai/museterm-arcade`，含贪吃蛇、打砖块、2048、扫雷、乒乓球、俄罗斯方块、弹珠、记忆翻牌、拼图、连连看共 10 款游戏），切换面板自动按需调整并记忆侧边栏宽度。
- **左侧标签 4 位稳定短 ID（`TabShortID`）**：
  - 每个标签基于 `UUID` 确定性生成 4 位无歧义短 ID（33 进制 `0-9` + `a-z` 排除易混淆的 `i`/`l`/`o`，不区分大小写，关闭中间标签导致序号重排时永不漂移）。
  - 左侧标签栏显示可一键复制的短 ID 徽章，命令面板与 WillDeep 对话同步展示，MCP `list_tabs`、`read_screen`、`takeover_tab`、`send_text`、`send_key` 等全部工具均直接支持 4 位短 ID。
- **主动检查更新入口**：在「关于 MuseTerm」与「设置」顶部版本号旁新增「检查更新…」按钮。

### Changed
- 版本更新为 **1.278.0**（Build **458**）。

## [1.277.0] - 2026-12-23

### Added
- **通用 `${SECRET:<name>}` 占位符协同注入与终端画面实时掩码**：
  - 任意外部 AI（Claude Code、Codex、Cursor、WillDeep 等）在调用 `send_text`（或用户手动 `Cmd+V` 粘贴）时可直接写入 `${SECRET:<name>}`（可选 `:json` / `:base64` / `:shell` 编码，如 `echo 'mem0_key=${SECRET:mem}' >> ~/.env`），MuseTerm 在本机解析钥匙串并在写入 PTY 前替换为真实值；若名称不存在则返回可用密钥名清单（仅键名、不含值）便于自动纠正。
  - 新增终端输出流实时视觉掩码器（`TerminalSecretDisplayMasker`），在 PTY 输出进入终端模拟器前即流式将真实密钥及其编码/折行变体替换回 `${SECRET:<name>}`，做到「远端/文件写入真实值、终端屏幕与 AI 读取均只显示 `${SECRET:<name>}`」，并同步覆盖 `secret_run_in_tab`。
  - AI 触发 `${SECRET:<name>}` 注入时默认弹出原生一键确认窗口，支持勾选「本 Tab 会话内信任这些密钥」（仅存内存，关闭标签或密钥库变更即清除）；检测到 `curl`、`nc`、`wget`、`ssh` 等高危外发网络命令时强制再次人工确认。
  - stdio / Streamable HTTP MCP 的 `send_text` schema 直接内置 `${SECRET:<name>}` 说明，含占位符的 `send_text` 自动延长审批超时至 120s/125s 并在异步工作线程调度。

### Changed
- 版本更新为 **1.277.0**（Build **457**）。

## [1.276.0] - 2026-12-23

### Added
- **Harness 密钥协同闭环（`secret_list` / `secret_request` / `secret_run_in_tab`）**：
  - stdio 与 Streamable HTTP MCP 新增 `secret_list`（只返回名称与匿名引用 `muse-secret-ref:<uuid>`）、`secret_request`（原生弹窗供用户在 MuseTerm 内选择已有密钥、粘贴录入外部密钥或随机生成，Touch ID 入库且只回传引用）与 `secret_run_in_tab`（支持本地与 SSH 标签的 `{{SLOT}}` 占位符命令模板、`raw`/`json_string`/`base64`/`shell_single` 编码、风险提示告警、原样审阅弹窗与 Touch ID 授权）。
  - 新增进程内动态精确值脱敏表（覆盖原文、Base64、URL 编码、JSON 转义与终端折行换行），在字节写入 PTY 前即生效并联动刷新屏幕/历史脱敏缓存；增强下划线前缀密钥键识别，并在 `secret_plaintext_rejected` 时给出直指密钥协同工具的下一步指引。
- **Bun + TypeScript 插件中心与 Sidecar 面板平台**：
  - 新增 `TerminalPluginRuntime`：自动探测本机 Bun（支持自定义路径并向后兼容 Node.js），在 Seatbelt 沙箱内原生直接运行 `.ts` / `.tsx` 插件入口，依赖安装优先使用 `bun install --production --ignore-scripts --no-save`。
  - 重构「设置 › 插件」为完整 **插件中心**（已安装 / 发现市场 / 索引源三页签）：支持远端服务端与 GitHub 仓库索引（默认指向官方 `museterm-plugins-manifest`，可添加多个自定义源并校验 SHA-256）、支持点击选择或拖拽 `.zip` 包安全安装（阻断 Zip Slip 路径穿越、符号链接与超大包，自动识别 GitHub 单层目录）以及本地开发目录安装。
  - 开放 **Sidecar 侧边面板扩展点**（`sidecar.panel`、`ai.chat`、`terminal.read_context`、`playbook.draft`、`storage`）与双向 Host Capabilities Bridge，首期同时支持原生 SwiftUI Sidecar 聊天宿主（复用 MuseTerm 全部 Provider/Model 与 40 款皮肤、流式输出、终端脱敏上下文开关与一键安全填入，绝不向插件暴露 API Key）以及非持久化沙箱 `WKWebView` 面板。
  - 升级 `@niuwoai/museterm-plugin` TypeScript SDK 与 JSON Schema，并随仓库提供纯 TypeScript + Bun 参考插件 `examples/museterm-sidecar-chat`（含 Chat 与 WebView 双面板示例）。

### Changed
- 正式发布版本 **1.276.0**（Build **456**），整合 `1.275.0-rc1` 至 `1.276.0-rc2` 的自动化剧本、MCP 剧本草稿审阅、多语言 README 与本次新增能力。

## [1.276.0-rc2] - 2026-12-22

### Added
- 自动化剧本编辑器的「让 AI 编写步骤」输入框为空时支持按 `Tab` 直接填入示例文本（输入框右下角提供 `Tab` 提示，不干扰输入法组字和常规焦点切换）。
- 自动化剧本编辑器新增 **Provider 与模型选择器**，支持按需切换 AI 服务商并自动发现可选模型；「生成草稿」与「生成用途」均使用当前所选服务商和模型。
- 剧本用途支持由 AI 根据已填写的步骤（及标题、变量）自动生成，自动清理格式并过滤敏感凭据与控制字符。
- 侧栏自动化剧本操作菜单将导出拆分为 **复制 YAML**（复制到剪贴板）和 **下载 YAML**（通过系统保存面板写入 `.yml` / `.yaml` 文件）。

### Changed
- 版本更新为 **1.276.0-rc2**（Build **455**）。

## [1.276.0-rc1] - 2026-12-22

### Added
- 外部 AI 可通过 stdio 或 HTTP MCP 的 `submit_playbook_draft` 提交多主机剧本，在「录制捷径 → 自动化剧本」审阅。待审阅草稿仅保留在内存中，需手动保存后才能运行。受限令牌需单独授予 `playbook.draft`。

### Changed
- 编辑器高度上限降至 570 点，执行目标每行三列。新剧本和未命名步骤自动编号，空变量和步骤选项默认收起。输入框增加内边距，关闭按钮不再获取键盘焦点。审阅 MCP 草稿时按运行快捷键不会保存或执行剧本。
- AI 生成支持自动发现模型、带说明链接的 JSON 代码块和常见标量格式，能分别提示空回复、截断和无效字段。连续生成会更新自动填写的标题和摘要，保留手动修改。取消后丢弃迟到的结果。超出安全整数范围的编号须用字符串传入。
- 混合选择 SSH 主机和当前终端时，目标顺序不再影响当前终端的选择。同一配置的名称和 ID 只会打开一个 SSH 标签。SSH 配置为空时，失效的目标也会阻止运行。
- 变量值保留首尾空白，按模板一次性替换，展开后仍受单条命令 16 KiB 限制。多行命令会要求运行确认，即使首行只读取信息。
- MCP 写入请求文件前会检查敏感变量名、字段和类型，包括嵌套的步骤和目标。取消 HTTP 请求时会清理尚未处理的请求文件。
- 版本更新为 **1.276.0-rc1**（Build **454**）。

## [1.275.0-rc1] - 2026-12-21

### Added
- **自动化剧本（#118）**：在侧栏录制捷径区域新增可保存的自动化剧本，支持步骤、变量模板、当前终端与多个已保存 SSH Profile 目标，提供格式校验、命令风险预览、危险或影响未知命令及生产环境目标的运行确认、显式运行和删除确认。剧本只保存目标 Profile UUID、步骤与变量，不复制 SSH 密钥或凭据，文件写入 `~/Library/Application Support/MuseTerm/Automation/playbooks.json`，目录权限为 `0700`、文件权限为 `0600`。
- **AI 剧本草稿**：复用现有 AI Provider 配置，以自然语言生成 JSON 剧本草稿。生成结果必须经过本地解析和校验，并在编辑器中由用户审阅、修改和保存，AI 不会直接执行。
- **Ansible 文件兼容**：支持受限 Ansible YAML 的导入与导出，兼容 `hosts`、`vars`、`shell` / `command` 任务和 `ignore_errors`，不执行 Ansible 子进程，也不宣称支持完整模块生态。

### Changed
- 版本更新为 **1.275.0-rc1**（Build **453**）。

### Known limitations
- 当前运行器按步骤向每个目标终端发送命令，复用终端捷径的延迟和输入队列。它不会等待每条远端命令的退出码，也没有运行历史、取消、重试退避或滚动发布策略。
- Ansible 导入/导出是文件级互通，暂不执行 `ansible-playbook`，也不解析 inventory、条件、循环、handler 或完整模块参数。

## [1.274.5] - 2026-12-18

### Added
- **内置插件「AGY 优化器」（`@niuwoai/museterm-agy-optimizer`）与 `Alt+V → Ctrl+V` 贴图优化（#116）**：
  - 插件体系新增闭集权限 `agent.key_remap` 与声明式 `keyRemaps` 清单能力（限定本地 Shell 前台 Agent、仅允许 `control`/`option` 小写字母组合键、禁止劫持 `Command` 与注入回车/文本，由 Swift 宿主原生合成 `keyDown`/`keyUp` 转发，兼容传统模式与 Kitty 键盘协议，零按键 Node 开销）。
  - 将 `@niuwoai/museterm-agy-auto-respond` 升级为内置插件 `@niuwoai/museterm-agy-optimizer`（默认关闭，随 `.app` 打包至 `BundledPlugins/`），同时提供 **AGY 审批自动应答** 与 **剪贴板含图片时 `Option+V → Ctrl+V` 贴图转发**，并在设置页提供独立开关与额外拒绝工具偏好（补齐宿主偏好默认值读取）。
- **App 原地升级容错配对与 App/Runtime 版本不一致提醒（#116）**：
  - `museterm-cli` 写入配对改为优先使用 `0700 Tools/` 下的原子 `0600` 私有文件 `cli-access-token` 与内存缓存，自动兼容迁移旧 Keychain 配对并做 best-effort 同步，避免原地覆盖升级 `.app` 导致 `-67049` 或 Keychain ACL 阻断配对与写入。
  - 新增 `AppUpgradeStatusMonitor` 与画布/设置页温和提示：明确区分「磁盘 App 本体已更新（一键重启界面不中断后台托管终端）」与「后台 `museterm-runtime` 版本落后于 App（不中断现有终端、配对不受影响）」，并补充 `-67049` 专属提示。

### Changed
- 正式发布版本 **1.274.5**（Build **452**）。

## [1.274.4] - 2026-12-18

### Added
- **MCP 租约自动恢复与释放原因区分（#114）**：区分 120 秒自然过期（`lease_expired`）与人工解锁（`human_unlock`）/ 过期后人工输入（`human_input`）等终止原因；在本地与独立 Runtime、stdio / HTTP / 移动端 MCP 全链路新增原子 `resume_tab_control`（支持可选 `lease_id`），仅允许同一原控制者在无人工干预、同代次与权限未变更时一次性无字节安全恢复租约，并在 `state.json` 声明 `lease-resume-v1` 及返回结构化诊断字段。
- **WillDeep 只读截图交付增强（#113）**：图库缩略图下方显示文件名标签与完整名称提示以区分多版本交付图，支持乱序 `blob` 预缓存、新 `hello` 重置旧会话残留及进程退出时清理图库状态。
- **会话隧道快捷重连与断网感知（#110）**：新增 `ping/pong` 心跳超时检测与 `NWPathMonitor` 断网检测；停止或失联后保留上次隧道配置与右侧检查器，提供一键「重新启动 / 重新连接」、关闭按钮及网络恢复自动重连开关。

### Fixed
- **退出 WillDeep 切入 `agy` 等其他 Agent 后侧栏图标不更新（#106）**：Runtime 在 WillDeep 前台进程组退出（`ESRCH`）时主动收敛状态，App 仅在 Runtime 存在活跃 Agent 时屏蔽本地前景检测，并避免旧 `.exited` 心跳覆盖新前景 Agent 图标。
- **提醒中心角标计数不准与已关闭标签僵尸提醒（#109）**：角标仅统计存活标签的未读提醒，自动清理已关闭标签的孤儿提醒，弹窗新增「全部清除」与单条关闭操作。

### Changed
- 正式发布版本 **1.274.4**（Build **451**）。

## [1.274.3] - 2026-12-16

### Fixed
- **移动端按需升频与历史按需读取，进一步降低日常后台 CPU 与磁盘 IO**：
  - `TerminalToolBridge` 新增 60 秒移动端活跃热窗口（`TerminalToolRealtimeActivityWindow`）：开启移动端开关但无手机实际操作时维持 2 秒低频写盘，收到已授权移动端请求（`refresh_state` / `read_history` / `send_text` / `create_mobile_tab` 等）后自动升至 0.35 秒高频，闲置 60 秒或关闭开关后自动回落。
  - 常态 `state.json` 不再内联每个标签最多 240 KB 的 `history` 正文，改为声明 `on-demand-history-v1` 能力；手机端 `museterm-control-mcp` 与本地 CLI/MCP 在读取历史时通过 `read_history` 请求按需单标签拉取（并兼容旧版与离线 `state.json`）。

### Changed
- 正式发布版本 **1.274.3**（Build **450**）。

## [1.274.2] - 2026-12-16

### Fixed
- **大幅降低长命令输出与移动端实时同步时的 CPU 占用**：
  - `RunbookSensitiveRedactor` / `TerminalSecretBoundary` 合并为单次 UTF-8 预检与精确词边界/语法匹配（消除 `tokenhub`、`sortedKeys`、`passed`、`task-` 等普通词误触发全量正则），大文本（`> 4 KiB`）仅对命中候选行区间运行正则。
  - `TerminalOutputInsightAnalyzer.outputSummary` 改为单条上限、按行流式扫描、满额提前退出与纯 ASCII 零分配匹配，保留完整 Unicode 语义兼容。
  - `TerminalSession.observeProcessOutput` 在脱敏前按尾部窗口（`65,536 + 4,096` overlap）有界截断、短路重复快照并避免无变化的 `@Published` 写回；`TerminalHostController.redactedHistoryTail` 额外按原始内容命中缓存。
  - `TerminalToolBridge.writeState` 在 `redactJSON` 中跳过已预脱敏的 `outputTail`，并移除主线程中间编码冗余的格式化与排序。
- **更新弹窗发布说明渲染 Markdown**：包含 `1.274.1-rc2` 的发布说明 Markdown 渲染修复，自动将标题、列表、加粗与行内代码转为富文本展示。

### Changed
- 正式发布版本 **1.274.2**（Build **449**）。

## [1.274.1-rc2] - 2026-12-15

### Fixed
- **更新弹窗发布说明渲染 Markdown**：some.im appcast 在 `<description>` 内嵌 Markdown 但缺少 `sparkle:descriptionFormat="markdown"` 属性，Sparkle 把发布说明当纯文本展示，更新弹窗中直接显示 `###`、`-`、`**` 等原始标记。现在更新控制器在展示前检测 Markdown 并用系统 `AttributedString(markdown:)` 解析器重新渲染：标题按级别加粗放大、列表项缩进、加粗/斜体/行内代码转换为真实字体属性；纯文本说明不处理，解析失败也回退到 Sparkle 原始输出，不影响更新流程。

### Changed
- 版本更新为 **1.274.1-rc2**（Build **448**）。

## [1.274.1] - 2026-12-13

### Fixed
- 延后应用图标与更新组件的初始化，避免读取偏好时提前启动 AppKit。冷启动验证脚本在无法访问 macOS 图形会话时会明确报错并停止。
- 大段粘贴中途失败时提示检查已输入的内容，并取消排队中的按键，防止回车提交残缺命令。

### Changed
- 终端手动文本粘贴上限从 64 KiB 提升至 8 MiB（按 UTF-8 字节计）。整段文本统一确认，分块按序发送，保留中文、表情和括号粘贴边界。MCP 输入和图片粘贴限制保持不变。
- MuseTerm **1.274.1**（Build **447**）。

## [1.274.0] - 2026-12-11

### Added
- **Agent 屏幕分类器插件与审批自动应答**（#95、#103）：开放常驻 Agent 屏幕分类器插件运行时、调试入口、权限变化重新确认提示，以及默认关闭的闭集审批自动应答能力（`agent.auto_respond`、危险命令/工具黑名单与 `@niuwoai/museterm-agy-auto-respond` 示例插件）。
- **CLI 安装/更新体验与长标题悬停滚动**（#98、#100）：完善 CLI 版本可见性与安装更新流程；侧栏长标题超出宽度时悬停自动循环滚动显示全文。
- **独立网页示例：软糖森林 1.2.0-rc1**：完整 Web Audio 合成音效、共享静音/音量控制与状态上报。

### Fixed
- **大幅降低日常运行与空闲时 CPU 占用**（#104）：
  - `TerminalToolBridge.writeState` 跳过对已预脱敏 `screen` / `history` 的二次 JSON 脱敏扫描，保留其余字段兜底脱敏。
  - `stateSignature` 改为基于 Agent 语义证据字段签名，不再因 1 秒心跳刷新 `updatedAt` 触发空闲持续重写 `state.json`，并恢复 `refreshStateSynchronously` 的 O(1) 时间戳刷新快路径。
  - `TerminalHostController.toolSnapshot` 按标签 `contentRevision` 缓存脱敏结果、`maxCharacters <= 0` 直接短路、长历史仅对带 4KB 重叠缓冲的尾部切片脱敏。
  - `TerminalSecretBoundary` / `RunbookSensitiveRedactor` 的 17 条正则增加零漏报 UTF-8 字节预检快路径。
  - `TerminalProjectLeaf` 改为观察去重后的 `sidebarRow`，消除输出帧与 Agent 心跳导致的分屏叶节点高频 SwiftUI 布局重绘。
- **侧栏标签主标题保持显示目录名**：移除 `agentTaskID` 覆盖主标题的逻辑，避免运行中的 Agent 上报 UUID 遮挡目录名；人类可读的任务标题继续展示在第二行。
- **Agent 自动应答与 MCP/CLI 稳定性修复**（#99、#101、#103）：修复本机 Mobile Control runtime 误拦自动应答与短租约释放问题；恢复 MCP `ToolError` 顶层 `message` 与稳定错误码；未变化状态刷新不重建全量快照；runtime 仅接管终端权威时保留本地 Agent 审批。

### Changed
- 正式发布版本 **1.274.0**（Build **446**）。

## [1.274.0-rc12] - 2026-12-11

### Fixed
- **Agent 自动应答不再误拦本机 Mobile Control runtime**：本地 shell 启用 runtime 服务后仍会带 `runtimeInfo`，旧门禁按 `runtime_backed` 直接忽略，导致调试版上永不动手。现仅跳过 `runtimeAttachOnly` / SSH；有 `runtimeHandle` 时走与助手填入相同的短租约（`requested: nil` + `releaseAfterWrite`）发送肯定编号 + CR，避免命名租约把 `aiRequiresTakeover` 永久顶真导致第二次及以后全部 retake 失败；enqueue 失败会对称释放，pending 指纹在失败/中止时清掉避免卡死。

### Changed
- 版本更新为 **1.274.0-rc12**（Build **445**）；官方示例插件 `engines.museterm` 对齐为 `>=1.274.0-rc12`。

## [1.274.0-rc11] - 2026-12-11

### Added
- **Agent 审批自动应答**：新增闭集权限 `agent.auto_respond` 与清单字段 `autoRespondProviders`；官方示例 `@niuwoai/museterm-agy-auto-respond` 可提议批准本地 agy 的命令/MCP 工具菜单。宿主默认关闭总开关，仅在本地 shell、通过危险命令与工具黑名单、并再次确认存活屏幕后发送选中的肯定编号 + CR；插件不能指定任意按键。详见 [AGENT_AUTO_RESPOND.md](docs/AGENT_AUTO_RESPOND.md)。
- **设置项**：`agentAutoRespondEnabled`（默认关）与 `agentAutoRespondDeniedTools`（默认拒绝 `secret_` / `museterm/secret_`）。

### Changed
- 插件 SDK `@niuwoai/museterm-plugin` 升至 `0.2.0-rc2`，同步校验 `agent.auto_respond`。
- 版本更新为 **1.274.0-rc11**（Build **444**）。

## [1.274.0-rc10] - 2026-12-11

### Fixed
- **MCP ToolError 响应缺少 message**：稳定错误码（`tool_app_not_responding` 等）加入后，`ToolError` 的 JSON-RPC error 对象只带 `data`、没有顶层 `message`，不符合 JSON-RPC 2.0，只读 `error.message` 的客户端拿不到原因。现在同时保留顶层 `message` 与 `data.errorCode`，并补测试断言。

### Changed
- 版本更新为 **1.274.0-rc10**（Build **443**）。

## [1.274.0-rc9] - 2026-12-11

### Added
- **侧栏 Agent 任务标题**：终端有 AI Agent 运行并上报 `taskID` 时，左侧标签列表优先显示该任务 ID；标题超出可用宽度时，悬停会左右循环滚动显示完整内容，悬停提示仍保留全文。

### Changed
- 版本更新为 **1.274.0-rc9**（Build **442**）。

## [1.274.0-rc8] - 2026-12-11

### Added
- **独立网页示例：软糖森林 1.2.0-rc1**：完整 Web Audio 合成音效、共享静音/音量键与 `arcade:audio:state` 上报，详见下方独立网页示例条目。

### Fixed
- **CLI/MCP 稳定错误码**：读取失败时返回 `tool_state_missing` / `tool_state_stale` / `tool_state_unreadable` / `tool_tab_not_found` / `tool_app_not_responding`，并把 `errorCode` 与 `availableTabIDs` 放进 JSON-RPC `error.data`，代理程序不再需要解析本地化文案。
- **runtime 仅接管终端权威时保留本地 Agent 审批**：runtime 只接管终端、尚未接管 Agent 时，不再清除屏幕识别到的 Agent 等待审批；runtime 明确接管 Agent 后才清空。
- **Agent 启动命令回退识别**：前台进程名无法识别时，用当前 shell 命令块识别 `agy` / `codex` / `claude` 等启动命令，避免漏报。

### Changed
- 修复预发布版本更新为 **1.274.0-rc8**（Build **441**）。

## 独立网页示例：软糖森林 [1.2.0-rc1] - 2026-12-05

### Added
- 全套 Web Audio 合成音效：选关/开始、挥剑、命中、击败、冲刺、受伤、星星、升级、波次、首领预警、暂停/继续与胜负；音效总线加入主增益与压限器。
- 静音与音量写入共享键 `arcade.sound` / `arcade.volume`，并暴露 `window.__arcadeAudio` 与 `postMessage` 控制，供 App 壳统一管理。
- 首次手势解锁、页面隐藏挂起、`pagehide` 淡出；音效异常静默降级。
- 游戏内开关改动通过 `arcade:audio:state` 上报壳；消息来源校验，音频不可用时状态报 `context:'unavailable'`。

## 独立网页示例：软糖森林 [1.1.0-rc1] - 2026-11-25

### Added
- 三关使用各自独立的背景构图：糖果草甸的花圃与软糖树、蘑菇小径的巨型蘑菇与林间石径、星光营地的月夜与暖灯帐篷。
- 地面、边缘装饰和环境光配合关卡切换，暂停、升级及原关重玩保留对应场景；所有图形仍内嵌于离线网页中。本版本仅属于网页示例。

## [1.274.0-rc7] - 2026-12-11

### Added
- **CLI 版本与状态**：内置 CLI 现在带 `VERSION`，支持 `museterm --version`；设置页显示已安装版本、目标版本和“可更新”徽标，打开设置时刷新状态。
- **安装/更新安全性**：安装路径被其他程序、目录或符号链接占用时状态显示为“已安装（非 MuseTerm CLI）”，按钮变为“覆盖并安装”，确认后才覆盖；已是最新时按钮显示“重新安装 CLI”。
- **PATH 命令复制**：按系统登录 shell（`getpwuid`，不依赖 Finder 启动时通常缺失的 `SHELL`）生成把 `~/.local/bin` 加入 PATH 的命令，可一键复制；MCP 配置示例改用 CLI 的绝对安装路径，PATH 未配置时也能直接使用。
- **安装结果无障碍播报**：安装、更新或失败结果通过 VoiceOver 播报。

### Changed
- 安装、更新、重装使用不同成功文案；权限不足、只读磁盘、空间不足、路径是目录、写入失败、不可执行都有专门的中英文提示。
- 打开 AI 归档目录失败不再混入 CLI 安装状态行。
- 版本更新为 **1.274.0-rc7**（Build **440**）。

### Tests
- 新增 `MuseTermCLIInstallerTests`：版本命令、安装/更新/权限修复、旧版脚本识别、外来文件/不可读文件/符号链接、目录冲突、嵌套目录创建。
- 新增 `TerminalCLIInstallerUITests`：用 `MUSETERM_CLI_TEST_ROOT` 隔离安装目录，点击“安装 CLI”后验证脚本可执行、成功文案与“重新安装 CLI”按钮。

## [1.274.0-rc6] - 2026-12-11

### Added
- **常驻 Agent 屏幕分类进程**：按插件/Node/沙箱路径复用长驻 Node；只接受 `screen` 方法，首个请求 2 秒启动超时、后续 0.75 秒，空闲 30 秒退出；超时/退出会移除会话并回退内置规则。
- **插件偏好编辑 UI**：设置页按清单渲染 text / boolean / dropdown 偏好，值写在 `plugin.preferences.<id>`，runner 读取同一份数据。
- **CLI 安装/更新体验**：已安装时按钮显示“更新 CLI”，检测到内置脚本与已安装脚本不一致时显示更新提示。
- **调试按钮 UI 测试**：新增 UI 测试夹具插件，启动应用后打开设置 › 插件，点击“用当前屏幕测试”，验证夹具分类器返回的 JSON。
### Changed
- 版本更新为 **1.274.0-rc6**（Build **439**）。

### Fixed
- 更新 `SessionTunnelPresetTests` 的 MCP 工具清单快照，补上 `secret_use` 与 `secret_capture_kubernetes`，使全量单元测试与当前工具目录一致。
- 按当前单窗口合并保存记录的语义更新 `TerminalRuntimeViewTests` 与 `TerminalRuntimeWorkspaceTests`，消除两条长期失败的全量测试。

## [1.274.0-rc5] - 2026-12-11

### Added
- **插件权限变化提示**：清单新增权限时插件仍会自动回到关闭状态，设置页现在同时显示“插件权限已变化，需要重新确认后才能启用”。提示持久化在 `state.json`；用户重新启用（确认权限）后清除；如果后续清单移除了多出的权限，提示也会自动消失。

### Changed
- 版本更新为 **1.274.0-rc5**（Build **438**）。

## [1.274.0-rc4] - 2026-12-10

### Added
- **Agent 屏幕分类器调试入口（P3）**：设置页每个声明了 `screenProviders` 的插件新增“用当前屏幕测试”按钮，只对当前选中的本地 Agent 标签运行一次分类器，显示 `{plugin, provider, kind, activity, blockReason, confidence, reason, elapsedMilliseconds}`；不写 Agent 快照、不占用生产限流。
- **开发 CLI**：新增 `museterm plugin screen --plugin <包名> [--tab <id>] [--timeout SECONDS]`，走同一个 `screen` 导出，返回同样的诊断 JSON；只允许已配对的本地 CLI，MCP scoped token 与移动端不可用。
- **日志脱敏**：分类器日志只记录插件 id、Agent kind、结果枚举、耗时和错误类别；屏幕文本、插件标准错误和原始响应不进入日志。新增对应单元测试和嵌入式 CLI 脚本的 Ruby 语法检查。
- **插件重新加载按钮**：设置页新增“重新加载”，只重读清单，不执行代码；权限变大仍会触发重新确认。

### Changed
- 版本更新为 **1.274.0-rc4**（Build **437**）。

## [1.274.0-rc3] - 2026-12-11

### Added
- **Agent 屏幕分类器插件运行时（P2）**：内置 `TerminalAgentScreenRules` 返回 `unknown`、屏幕变化且前台 kind 被插件声明时，在后台队列异步调用 `screenProviders`。每标签 1.5 秒最小间隔、全局单飞、失败退避 30 秒；同一屏结果缓存 15 秒，不重复起进程。插件只允许返回 `blocked`（approval/question/other）或 `unknown` 与 `low`/`medium` 置信度，宿主写入 `.low` 置信度与新的 `.pluginScreen` 原因；超时、崩溃、非法响应、缺 Node 都静默回退内置规则，集成上报仍然优先。
- **Runner `screen` 方法**：新增按 `screenProviders` 导出调用分类器的 JSON-RPC 方法，请求携带 kind、存活屏幕尾部、bounds、hostRulesVersion 和标签上下文；响应做严格白名单校验。`executables` 别名可在内置无法识别可执行名时映射到已有 kind。
- **测试**：分类器注册表/别名、限流/单飞/失败退避、证据生命周期、Runner 请求与响应白名单、真实 Node 往返、插件检测写回状态机与集成上报优先。

### Fixed
- 移动端反复读取未变化的终端状态时，只更新已有状态文件的新鲜度，不再重复构造全量快照、递归脱敏和写出 JSON；快速路径只在最近一次成功落盘的签名与序号仍匹配、且状态文件仍为 `0600` 普通文件时生效，写盘失败、权限被放宽、变为符号链接或文件缺失时会自动重建。请求 watcher 也不再对已经同步发布的刷新或新建移动标签额外强制发布第二次。保留真实状态变化时的同步刷新、私有文件权限及写盘前脱敏。

### Changed
- 版本更新为 **1.274.0-rc3**（Build **436**）。

## [1.274.0-rc2] - 2026-12-10

### Added
- **插件清单开放 Agent 屏幕分类器声明**：新增可选 `screenProviders`（`id`、`kinds`、可选的 `executables` 别名、`export`、`ruleVersion`、`priority`）与闭集权限 `agent.screen.read`。宿主校验声明形状、Agent 种类、可执行名冲突、导出名、版本与优先级，并拒绝声明了分类器却没有对应权限的清单。SDK 升级到 `0.2.0-rc1`，同步 TypeScript 类型、JSON Schema 和校验测试。
- **权限增长重新确认**：`state.json` 记录用户在启用时确认过的权限集合；重新加载时如果插件清单多出新权限，插件自动回到关闭状态，必须再次确认才能启用。旧状态文件没有权限快照时按当前权限一次性 grandfather，并写入快照。
- **设置页同意文案**：`agent.screen.read` 明确列出可见范围（存活视口最多 16 个非空行 / 8192 字符、不含滚动历史）、可能包含回显秘密、以及当前版本尚未调用分类器。

### Changed
- 版本更新为 **1.274.0-rc2**（Build **435**）。

## [1.274.0-rc1] - 2026-12-10

### Added
- **Antigravity（agy）MCP 工具审批识别**：屏幕规则升级到 v3，新增 `Allow calling this tool?` 工具调用审批的识别，兼容 `Yes, allow tool call` / `No, deny tool call`、不同 MCP 工具名、重排选项、Unicode/ASCII 边框和折行。规则仍要求唯一选中项、至少一个肯定项和一个否定项，并保留命令审批的相似度兜底；普通日志、滚动历史和缺少选中光标时的同款菜单不会被误判为等待审批。
- **Agent 屏幕探测插件化设计文档**：给出插件声明 Agent 种类、接收屏幕快照、返回 activity/blockReason/confidence 的最小扩展点、安全边界与失败降级方案，供后续分阶段实现。

### Fixed
- **agy 审批菜单因选项文案与通用规则不匹配而漏判**：提交的 v2 规则只接受 `❯ 1. Yes` 与固定问句；v3 改为解析编号选项并把 `>` / `❯` / `›` 视为选中光标，同时识别工具审批问句。
- **高终端尾部空行把审批菜单挤出识别窗口**：屏幕读取改为只取存活视口，先过滤空行再截取最后 16 个非空行；不再因为审批菜单下方有空白或状态行而丢掉头部与选中项，也不会把已滚出视口的旧审批当成当前状态。

### Changed
- 版本更新为 **1.274.0-rc1**（Build **434**）。

## [1.273.0] - 2026-12-10

### Added
- **项目下所有标签关闭时自动删除空项目**（#90）：关闭项目分组下最后一个标签页后自动从左侧列表移除空项目并切换焦点到存活项目，避免空项目堆积。
- **MCP `send_text` 原子提交、重试幂等与断连错误码**（#81）：`send_text` 新增 `submit` 与 `idempotency_key`（`send_key` 同步支持 `idempotency_key`），单次 PTY 写入原子提交并兼容 heredoc 多行命令；`read_screen` 在运行时断连且屏幕为空时返回可区分的 `screen_unavailable` 错误码。
- **移动端单标签中枢大脑控制与实时标签直推**（#78、#87）：支持每设备独立授权新建/对话操控终端标签、实时 `push_tabs` 推送与亚秒级状态刷新。
- **侧栏展示上下文/快捷录制标签与 Agent 会话标题**（#83、#85）：合并展示快捷录制与执行安全上下文标签，并在标签行展示 Agent 会话标题。
- **MCP 独立 Token、Streamable HTTP 与密钥管理交互增强**（#75、#77）：支持受控明文选中复制（`MuseTermSecretSelectableText`）与 60 秒 Touch ID 复用窗口，以及 MCP Streamable HTTP / 独立主体凭据。

### Fixed
- **根治移动端控制与 CLI 反复弹出 macOS 钥匙串密码框**（#91）：
  - `museterm-mobile-control` 临时会话凭证改用内存持有 + `0600` 私有运行时文件 `control-token`（自动清理旧登录钥匙串残留），`museterm-control-mcp` 不再调用 `/usr/bin/security`。
  - 加固 `museterm-cli` 的 Keychain 读取：进程内持久缓存、token 轮换自动刷新重试一次、用户拒绝后立即停止且进入冷却退避（不再二次触发 `qterm-cli`）、进程内互斥锁 + 跨进程 `flock` 防止并发叠窗，`get_agent_state` / `read_session_events` 免鉴权直读。
- **增强与 WillDeep 的会话标题协作**（#89、#91）：放宽 `TerminalAgentReportedContext.title` 校验以接受中英文标点与符号，心跳缺失 `title`/`context` 时保留同 `sessionID` 已有标题，持久运行时模式下继续采样顶栏标题并按 `sessionID` 增量缓存读取 `~/.willdeep/sessions/<id>.json` 中的总结标题。
- **多标签 `⌘W`、大段文本背压、隧道租约、前台 Agent 识别与移动端 UUID 匹配修复**（#82、#84、#85、#86、#87、#88）：并顺带修复 `TerminalToolBridge.start()` 未同步落盘初始 `runtime.json` 的冷启动竞态。

### Changed
- 正式发布版本 **1.273.0**（Build **433**）。

## [1.273.0-rc4] - 2026-12-09

### Fixed
- **移动端读取标签屏幕报 `helper_request_failed`**：
  - `MuseTermCLIInstaller` 的 `selected_tab` 匹配 `tab["id"]`（完整 ID 与前缀）改为大小写不敏感，修复 WillDeep 网关发送小写 UUID 无法命中 Swift 大写 `UUID.uuidString` 标签 ID 导致 `read_screen` / `read_history` / `read_commands` / `wait_tab` 必现失败的问题。
  - `TerminalMCPDispatcher` 在移动端 `tools/list` 中移除 `read_screen` / `read_history` / `send_text` / `send_key` 不支持的 `metadata` 参数并将 `tab` 标注为必填显式 UUID，同时对 `CONTROLLED_TABS` 租约记录做大小写归一化。

### Changed
- 版本更新为 **1.273.0-rc4**（Build **432**）。

## [1.273.0-rc3] - 2026-12-09

### Added
- **移动端实时标签直推（`push_tabs`）与亚秒级状态刷新**：
  - `TerminalToolBridge` 在标签新增、关闭、切换或 Agent/运行状态发生结构性变化时，直接通过 `MobileLANGatewayManager` 的私有 stdin NDJSON 管道推送去重后的实时标签摘要给 `willdeep mobile-control`，并在移动端或 AI 租约活跃时将内容节流下调至 `0.35s`。
  - 工具桥支持同步 `refresh_state` 强刷动作与 `create_mobile_tab` 同步落盘；`museterm-control-mcp` 为 Keychain 令牌增加 3 秒内存缓存并在读取标签状态前按需刷新，同时缩短 `wait_tab` 轮询间隔以提升手机端操控 `agy` / `claude` / `codex` 的响应速度。

### Fixed
- **多标签下按 `⌘W` 误关整个窗口与隐藏多工作区残留**：
  - `TerminalCommands`、`TerminalShortcutBridge`、`TerminalKeyBinding` 与 `VisualEffectBackdrop` 统一通过主窗口注册表、非 ASCII 键盘布局回退及长按按键去重拦截 `⌘W`，确保在多标签主窗口中只关闭当前标签而不关闭或隐藏整窗。
  - 补充 `applicationShouldHandleReopen` 并在主窗口成为 key window 时确保 `TerminalToolBridge` 绑定到当前可见工作区，消除后台隐身窗口导致移动端读到旧标签快照的问题。

### Changed
- 版本更新为 **1.273.0-rc3**（Build **431**）。

## [1.273.0-rc2] - 2026-12-09

### Added
- **侧栏标签列表展示上下文/快捷录制标签与 Agent 会话标题**（#83）：
  - 回放快捷录制时自动记录录制标签，并与运行时安全上下文标签（`executionSafety.labels`）合并去重，在侧栏标签行内以胶囊徽章展示，且支持工作区恢复持久化。
  - 新增 `TerminalAgentSessionTitleParser`，统一识别并展示 `willdeep` 上报标题以及 `agy` / `codex` / `claude` 的 OSC 窗口标题与显式顶栏标题（同步支持紧凑模式悬停提示），同时过滤普通 shell / SSH 路径标题避免误报。

### Fixed
- **大段 `send_text` 触发 PTY 背压中止**（#82）：
  - 运行时主 `poll()` 事件循环改为 512 字节分片异步写入，与 `POLLIN` 回显排空交替推进，并对 canonical 模式校验 `FIONREAD` 水位，解决超过 ~1 KB 的 SSH / shell 文本发送被误判阻塞的问题。
  - 保留无重放安全底线：1.5s 无进展、总超时、客户端断开、租约释放/过期或进程退出时立即丢弃未写尾部并同步刷新 `pendingInputBytes = 0`；透传工具桥剩余超时以兼容慢速链路。
- **MCP 接管标签后无法建立或停止会话隧道**（#84）：
  - `start_session_tunnel` / `stop_session_tunnel` 透传 `controlID` / `scopedOwner`，允许当前 AI 租约持有者建立和停止隧道，并继续拒绝其他 MCP 会话或未持租约调用。
  - 运行时隧道字节发送改按当前租约状态选择 `source = .ai`（携带 `owner`、`executionIdentity` 与 15s 分片写入超时）或 `.human`，解决有 AI 租约时因硬编码 `.human` 被运行时以 `control_owned` 拒绝而卡在「正在启动」的问题。
- **移动端 / MCP `get_agent_state` 漏报前台 CLI Agent（`agy` / `claude` / `codex`）**：
  - `get_agent_state` 在运行时未绑定集成 Agent 时即时刷新前台进程采样并回退返回 App 侧检测到的 `tab.agentStatus`，同时在移动端 `list_tabs` 与 `get_agent_state` 中透出 `source` 字段，避免误报「没有运行 agy 进程」。

### Changed
- 版本更新为 **1.273.0-rc2**（Build **430**）。

## [1.273.0-rc1] - 2026-12-09

### Added
- **移动端单标签中枢大脑控制与连接连续性**：
  - 移动端接入支持状态持久化与 `--access-epoch` 身份延续、指数退避自动恢复、防闲置休眠断言，以及开启移动接入时关闭窗口后台驻留。
  - 在「设置 › 移动端接入」设备卡片新增按设备独立的「允许新建终端标签」（`can_create_terminal_tab`）与「允许对话操控终端标签」（`can_control_terminal`）开关。
  - 移动端受控 MCP Helper（`museterm-control-mcp`）声明 `museterm_terminal_tabs` 与 `museterm_terminal_control` 能力，向 Mac 侧 WillDeep 中枢大脑开放受限且脱敏的 `read_screen` / `read_history` / `read_commands` / `wait_tab` 以及单标签受控输入工具；保持 `create_mobile_tab` 仅宿主直调、密钥库/SSH 配置启动/快捷方式/鼠标完全隔离。
  - 单窗口冷启动自动折叠未打开的已保存工作区记录，避免终端标签滞留不可见。

### Fixed
- **MCP 接管租约与输入通道可靠性**：
  - `TerminalToolBridge` 持有防 App Nap 活动断言，改用文件系统事件监听 `requests/` 并将定时器加入 `.common` RunLoop，消除后台节流与超时假死。
  - 请求增加 `expiresAt`，Ruby MCP Helper 超时在 `ensure` 立即清理待处理请求文件，防止超时后延迟重放或重复执行。
  - AI 输入安全检查改为非模态校验，不再弹出 `NSAlert.runModal()` 阻塞主线程。
  - PTY 写入遇 `EAGAIN` 背压立即失败（`pty_backpressure`）并丢弃未写出的 AI 尾部输入，不再静默报成功或恢复后重放。
  - 拆分 `TerminalAIControlError` 并暴露 `aiLastLeaseReleaseReason`；修复 SSH 连接观察与 `takeover_tab` 的 `controlEpoch` 竞态；强制 MCP `send_text` / `send_key` 使用显式标签 UUID；`bindAgent` 或 SSH 会话断开时自动释放租约，避免标签状态错位。

### Changed
- 版本更新为 **1.273.0-rc1**（Build **429**）。

## [1.272.0-rc4] - 2026-12-08

### Fixed
- 指纹通过后「查看 / 复制」仍然没有结果：系统 Touch ID 对话框关闭后，应用激活状态需要一小段时间才恢复，原来的判断在恢复前就放弃并静默返回。现在会在 1.5 秒内等待窗口重新激活；确实切到别的应用则不展示。读取授权缓存也只在操作结束时应用仍然不在前台才丢弃，修复连续查看时每次都要求指纹的问题。

### Changed
- 版本更新为 **1.272.0-rc4**（Build **428**）。

## [1.272.0-rc3] - 2026-12-08

### Fixed
- 密钥设置里「添加 / 查看 / 复制」在系统 Touch ID 对话框出现时会被应用自己取消：系统授权对话框以独立进程取得前台焦点，应用把它当成「用户切走」并取消了正在等待指纹的请求，界面没有错误提示。现在应用不再中途取消授权，改为操作结束后立即丢弃读取授权缓存；窗口仍在后台时不展示密钥值，切换窗口、锁屏和休眠仍会清理缓存。

### Changed
- 版本更新为 **1.272.0-rc3**（Build **427**）。

## [1.272.0-rc2] - 2026-12-08

### Fixed
- Agent 徽标在状态未知时只显示品牌图标（`agy` 使用 Antigravity 官方品牌字形），不再叠加问号角标；working、idle、blocked、exited 角标保持不变，辅助说明仍标明状态未知。

### Changed
- 版本更新为 **1.272.0-rc2**（Build **426**）。

## [1.272.0-rc1] - 2026-12-08

### Added
- MCP 独立访问 token：每 token 有效期、工具权限、录制 UUID allow/deny 与目标执行上下文策略；设置页一次性展示原值，仅保存摘要。
- Streamable HTTP（`2025-11-25`）：`POST /mcp` 支持 JSON 与单事件 SSE，`GET` 明确 405，`DELETE` 结束会话；默认关闭、仅监听 loopback，逐请求 Bearer、Host／Origin 校验与会话隔离。
- 终端执行上下文：录制显式标记与 SSH 目标 hook 规则合并为 runtime 权威状态；受限 token 在上下文冲突时拒绝租约、输入与播放，标记先于首字节，冲突时撤销旧租约并清空待写队列。
- 侧栏新增 `agy` Agent 检测与 Antigravity 官方品牌字形徽标（字形来自本机安装的 Antigravity 资源）；未添加未经证实的 working／idle 屏幕规则。
- 受控密钥使用 `secret_use`：Agent 只传注册模板 UUID 与 `muse-secret-ref` 绑定；本机审批绑定 tab／generation／control epoch／模板版本／策略版本，明文仅经 runtime 受保护 stdin 通道投递，默认只回固定状态，声明字段才投影。
- `secret_capture_kubernetes` 请求校验与 fail-closed 路径：当前受保护通道无法证明已登录 tab 的集群身份，固定返回 `protected_channel_unavailable`，不落库、不降级 shell。

### Fixed
- 密钥设置页的同一条目查看／复制使用固定 60 秒的应用内认证窗口，换条目、修改、删除、轮换、工具生成及通用读取仍逐次验证；不复用设备解锁证据，失败、取消、失活及页面退出撤销窗口。
- 明文支持原生选区复制，快捷键、右键及文本系统导出统一使用仅本设备、隐匿／临时标记和 15 秒所有权清理，禁用 Services 与拖出选区的旁路。
- 同一终端进程的运行时快照按 revision 单调更新，阻止迟到的 Agent 查询响应覆盖较新的租约状态，尤其是后台释放后被旧有主快照恢复的路径。120 秒无输入／续租自动释放规则保持不变。
- 接管与续租 ACK 返回前重新检查当前进程代次、控制 epoch、owner 和到期时间；已被较新释放状态取代或已到期的旧成功响应按控制权变更拒绝。

### Changed
- 版本更新为 **1.272.0-rc1**（Build **425**）；Build 高于已安装的 1.271.0（424）。

## [1.271.0-rc2] - 2026-12-08

### Changed
- 发布 CI 改为只读质量检查，覆盖 PR、主分支、版本标签和手动历史标签验证；移除重复创建 GitHub Release 的入口。
- 自动核对 AppVersion、Xcode 全部版本配置、发布记录和产品／架构版本；标签须与实际检出树匹配并已合入默认分支，输出 JSON 与 Markdown 报告。
- CI 工具候选版本更新为 **1.271.0-rc2**（Build **425**）；此次不发布新的安装包，不改变既有正式标签。

## [1.271.0] - 2026-12-08

### Added
- 下载改为先输入远端文件路径，再选择本机文件夹；自动沿用远端文件名，同名文件自动添加序号，不覆盖已有文件。
- 上传和下载显示当前文件的进度、已传输量／总量及工具提供的平均速度；保留跨输出分块的文件名、总量和最终速率，进度更新限流且等待 stderr 完整收尾。

### Fixed
- 多跳 SSH 传输转义控制字节、限制发送窗口并等待后台接收确认，避免协议数据丢失；取消恢复保留原始错误，探测兼容 Bash、Zsh 和 fish。
- 旧录制缺少受保护输入时仍可保留录制并修复；保存失败时保留窗口内草稿供重试，避免停止录制后丢失步骤。

### Changed
- 取消按钮移到第二行，避免挤压上传／下载按钮。三个传输按钮的整块背景均可点击，保持原有禁用语义。
- 密钥与录制受保护输入统一使用 MuseTerm 私有加密库，并显示来源和引用；仍被录制引用的密钥不能删除。旧版独立密钥管理的钥匙串条目保留原处，不自动迁移；旧快捷录制数据只读导入。
- 密钥库文件模式的访问边界及备份要求见 [密钥读写边界](docs/MUSETERM_SECRET_BOUNDARY.md)；触控 ID 验证 App 内的敏感操作，不参与文件解密。
- 版本更新为 **1.271.0**（Build **424**）。

## [1.271.0-rc1] - 2026-12-08

### Added
- 下载改为先输入远端文件路径，再选择本机文件夹；自动沿用远端文件名，同名文件自动添加序号，不覆盖已有文件。
- 上传和下载显示当前文件的进度、已传输量／总量及工具提供的平均速度；保留跨输出分块的文件名、总量和最终速率，进度更新限流且等待 stderr 完整收尾。

### Changed
- 取消按钮移到第二行，避免挤压上传／下载按钮。三个传输按钮的整块背景均可点击，保持原有禁用语义。
- 版本更新为 **1.271.0-rc1**（Build **423**）。

## [1.270.0-rc6] - 2026-12-08

### Fixed
- ZMODEM 向 Runtime 发送数据改为单块等待确认，块大小限制为 16 KiB，并将发送窗口限制为 32 KiB，避免连续输出超过队列或编码帧上限而静默丢失协议字节。
- 标准输出只由单个读取器处理，最后一块的写入确认与输出 EOF 都完成后才报告退出，避免收尾帧竞争。
- 远端探测在独立 POSIX shell 中执行，兼容 fish 提示符；结束标记由退出处理输出。
- 取消恢复在收到发送确认后才开始计时；恢复超时保留原始传输失败原因。

### Changed
- 版本更新为 **1.270.0-rc6**（Build **421**）。

## [1.270.0-rc5] - 2026-12-08

### Fixed
- ZMODEM 手动和自动上传统一转义控制字节，避免交互式多跳 SSH 把文件内容解释为 `~#`、`~.` 等本地转义命令。
- 远端工具探测使用独立随机标记并匹配完整结果行，不再把命令回显中的标记误认为远端缺少 rz/sz 或不支持传输。
- 失败、取消和超时时取消远端传输，按本次命令的结束标记恢复终端；保留结束标记后同批到达的提示符和后续输出，旧传输的延迟输出不能写入新会话。
- mosh 会话在启动传输前给出明确提示。

### Changed
- 版本更新为 **1.270.0-rc5**（Build **420**），包含 rc4 的密钥导入与录制保存容错。

## [1.270.0-rc4] - 2026-12-08

### Fixed
- 旧录制导入改为部分导入：缺失或损坏的受保护值保留为未解析步骤，不再让整库列表变空或阻止新录制保存；旧版仅存于 Keychain 的录制受保护值会在首次导入时回收。
- 停止录制时若落盘失败，录制步骤保留为窗口内草稿，提供“重试保存录制”按钮。后续保存其他录制不丢弃草稿，保存成功前不向自动化暴露。草稿只在当前窗口存活，退出前需重试保存。
- 密钥创建和修改提交成功后不再二次读取列表，避免把已落盘的操作误报为失败。

### Changed
- 新库版本更新为 **1.270.0-rc4**（Build **419**）。

## [1.270.0-rc3] - 2026-12-07

### Changed
- 版本更新为 **1.270.0-rc3**（Build **418**），用于本地打包安装已合入的私有密钥库；1.270.0-rc1/rc2 为未合入草稿编号。
- 同步产品概览中的录制库路径，改为 MuseTerm 私有统一加密库。

## [1.270.0-rc1] - 2026-12-07

### Added
- 快捷录制的受保护输入与手动密钥统一保存在 MuseTerm 私有加密库中；密钥条目显示来源和完整录制引用，存在引用时界面和存储层均拒绝删除。
- 删除录制或步骤只解除引用，密钥保留至用户单独删除。编辑器支持暂存新值、绑定已有密钥或移除步骤，保存时原子提交；取消不改库。
- 首次只读导入旧录制库，保留原始文件；旧目录缺失时按空库处理。缺失或损坏的受保护输入会阻止回放继续执行。

### Fixed
- 托管单元测试默认使用按进程隔离的临时目录，不再读写真实用户的密钥库或旧录制目录。

### Changed
- 新库版本更新为 **1.270.0-rc1**（Build **417**）。

## [1.269.0-rc4] - 2026-12-07

### Fixed
- 「设置 › 自动化 › 密钥」改用和快捷录制同类的本地 AES-GCM 加密存储，不依赖 macOS 钥匙串或专用描述文件。名称和引用可直接加载，应用内敏感操作仍逐次确认触控 ID。
- 密钥管理与快捷录制使用独立文件及随机加密密钥；插件沙箱禁止访问新库。旧版钥匙串条目保留原处，不自动导入或删除。

### Changed
- 版本更新为 **1.269.0-rc4**（Build **416**），以区分此前未发布的钥匙串修复构建。

## [1.269.0-rc2] - 2026-12-07

### Added
- 新增「设置 › 自动化 › 密钥」。可用本机钥匙串生成、导入、查看、复制、修改和删除密钥；每次敏感操作独立验证触控 ID，明文展示和剪贴板清理窗口均为 15 秒。
- 已配对且获准写入的 CLI/MCP 可以请求生成密钥；用户批准后只获得引用，不提供读取明文或向普通终端注入密钥的接口。

### Security
- 在 CLI 请求文件、App 写入入口、终端工具快照和模型解释上下文接入强制脱敏或拒绝逻辑。原有移动端限权工具清单保持不变。

### Fixed
- 修复多跳 SSH 会话隧道启动时，大体积远端助手被终端运行时拒绝后持续等待的问题。助手按分块确认上传，失败或取消时停止后续传输并恢复远端终端。
- 上传助手的 PTY 空闲等待调整为兼容 `stty` 的 20 秒，避免远端终端过早结束分块接收。

### Changed
- 功能版本提升为 **1.269.0-rc2**，构建号递增为 **414**。

## [1.268.0-rc4] - 2026-12-05

### Fixed
- 分离 CLI 工具定义与执行入口，所有 CLI/MCP 测试和后台代理上报验收直接加载定义，不再依赖入口行文字；普通 CLI 与手机限权助手的分发行为不变。

### Changed
- 构建号从 **411** 递增为 **412**。

## [1.268.0-rc3] - 2026-12-05

### Fixed
- 恢复生成的 CLI 入口约定，使 CLI 与 MCP 测试可以加载工具定义而不执行入口；手机控制助手仍只能进入受限 MCP 模式。

### Changed
- 构建号从 **410** 递增为 **411**。

## [1.268.0-rc2] - 2026-12-05

### Fixed
- 手机专属空间只为从未有 Agent 状态的标签新建上报身份。已有身份和状态完整保留，可用 `get_agent_state` 查看。旧终端服务拒绝手机绑定。
- 手机上的 Agent 状态返回 `lastResult`，保留最近一次执行结果。
- 网关启动失败后按进程回收。启动超时且忽略终止信号的子进程会被强制结束，回收后可重试。

### Changed
- 构建号从 **409** 递增为 **410**。

## [1.268.0-rc1] - 2026-12-05

### Added
- 公网配对使用独立的 MuseTerm 专属空间，不再在 Mac 上逐条分享普通 WillDeep 会话。配对设备可在手机上继续新建对话。专用工具只提供查看标签、查看 Agent 状态和绑定，不允许终端输入。此功能需要 WillDeep CLI `0.178.0-rc1` 或更新版本，以及 WillDeep Android `1.29.0-rc1` 或更新版本。

### Changed
- 「移动端接入」默认选通过互联网，但仍需显式开启。局域网接口、端口和 WillDeep 手动路径移到「高级设置」。自动探测可跳过不支持当前网关的旧 WillDeep 可执行文件。
- 构建号从 **408** 递增为 **409**。

## [1.267.0-rc1] - 2026-12-04

### Added
- 「移动端接入」增加连接方式选择：保留现有“局域网直连”，新增默认关闭的“通过互联网”。公网模式使用 WillDeep 的 `mobile-public` 子命令和固定公网入口，不改变现有局域网路径，也不开启 WillDeep 的全 Runtime 中继；界面提示 Mac 需保持在线。
- 公网模式沿用 `MTR1:` 二维码（房间、路由凭据、网关认领码、证书指纹与到期时间），严格按共享合同校验；公网配对只生成 `MTR1:` 码，不会在编码失败时退回局域网码。
- 探测按当前连接方式检查 CLI 能力：局域网要求 `mobile-lan`，公网要求 `mobile-public`；公网网关的 `ready` 地址必须是 `https://127.0.0.1:<port>`，否则拒绝启动。
- 连接方式只能在网关未运行时切换；运行中需先关闭移动端接入。

### Changed
- 版本从 **1.266.0-rc3** 递增为 **1.267.0-rc1**，构建号从 **407** 递增为 **408**。

## [1.266.0-rc3] - 2026-12-04

### Changed
- 手机配对二维码只携带证书的 SHA-256 指纹，由手机在 TLS 握手中核对网关证书指纹后再配对；同一测试载荷的二维码从 **71×71** 缩到 **35×35**，默认显示区域保持 240pt 并带白边。旧版 Android 仍可切换「使用旧版兼容码」。
- 构建号从 **406** 递增为 **407**。

## [1.266.0-rc2] - 2026-12-04

### Changed
- 手机配对二维码默认使用更短的编码，只携带地址、端口、到期时间、认领码和证书，并扩大显示区域、增加白边；旧版 Android 可切换「使用旧版兼容码」。
- 配对码实际有效期为五分钟，界面按剩余时间倒计时并在到期后隐藏二维码；「全部刷新」只更新工作区、会话与设备列表，不再悄悄替换正在显示的配对码。
- 构建号从 **405** 递增为 **406**。

### Fixed
- 刷新配对码期间会先隐藏旧码，避免发送失败后继续展示已失效的二维码。

## [1.266.0-rc1] - 2026-12-04

### Added
- 「移动端接入」让已配对的兼容版 WillDeep Android 在同网接回 Mac 上的后台聊天，无需终端标签。可以按设备分别授权查看、发送，以及在指定已登记工作区内新建聊天。网关默认关闭，不会静默更换或重启 Daemon。

### Changed
- 构建号从 **404** 递增为 **405**。

## [1.265.0] - 2026-12-03

### Added
- 从录制捷径的行菜单在外部文本编辑器修改该条的输入步骤和等待时间，保存后回到 MuseTerm 应用修改。受保护输入不导出明文。
- 为每条录制捷径添加、改名或移除标签。标签在名称下方显示，侧栏较窄时显示其余标签的数量，悬停可查看完整列表。

### Changed
- 正式版本升级为 **1.265.0**，构建号为 **404**。

## [1.264.0-rc13] - 2026-12-03

### Fixed
- 终端后台临时断线时，短暂重试失败后改为每 5 秒继续自动重连；恢复时接回原进程，不重放输入，断线期间保留手动重连入口。会话身份变化和不兼容错误仍停止重试。
- 后台输入及输入预检通道临时不可用时主动重启输出订阅，短暂恢复后再次断线仍继续报告连接状态；自动重连提示保持到原会话确认恢复。
- 补全测试目标的 Info.plist 生成配置，让签名构建前的完整回归测试可以运行。

### Changed
- 版本从 **1.264.0-rc12** 递增为 **1.264.0-rc13**，构建号从 **401** 递增为 **402**。

## [1.264.0-rc12] - 2026-12-02

### Fixed
- 同尺寸重开时，仅在上报状态的 WillDeep 仍持有原前台进程组时请求重绘；WillDeep 已退出、由其他程序接管终端时不触发自动重绘。

### Changed
- 设置 › AI 的模型候选改为自动分行展示，不再需要横向滚动才能看到后面的模型；窄窗口下仍逐个排列。
- 版本从 **1.264.0-rc11** 递增为 **1.264.0-rc12**，构建号从 **400** 递增为 **401**。

## [1.264.0-rc11] - 2026-12-02

### Fixed
- 修复同尺寸重开 MuseTerm 时，正在运行的 WillDeep 只回放到截断后的增量输出，导致输入区底色和状态栏缺格。查看器用原 PTY 请求重绘，不发送按键或重新启动会话。

### Changed
- 版本从 **1.264.0-rc10** 递增为 **1.264.0-rc11**，构建号从 **399** 递增为 **400**。

## [1.264.0-rc10] - 2026-12-02

### Fixed
- 修复独立终端后台丢弃 Kitty Graphics 放置确认、帧确认和错误回复的问题，避免等待回包的本地或 SSH 图片工具超时。图片传输和输入权限不变。

### Changed
- 版本从 **1.264.0-rc9** 递增为 **1.264.0-rc10**，构建号从 **398** 递增为 **399**。

## [1.264.0-rc9] - 2026-11-27

### Fixed
- 展开和紧凑侧栏的标签行只在展示状态变化时更新，终端持续输出不再反复触发标签行求值。

### Changed
- 版本从 **1.264.0-rc8** 递增为 **1.264.0-rc9**，构建号从 **397** 递增为 **398**。

## [1.264.0-rc8] - 2026-11-27

### Fixed
- 命令输出摘要先检查诊断关键词的前缀，再对候选行执行原有匹配，减少持续刷屏时的主线程开销。

### Changed
- 版本从 **1.264.0-rc7** 递增为 **1.264.0-rc8**，构建号从 **396** 递增为 **397**。

## [1.264.0-rc7] - 2026-11-26

### Fixed
- 侧栏标签与终端顶部使用同一个标题，恢复当前目录名的显示。标题过长时会截断，悬停可查看全名，Agent 任务名可在状态图标上查看。

### Changed
- 版本从 **1.264.0-rc6** 递增为 **1.264.0-rc7**，构建号从 **395** 递增为 **396**。

## [1.264.0-rc6] - 2026-11-26

### Fixed
- 重开应用接回仍在运行的终端时，按原有行列数和尺寸变化顺序恢复输出，避免终端程序的旧状态栏残留。

### Changed
- 版本从 **1.264.0-rc5** 递增为 **1.264.0-rc6**，构建号从 **394** 递增为 **395**。

## [1.264.0-rc5] - 2026-11-26

### Fixed
- 持续输出时，命令摘要复用内容相同的尾部窗口，对不可能匹配的文本跳过正则扫描，并合并同一快照的命令状态更新，减少主线程开销。

### Changed
- 版本从 **1.264.0-rc4** 递增为 **1.264.0-rc5**，构建号从 **393** 递增为 **394**。

## [1.264.0-rc4] - 2026-11-26

### Fixed
- 终端持续刷屏时，历史快照复用未变行的 UTF-8 导出结果，减少主线程重复转换滚屏内容的开销。

### Changed
- 版本从 **1.264.0-rc3** 递增为 **1.264.0-rc4**，构建号从 **392** 递增为 **393**。

## [1.264.0-rc3] - 2026-11-26

### Fixed
- 性能报告保留带源码位置的应用调用帧及其映像标识，同时继续移除源码路径和行号。

### Changed
- 版本从 **1.264.0-rc2** 递增为 **1.264.0-rc3**，构建号从 **391** 递增为 **392**。

## [1.264.0-rc2] - 2026-11-26

### Fixed
- 性能报告优先保留所有线程的调用栈。达到大小上限时，为每个线程保留入口帧，并标记已省略后续帧。

### Changed
- 版本从 **1.264.0-rc1** 递增为 **1.264.0-rc2**，构建号从 **390** 递增为 **391**。

## [1.264.0-rc1] - 2026-11-26

### Added
- 设置 › 行为新增「共享性能报告」。开启后，MuseTerm 在持续高 CPU 时向 some.im 上报进程性能指标，便于区分前台和后台的性能问题。默认开启，可随时关闭。

### Changed
- 功能版本提升为 **1.264.0-rc1**，构建号递增为 **390**。

## [1.263.0-rc2] - 2026-11-24

### Fixed
- 启用插件的确认框挂在设置窗口上。原先的独立确认框在辅助功能接口里读不到标题和按钮。

### Changed
- 功能版本从 **1.263.0-rc1** 调整为 **1.263.0-rc2**，构建号从 **388** 递增为 **389**。

## [1.263.0-rc1] - 2026-11-24

### Added
- 设置里新增插件页：按 `~/Sites/museterm-plugins-manifest/` 的索引安装，或从本地目录安装。安装后默认关闭，启用前用中文列出每一项权限能看到什么。
- 命令面板显示已启用插件的静态行。执行只调清单里写明的导出，`message` 由应用弹出，`fill` 必须先确认再写入一行，不按回车。
- AI 命令浮层单独一区显示插件候选，每个插件最多两条，同时最多四个插件，并标出来源。插件超时不影响内置候选；插件候选的填入走确认，不走内置 AI 的直接写入。
- 录制保存完成后，只把白名单里的元数据交给拿了 `recording.observe` 的插件。不交事件字节，不交受保护输入。
- 插件进程先过 Seatbelt：读不了家目录、录制目录、工具桥目录和钥匙串，也连不出去。插件自己的目录和临时目录仍然可读。

### Changed
- 功能版本从 **1.262.0-rc2** 提升为 **1.263.0-rc1**，构建号从 **387** 递增为 **388**。
- 插件索引不在应用仓库。新插件向 <https://github.com/niuwoai/museterm-plugins-manifest> 提拉请求。应用安装时读本机的 `~/Sites/museterm-plugins-manifest/`。

## 插件 SDK：@niuwoai/museterm-plugin [0.1.0-rc1] - 2026-11-23

### Added
- 新增 `npm/museterm-plugin`：插件清单的 TypeScript 类型、JSON Schema 和校验。能拒绝缺字段、缺 `en` 或 `zh-Hans`、四项之外的权限、不是 1 的 `schemaVersion`，以及生命周期脚本和 `file:`、`link:`、git 依赖。
- 版本范围只接受精确版本、`*` 和 `>=`。正式版比同号 rc 新，所以 `>=1.262.0` 不覆盖 `1.262.0-rc2`。
- 此版本只属于 SDK，尚未发布，不变更 MuseTerm 应用版本。应用不生成插件进程，也不读插件目录。

## [1.262.0-rc2] - 2026-11-21

### Added
- 新增独立的全局 SSH 命令追踪开关，与连接级 Shell 钩子共同控制新建或重连会话的追踪，不再与多行粘贴确认绑定。

### Fixed
- 内置 SSH 追踪脚本不再触发普通多行粘贴确认；用户输入仍按原安全策略处理，异步排队不会混淆输入来源。
- 调整窗口后切换标签时重新同步终端布局和实际 PTY 尺寸，使前台子进程收到 SIGWINCH 并按新尺寸重绘。

### Changed
- 版本从 **1.262.0-rc1** 递增为 **1.262.0-rc2**，构建号从 **386** 递增为 **387**。

## [1.262.0-rc1] - 2026-11-20

### Added
- 侧栏分区记住展开和收起状态；冷启动首屏恢复上次选择，多个窗口即时同步，没有手动调整过的分区仍沿用原来的默认状态。
- 隐藏后再显示、调整分区顺序或整体收起侧栏时，保留各分区的展开选择。

### Changed
- 功能版本从 **1.261.0-rc4** 提升为 **1.262.0-rc1**，构建号从 **385** 递增为 **386**。

## [1.261.0-rc4] - 2026-11-20

### Changed
- 无损压缩默认 App 图标的 10 张 PNG，以及猫、默认预览、狗、狐狸、猫头鹰、熊猫共 6 张图标 PNG，合计减少 **291,594 字节**；图片尺寸、RGBA 像素与原生 sRGB 渲染保持一致。
- 保留当前 1120×909 主界面截图，继续移除重复的企鹅备选图标资源。
- 版本从 **1.261.0-rc3** 递增为 **1.261.0-rc4**，构建号从 **384** 递增为 **385**。

## [1.261.0-rc3] - 2026-11-20

### Fixed
- SSH 进程结束后，先解析已接收的输出并恢复普通屏幕、光标与终端交互模式，再显示断连或自动重连提示，避免提示叠进残留的 TUI 界面。
- 断连清理保留普通屏幕与滚动历史，重连继续复用原标签；仅查看器失联、后台进程仍存活时不执行退出清理。
- 同时恢复覆盖写入及默认的备用屏幕滚轮行为，丢弃未完成的控制序列后再写入本地诊断；诊断引用中的控制字符按文本显示，避免后续输入错位或提示丢失。

### Changed
- 版本从 **1.261.0-rc2** 递增为 **1.261.0-rc3**，构建号从 **383** 递增为 **384**。

## [1.261.0-rc2] - 2026-11-17

### Fixed
- 点击自定义皮肤卡片、右键“编辑此皮肤”或任意复制并修改操作后，设置页会平滑滚动到页面底部的编辑面板。

### Changed
- 版本从 **1.261.0-rc1** 递增为 **1.261.0-rc2**，构建号从 **382** 递增为 **383**。

## [1.261.0-rc1] - 2026-11-17

### Added
- 皮肤卡片支持右键菜单：内置皮肤可复制为自定义皮肤或复制后立即修改；自定义皮肤可编辑、复制或删除。

### Changed
- 版本从 **1.260.0-rc1** 升级为 **1.261.0-rc1**，构建号从 **381** 递增为 **382**。

## [1.260.0-rc1] - 2026-11-17

### Added
- 终端设置的皮肤页现可复制当前皮肤；副本会自动命名并避开重名，创建后立即选中。
- 自定义皮肤支持独立命名、删除，并可编辑终端前景、背景、光标和完整 ANSI 16 色；配置会在重启后保留。

### Changed
- 版本从 **1.259.0-rc5** 升级为 **1.260.0-rc1**，构建号从 **380** 递增为 **381**。

## [1.259.0-rc5] - 2026-11-17

### Fixed
- 右侧图片列仅在有缩略图时占用宽度；粘贴失败提示不会撑开空列，删除最后一张图片或收到空列表后恢复终端完整宽度。无图时的实际图片粘贴错误改为终端右上方浮动提示。
- 普通文本粘贴不再被误判为图片粘贴失败，也不再显示“剪贴板中没有可用的图片”。

### Changed
- 版本从 **1.259.0-rc4** 递增为 **1.259.0-rc5**，构建号从 **379** 递增为 **380**。

## [1.259.0-rc4] - 2026-11-16

### Added
- “终端设置 → 侧栏”的分区列表增加拖动把手，可将分区拖到另一行调整顺序，拖入目标行会高亮；沿用侧栏原有的拖放规则与偏好存储，排序会立即反映到侧栏并在重启后保留。上移、下移和显隐开关继续可用。
- 图片列中程序拒绝的粘贴会在缩略图下显示可读原因（如数量上限、非 PNG、过大等）；无法在本列展示粘贴预览时给出对应提示。
- 当前标签因原进程已结束而隐藏、或工作区恢复记录不完整时，说明原因与可采取的操作。

### Fixed
- 修复右侧图片列点击删除后无法移除终端程序草稿图片的问题：运行时输入队列现在严格校验 OSC 7771 图片帧，再将不含像素的短描述用于输入审批与记录，完整帧发送给程序。图片粘贴按写入确认逐帧发送，分片优先于后续普通输入且仅发送给同一次接入的程序，避免较大图片填满队列或误送；发送失败只移除该次粘贴的待确认缩略图，缩略图已满时不发送图片。图库帧描述不会混入随后命令的安全检查。
- 图片帧在运行时队列中未能入队时，显示现有的输入错误状态，避免删除操作静默无效。

### Changed
- 版本从 **1.259.0-rc3** 递增为 **1.259.0-rc4**，构建号从 **378** 递增为 **379**。

## [1.259.0-rc2] - 2026-11-13

### Fixed
- AI 命令输入条的服务和模型菜单现在可以点选。菜单项显式指定动作接收者，并保留其生命周期；切换服务后会读取对应服务的 API Key，修复点选后不会切换和误用旧服务凭据的问题。
- AI 命令输入区默认预留两行高度，输入多行时可继续扩展。
- 在输入条里切换服务再切回时，恢复本轮选过的模型；切回设置中的自定义服务时，恢复其已保存模型，避免自定义服务及 Azure OpenAI 的模型变为空。

### Changed
- 版本从 **1.259.0-rc1** 递增为 **1.259.0-rc2**，构建号从 **376** 递增为 **377**。

## [1.259.0-rc1] - 2026-11-13

### Added
- AI 命令输入条增加服务和模型两个联动选择框。选定服务后，模型列表换成该服务可发现的模型，默认包含 Ollama 和 Magpie 本地网关。这次选择只用于当前这一轮生成，不改设置里保存的 Provider。

### Changed
- 功能版本从 **1.258.0-rc3** 提升为 **1.259.0-rc1**，构建号从 **375** 递增为 **376**。

## [1.258.0-rc3] - 2026-11-12

### Changed
- AI 接管某个标签时，MuseTerm 在后台不再为该标签的任务完成发送系统通知；人在处理这个标签时，后台完成任务仍照常通知。失败、响铃、进程退出和需要回答的事项不受影响。
- 版本从 **1.258.0-rc2** 递增为 **1.258.0-rc3**，构建号从 **374** 递增为 **375**。

## [1.258.0-rc2] - 2026-11-08

### Added
- MCP `preview` 可以直接收一张 base64 图片，在来源终端右侧的预览区打开，不必先落成本机文件。图片仍限制 20 MiB，可带一个不含路径的短标题。

### Changed
- 版本从 **1.258.0-rc1** 递增为 **1.258.0-rc2**，构建号从 **373** 递增为 **374**。

## [1.258.0-rc1] - 2026-11-08

### Added
- 终端右侧新增图片列。标签里的程序发出私有 OSC 7771 序列后，右侧自动展开一列窄缩略图；点缩略图看大图，草稿图片带删除图标。没有图片时列收起，标签仍是完整的字符终端。
- 粘贴图片时，已接入该序列的程序（如 willdeep）会立刻看到缩略图；程序拒绝时缩略图标为未接收，可直接删掉。
- 协议说明见 [图片列协议](docs/GALLERY_PROTOCOL.md)。

### Changed
- 功能版本从 **1.257.0-rc3** 提升为 **1.258.0-rc1**，构建号从 **372** 递增为 **373**。

## [1.257.0-rc3] - 2026-11-08

### Fixed
- 设置中的 Keychain 配对失败时显示 macOS 错误码和系统说明，不再只显示“无法创建 Keychain 配对”。
- 版本从 **1.257.0-rc2** 递增为 **1.257.0-rc3**，构建号从 **371** 递增为 **372**。

## [1.257.0-rc2] - 2026-11-08

### Fixed
- MCP `send_mouse` 在 X10 编码无法表示的第 223 列/行之外明确拒绝点击，避免静默落到错误单元格；SGR-pixel 编码使用目标单元格中心的实际像素坐标。
- 版本从 **1.257.0-rc1** 递增为 **1.257.0-rc2**，构建号从 **370** 递增为 **371**。

## [1.257.0-rc1] - 2026-11-07

### Added
- MCP 新增 `send_mouse(tab, column, row, button)`，向已接管且启用鼠标报告的 TUI 发送终端单击事件；坐标从 1 开始，支持左键、中键和右键，默认左键，不控制 macOS 系统指针。

### Fixed
- 标签、项目和悬浮终端仅在前台存在任务时提示关闭确认；空闲 shell 可直接关闭，前台进程状态不可用时仍保留确认。

### Changed
- 功能版本从 **1.256.0-rc11** 提升为 **1.257.0-rc1**，构建号从 **369** 递增为 **370**。

## [1.256.0-rc11] - 2026-11-07

### Fixed
- 关闭标签、分屏布局标签、项目或分离终端时，仅当前台任务运行时提示确认；空闲 shell 或全部空闲的分屏直接关闭。多分屏内仍有任一前台任务时保留确认。
- 版本从 **1.256.0-rc10** 递增为 **1.256.0-rc11**，构建号从 **368** 递增为 **369**。

## [1.256.0-rc10] - 2026-11-06

### Fixed
- 修复最小宽度侧栏顶部工具行撑宽内容，导致“项目”行加号和侧栏边缘被裁切的问题；工具行适配 220pt，滚动内容跟随实际视口宽度并为系统常驻滚动条让出空间，项目操作按钮完整显示并保留至少 14pt 右侧留白。
- 项目导入与新建按钮使用一致的 24pt 点击区域；88pt 折叠侧栏将操作按钮放到标题下方，避免与标题相互挤压。
- 版本从 **1.256.0-rc9** 递增为 **1.256.0-rc10**，构建号从 **367** 递增为 **368**。

### Documentation
- README 更新新版界面截图、MCP 接管与人工解锁的真实录屏 GIF/MP4，以及 Claude Code 的接入和写入授权步骤。

## [1.256.0-rc9] - 2026-11-03

### Fixed
- 主窗口恢复原生标题栏样式，仅隐藏标题文字，并让终端内容避开标题栏；恢复空白处的双击缩放/还原和拖动行为，双击动作遵循 macOS“桌面与程序坞”设置，窗格标题与分屏按钮保留各自的点击行为。
- 版本从 **1.256.0-rc8** 递增为 **1.256.0-rc9**，构建号从 **366** 递增为 **367**。

## [1.256.0-rc8] - 2026-11-02

### Fixed
- 默认皮肤改为“午夜岩蓝”（Midnight Slate），适用于新安装、尚未选择皮肤或保存值无效的情况；保留用户已经保存的有效皮肤选择。
- 本次发布同时包含尚未对外发布的 rc7 冷启动修复：后台丢失后恢复可用的普通本地 shell，保持项目/分屏布局，处理并发启动与创建期间退出，不重放旧启动命令；恢复提示不再遮挡终端文字。
- 版本从 **1.256.0-rc7** 递增为 **1.256.0-rc8**，构建号从 **365** 递增为 **366**。

## [1.256.0-rc7] - 2026-11-02

### Fixed
- 修复电脑重启或终端后台退出后，打开应用只剩空白和无效重连提示的问题。后台明确确认原进程已不存在时，已保存的普通本地 shell 会在原目录重新打开，保留项目和分屏布局，提示原任务未恢复；不重放 Profile 启动命令。仍存活的原会话继续按 UUID 和代次附着；SSH、自定义程序、已删除 Profile 和未知配置不会自动重建，已结束的会话提供新建本地终端入口。
- 首次连接尚未发送创建请求或后台明确拒绝创建时，保留后续重试资格；发送前同步保存待创建身份，修复恢复期间退出、确认尚未应用导致下次持续断连的问题。未知创建结果只允许在验证过的后台身份中接回，不跨身份猜测；缺失的 SSH 会话不再显示无效的 SSH 重连按钮。
- 修复多个终端同时冷启动时，身份文件刚发布或竞争服务锁的辅助进程提前退出导致的误报；重新验证就绪状态并等待共享后台，不停止已存活的后台。恢复失败的窗格保持可见，不再连带隐藏正常分屏；主窗口和悬浮窗口的恢复提示独立占行，不遮挡终端文字。
- 版本从 **1.256.0-rc6** 递增为 **1.256.0-rc7**，构建号从 **364** 递增为 **365**。

## [1.256.0-rc6] - 2026-10-31

### Fixed
- 全屏程序持续重绘时，终端会被误报成「连接暂不可用」。输出已经到了应用这边，只是主线程解析得慢，30 秒的确认时限一到就把订阅拆掉，横幅再也消不掉，点「重新连接」也没有反应。现在解析慢只提示正在恢复，不再拆掉订阅；「重新连接」会立刻换一条新订阅，横幅马上消失。后台进程本身一直是好的。
- AI 辅助生成的命令填不进终端，提示「AI 接管不能与录制回放、文件传输或会话隧道重叠」。只要会话由后台运行时托管就会被拒绝，跟录制、传文件、隧道都无关。现在命令走运行时的输入队列，等后台确认写入后才显示已填入。
- Bugfix 预发布版本从 **1.256.0-rc5** 递增为 **1.256.0-rc6**，构建号从 **363** 递增为 **364**。

## [1.256.0-rc5] - 2026-10-31

### Changed
- 终端引擎从 SwiftTerm v1.13.0 之后的第 79 个提交换到 v1.99.2。上游现在在独立线程解析输出、按帧合并重绘，读取屏幕改为快照，多标签刷屏时主线程压力更小。
- 源码放进仓库 `vendor/SwiftTerm`，不再从 GitHub 按提交号拉取。v1.99.2 把键盘输入直接送进内置进程，应用无法拦截，所以对上游做了五处改动，记录在 `vendor/UPSTREAM.md`：键盘、粘贴和文本输入改回经过应用的检查再送出；鼠标滚轮的报告在终端锁外发送；本地进程视图保留一条送进子进程的路径；新增判断内联图像是否还在的方法；鼠标报告的编码改为公开。
- 图像缓存改成创建终端时一次定下。SwiftTerm 1.99 起终端对象不再对外可见，运行中无法再调整，改缓存大小要重新打开终端才生效。
- 构建号从 362 提到 363，便于 Sparkle 识别这次更新。

### Fixed
- 鼠标点击、拖动和滚轮重新送到正在运行的程序。v1.99.2 的终端锁不能重入，原来的发送方式会在锁内再次取锁，报告到不了程序；现在先编码，等锁释放后再送出。

## [1.256.0-rc4] - 2026-10-30

### Added
- npm 包 `@niuwoai/museterm`：`npm install -g @niuwoai/museterm@rc` 得到 `museterm` 命令。安装时从 `https://img.niuwoai.com/mac-apps/cli/<版本>/` 下载命令行压缩包，核对 SHA256 后才落盘；仓库是私有的，GitHub Release 附件匿名下载会 404，所以压缩包放在这个公开地址。README 随包发布，npmjs 说明页取它的内容，README 为空时发布脚本拒绝发布。

### Fixed
- MCP 和 CLI 在没有接管租约时发输入，返回的是「未能完成操作。（museterm.TerminalRuntimeConnectionError 错误 0。）」。运行时其实返回了 `control_changed`，但错误类型没有本地化描述，桥接成系统错误后原因码变成 0，看起来像套接字连不上。现在按原因码给出可读说明：没有租约时明确提示先在同一个 MCP 进程里调用 `takeover_tab`。
- 构建号从 361 提到 362，便于 Sparkle 识别这次更新。

### Impact
- 只改报错文案，不改变接管、输入或运行时的行为。已经配对的 MCP 客户端和现有标签不需要重新配置；旧版报错里的「错误 0」不再出现。

## [1.256.0-rc3] - 2026-10-29

### Fixed
- 命令面板（⇧⌘P）打开后，键入的文字会被终端收走、出现在 shell 里，搜索框始终为空。原因是终端的自动聚焦会在每次界面刷新时重新夺取键盘焦点；现在浮层打开期间终端不再自动聚焦，关闭后自动恢复。AI 指令输入条存在同样问题，一并修复。
- 构建号从 360 提到 361，便于 Sparkle 识别这次更新。

## [1.256.0-rc2] - 2026-10-29

### Changed
- 产品统一更名为 MuseTerm：应用、CLI/MCP、后台程序、环境变量、日志、自动更新频道与发布产物使用新标识。Bundle ID 保持 im.some.museterm。
- 旧 QTerm 数据目录和 CLI 配对保留兼容读取；现有 WillDeep 状态桥继续接受旧环境变量，避免更名中断已有会话或授权。
- 原生 WillDeep 验证脚本同步提供新旧环境变量，并在启动独立 daemon 和后台终端时清除临时上下文，保持验证入口可用。
- 网站与 Homebrew 改用 museterm，旧 cask 通过重命名映射迁移。

## [1.256.0-rc1] - 2026-10-28

### Added
- CLI 和 MCP 可以按步骤创建或覆盖录制捷径。MCP 新增 `save_shortcut`，CLI 对应 `qterm shortcut save --title TITLE --step TEXT`，用 `--replace` 覆盖已有捷径。每步默认补回车，不能写入密码或关回显输入，也不能覆盖含受保护输入的捷径。

## [1.255.0-rc2] - 2026-10-28

### Fixed
- 构建号从 357 提到 358。1.255.0-rc1 与已发布的 1.254.0-rc2 共用构建号 357，Sparkle 不会提示更新，appcast 也拒绝写入。

## [1.255.0-rc1] - 2026-10-28

### Added
- 侧栏的快捷路径、快捷命令、录制捷径、文件传输、终端 Profile 和 SSH 主机可以拖动标题调整顺序，悬停标题可以隐藏。设置新增「侧栏」页，可以重新打开隐藏的分区并调整顺序，改动立即反映到侧栏。
- 预览图片或 Markdown 的入口从窗口标题栏移到侧栏图标组，排在搜索、任务与端口、会话隧道后面。这一组图标悬停时都会说明各自的功能。

### Changed
- 应用名不再翻译成「轻连」，界面固定显示 QTerm。

## [1.254.0-rc2] - 2026-10-28

### Fixed
- 构建号从 356 提到 357。1.254.0-rc1 与已发布的 1.253.0-rc6 共用构建号 356，Sparkle 不会提示更新，appcast 也拒绝写入。

## [1.254.0-rc1] - 2026-10-28

### Added
- 每条录制捷径可以单独要求回放前验证本人：点击、命令面板、MCP、CLI 和 AppleScript 都会先弹触控 ID，没有可用指纹时改用这台 Mac 的登录密码。取消、失败或超时都不会回放。
- 每条录制捷径可以单独关闭 AI 回放。关闭后 MCP、CLI 和 AppleScript 会被拒绝，本人在轻连里点击仍然可以回放；若同时要求验证本人，这次点击也要先通过触控 ID。
- `list_shortcuts` 增加 `requiresUserAuthentication` 和 `allowsAutomationPlayback`，用来告诉外部工具这条录制能不能由 AI 回放、回放前会不会等本人验证。

## [1.253.0-rc6] - 2026-10-27

### Fixed
- 启动时项目终端恢复失败并耗尽重试后，暂时隐藏失败的项目标签与断连页；会话记录保留，侧栏提供显示入口，下次启动仍会重新尝试恢复。

## [1.253.0-rc5] - 2026-10-27

### Fixed
- App 启动或恢复终端时，Runtime 暂时不可用或启动超时会按 0.25、1、3 秒退避重试，只有重试耗尽后才提示手动重连；恢复会话仍校验原会话身份，不会重放输入或创建替代进程。
- 项目右键菜单明确显示“删除项目…”，确认框说明删除会移除项目并关闭其终端和运行进程。

## [1.253.0-rc3] - 2026-10-27

### Fixed
- App 启动恢复终端时先自动启动或确认 Runtime 服务，再安全接回原会话；服务不可用时仍保持 existing-only，不会擅自创建替代终端。

## [1.253.0-rc2] - 2026-10-26

### Fixed
- 终端输出订阅短暂断线或超时后自动按 0.25、1、3 秒退避重连，连续失败后才显示重新连接提示；沿用原会话和输出游标，避免重复输出，不重放输入。

## [1.253.0-rc1] - 2026-10-26

### Added
- 来源终端绑定的图片和 Markdown 右侧预览：文件链接、选中文本和文件选择器可打开；支持调整宽度、独立窗口、缩放、复制、源码切换与文件自动刷新。
- 提供配对授权的 `qterm preview` 和 MCP `preview` 入口，预览不发送终端输入、不抢占其他标签焦点；Markdown 通过受限 AST 渲染，脚本关闭、网络图片手动加载。

## [1.252.0-rc1] - 2026-10-26

### Added
- 从 Claude Code、Codex、WillDeep、Qoder、WorkBuddy 和 dsh 的本机记录选择导入项目目录；按真实路径合并来源、标记已导入并支持手动选目录，导入不启动 Agent 或终端、不切换焦点。

### Changed
- 将项目新建与导入收进单行图标入口，隐藏单个默认分组的重复标题，支持折叠项目组，减少侧栏占位。

## [1.251.0-rc34] - 2026-10-26

### Fixed
- AI 接管提示使用无模糊的半透明卡片并减轻全屏遮罩，让底层终端文字保持可见；提示文案、解锁按钮与输入保护继续保留。

## [1.251.0-rc33] - 2026-10-26

### Changed
- 精简 Agent 状态徽标：Codex、Claude Code、WillDeep 优先显示品牌图标，以终端边框区分 CLI，并用小标记表达运行、等待、退出；退出态弱化，未知或缺少图标时回退名称，完整状态和识别依据保留在悬停提示及无障碍说明中。

## [1.251.0-rc32] - 2026-10-26

### Fixed
- 修复重开界面时截断日志丢失备用屏幕入口，导致 TUI 退出后 Shell 屏幕仍残留界面的问题：根据终端解析器的真实屏幕切换回调，在缺失入口的退出边界清除不确定视口，再处理后续 Shell 输出；保留滚动历史和已知备用屏幕下的原普通屏幕，不向 PTY 注入清理命令。

## [1.251.0-rc31] - 2026-10-26

### Fixed
- 修复独立终端后台模式下 WillDeep 等 TUI 的鼠标点击和滚动失效：将 SwiftTerm 鼠标报文从自动应答通道分离，使用正常人工输入与所有权检查；保持 AI 接管锁、历史回放静默和自动应答白名单不变。

## [1.251.0-rc30] - 2026-10-25

### Fixed
- 修复正式 Archive 中后台组件签名需要创建同目录临时文件而被脚本沙箱拒绝的问题：在已授权临时目录合并 Universal 二进制并完成 Developer ID 签名，再复制已签名产物到声明的输出路径，保留沙箱与签名要求。

## [1.251.0-rc29] - 2026-10-25

### Fixed
- 修复正式 Archive 的脚本沙箱拒绝后台构建缓存子文件：缓存改放 Xcode 已授权的目标 TEMP_DIR，保留私有目录/锁校验及 ENABLE_USER_SCRIPT_SANDBOXING，不关闭沙箱或跳过签名。

## [1.251.0-rc28] - 2026-10-25

### Fixed
- 点击待处理事项成功定位原终端后自动关闭弹层，避免终端已获得焦点但弹层仍覆盖画面，用户额外按 Escape 意外改变交互 shell 模式；问题仍仅标已查看，未解决事项继续保留。

## [1.251.0-rc27] - 2026-10-24

### Changed
- 后台输入写前拒绝分别返回安全错误码 input_echo_changed 和 input_foreground_changed，用于定位初始化期间的终端模式或前台进程变化；保留原安全检查、不记录输入、不自动重发。旧后台的 input_context_changed 仍作为普通拒绝处理。
- 重启回归保留真实交互 shell，等待可观察提示符后再验证成功输入；补充上下文拒绝不消耗序号、被拒绝输入不重发、显式新输入执行一次的回归。

## [1.251.0-rc26] - 2026-10-24

### Changed
- 普通应用默认使用独立终端后台，新会话由服务持有，退出/重开界面接回原进程；测试宿主继续显式选择隔离后台，避免测试访问正式运行数据。正在运行的旧 LocalProcess 会话不承诺无缝迁移。

## [1.251.0-rc25] - 2026-10-24

### Changed
- 增加真实 OpenSSH 与 SSH Profile/SwiftTerm 控制器联合回归，验证认证、恢复查看器不重放启动命令、实际输入、断网后的手动/自动重连、重试上限和主机密钥失败禁止自动重试；隔离远端 shell、密钥与测试服务用后清理。

## [1.251.0-rc24] - 2026-10-24

### Changed
- 增加真实后台/PTY 加隔离损坏端点的兼容性回归，覆盖不兼容协议、非法响应、错误请求身份、超大响应与服务代次变化；检查不触发替代启动、不发送关闭/输入/创建请求，原进程仍能执行命令。
- 增加真实回环 OpenSSH 公钥认证、固定主机密钥、查看端重连、受控网络断开、显式重新认证及错误密钥拒绝的后台验收脚本；保留 StrictModes，不修改系统 SSH 配置，临时密钥目录由 Git 忽略并在成功/失败后清理。

## [1.251.0-rc23] - 2026-10-24

### Changed
- 增加干净交互 zsh 的真实后台粘贴回归，验证单次 ACK、回车前不执行与回车后实际结果；安全拒绝用例检查开始标记也未写入。

### Fixed
- 后台粘贴正文和 bracketed paste 标记作为同一有界请求预检、批准并写入；安全检查、录制和命令推断只使用原正文，拒绝时不会留下半次粘贴，也不会自动重试。
- 悬浮面板为控制条留出独立顶部空间，置顶、收回和关闭按钮保持可见、可点击并有明确辅助功能名称，不再完全依赖嵌入终端上的悬停事件。

## [1.251.0-rc22] - 2026-10-24

### Changed
- 后台终端重启回归分别验证输入 ACK 和实际执行结果，超时报告保留输入序号，用于定位交互 shell 初始化期间的间歇性输入失败；当前仍在隔离验证，正式后台入口未开放。

### Fixed
- 后台输出不再清除尚未处理的输入拒绝或输入过大提示；成功写入后清除旧提示，输入诊断仅保留安全错误码。

## [1.251.0-rc21] - 2026-10-24

### Fixed
- 标题和快捷键置于首行，shell 与 Agent 状态置于第二行，避免长 Agent 状态把终端标题挤到近乎不可读；最小宽度仍保留单行完整快捷键及完整标题提示。

## [1.251.0-rc20] - 2026-10-24

### Fixed
- 长终端标题不再把侧栏快捷键挤成多行或裁切；快捷键保留完整单行宽度，Agent 状态优先于标题分配空间，截断标题可悬停查看全文。

## [1.251.0-rc19] - 2026-10-24

### Fixed
- 隔离原生 QA 可显式使用私有文件载入仅进程内有效的配对测试凭据，验证真实项目 CLI/MCP 授权与界面操作时不访问正式钥匙串；仅 Debug、专用 QA bundle 和私有测试目录允许启用，失败保持写入关闭。

## [1.251.0-rc18] - 2026-10-24

### Fixed
- 后台响应与请求分别限制大小，合法 64 会话的路径转义、命令和 Agent 元数据不再触发旧发送队列上限；请求仍限 128 KiB，响应限 1 MiB、每客户端队列限 2 MiB。
- 超过响应预算时返回保留请求身份的 response_too_large 错误，不通过断线或丢弃部分会话掩盖；启动目录显式按系统 PATH_MAX 校验。

## [1.251.0-rc17] - 2026-10-24

### Fixed
- 项目编辑表单通过同一呈现状态绑定创建或目标项目，修复重开后首次选择重命名时可能显示新建表单的问题。

## [1.251.0-rc16] - 2026-10-24

### Fixed
- 项目重命名、分屏比例等纯布局变更纳入工具快照变化检测；没有终端输出、选中变化或 Agent 事件时也会发布最新布局，避免 CLI/MCP 读取陈旧项目名称及比例。

## [1.251.0-rc15] - 2026-10-24

### Fixed
- 同一待处理事项已有已读请求在途时，后续调用明确返回 pending 错误并执行回调，不再静默丢失；调用方可在首个请求结束后按最新版本重试，不自动清除更新的提醒。
- 已读请求期间查看器释放也会返回不可用结果，避免调用方无限等待。

## [1.251.0-rc14] - 2026-10-24

### Fixed
- 已解析完成的后台输出游标按工作区定期保存，不再只依赖布局变化或正常退出；持续输出不会无限推迟检查点，避免异常退出后回放过多历史副作用。
- 检查点仍只包含身份、布局和输出偏移，失败保留原记录及运行会话；恢复保证以最后成功保存位置为界，不将尚未保存的窗口冒充零丢失。

## [1.251.0-rc13] - 2026-10-24

### Fixed
- 项目、布局标签和分屏通过统一 CLI/MCP 工具按稳定 UUID 查询与操作，写操作复用配对及写入开关；支持工作区/运行代次/布局修订校验。
- 布局后台操作默认保持当前焦点和未读事项，移动整标签保留分屏及终端身份；运行中关闭必须显式声明，关闭请求与后台进程结束确认分开。
- 项目请求必须绑定 UI 运行代次及最长 60 秒的共享单调时钟有效期，客户端超时清理未接收文件，防止迟到创建/移动/关闭；空项目新终端沿用项目目录，独立后台启动不等待界面挂载。

## [1.251.0-rc12] - 2026-10-24

### Fixed
- 普通终端提醒由独立后台接收真实响铃、shell 命令结束和进程退出，复用分类开关及阈值；UI 重连采用同一事项及已读状态，避免重复生成。
- BEL 控制字符串结束符不再被后台误认作响铃；提醒规则随设置更新并在界面离线时保留，系统通知权限不决定待处理事项是否存在。
- 新鲜原生 Agent 的响铃复用语义事项，避免审批与 BEL 双计数；未知/过期且没有语义事项时保留普通响铃兜底。

## [1.251.0-rc11] - 2026-10-24

### Fixed
- 独立后台从真实 PTY 的 shell 标记记录有界命令生命周期，命令 ID 绑定进程代次和标记字节偏移；后台等待按原命令返回完成、失败或未知结果，不依赖 UI 存活。
- 实时界面与后台共用命令身份；字节解析保留跨帧边界并限制未完成标记大小，事件只包含元数据，不保存命令正文。

## [1.251.0-rc10] - 2026-10-24

### Fixed
- 通用 CLI/MCP 根据私有运行元数据自动选择后台事件读取、状态查询与等待；服务游标不因 UI 退出或重开失效，显式 UI 游标仍沿用原入口，不混用运行代次。
- 后台等待支持 MCP 取消和 EOF 清理；端点异常不回退到 UI 权威，服务退出/重建有独立元数据可复核，对外事件与等待时间继续保持 RFC3339。

## [1.251.0-rc9] - 2026-10-24

### Fixed
- 事件等待判定与 UI 会话对象解耦，UI 和独立后台复用同一有界协调器；后台状态专用端点提供事件读取、Agent/待处理/输出变化等待和按所有者取消，不阻塞 PTY 或上报处理。
- 后台输出使用独立修订号并发布元数据事件；等待游标属于服务运行代次，UI 退出不结束后台等待。命令块等待尚未迁移时明确返回不支持，不冒充已替换任务。

## [1.251.0-rc8] - 2026-10-24

### Fixed
- 后台终端的 CLI/MCP Agent 绑定、上报及状态查询异步路由到独立服务，避免与 WillDeep 原生上报形成两份权威状态；状态凭据不授予输入控制，UI 仅在后台确认后返回成功并更新唯一待处理投影。
- 新绑定私有记录保存状态专用后台端点，CLI/MCP 后续上报不依赖 UI 请求处理或查看端存活；端点验证权限、响应身份和大小，失败不回退另一份状态，公开时间仍保持 RFC3339。
- 拒绝对后台终端创建 UI 本地绑定；服务按终端代次校验请求、按原状态凭据校验报告，旧服务未声明能力时明确拒绝，不重启已有服务。

## [1.251.0-rc7] - 2026-10-24

### Fixed
- 工作区启动异步发现仍在运行或已退出的后台终端，排除已保存工作区及其他窗口认领的身份；恢复记录缺失或损坏时找回原 PTY，保留损坏记录，不启动第二个 WillDeep。
- 配置归属无法证明的找回终端明确标为仅附着，保留原代次并跳过所有启动命令；缺失原进程时拒绝新建替代进程，不猜测 SSH/Profile，恢复期间历史输出不重复触发副作用。

## [1.251.0-rc6] - 2026-10-24

### Fixed
- 独立后台 SSH 手动及自动重连改为显式重启已退出 PTY，保留终端 UUID、创建新进程代次，并重新执行新连接的启动流程；恢复已有进程仍不重放启动命令。
- 重启必须匹配原代次及控制身份且进程已经退出；失败保留原退出记录，重复请求不创建第二个进程，旧后台缺少能力声明时明确拒绝而不重启服务。

## [1.251.0-rc5] - 2026-10-24

### Fixed
- 后台恢复记录保存实际解析完成的输出游标，重建已显示历史时不再次触发响铃、命令推断、剪贴板或设备回复；退出期间新增输出继续按实时流处理。同一帧跨越历史边界时分别处理两段，防止旧响铃重复进入待处理。
- 首次附着 PTY 后同步查看器最终列行数，补上布局早于后台就绪时被跳过的尺寸更新，避免真实查看器 74 列、后台 75 列导致 TUI 局部重绘错位。

### Changed
- 已显示位置仅保存进程代次与字节偏移，不保存终端正文或权限凭据；旧恢复记录继续可读，缺少游标的历史记录仍沿用原恢复行为。

## [1.251.0-rc4] - 2026-10-24

### Fixed
- 修复真实 WillDeep 粘贴时输出订阅误用 5 秒 RPC 写超时而断开的问题；输出订阅和界面消费采用独立 30 秒预算，保留 256 KB 积压上限和慢消费者隔离，不重发输入或重建原进程。

### Changed
- 后台连接失败增加启动、订阅、预检及写入阶段信息；私有能力保护的诊断接口保留最近 32 条异常断开元数据，区分帧错误、积压和写超时，不保留请求正文、输入、路径或凭据，用于定位真实 WillDeep 剪贴板断连。

## [1.251.0-rc3] - 2026-10-24

### Fixed
- 项目标签的完整及紧凑行共用项目菜单，避免内层默认菜单覆盖分屏、移动到项目、分离和关闭操作。
- GUI 验收驱动允许在已退出 Agent 的测试 shell 中启动新实例，并过滤上一实例的历史状态，避免旧完成记录造成假通过。

### Changed
- 已取得真实隔离 QTerm + WillDeep 的逐键输入联合证据：正常退出界面 69 秒后恢复同一前台 PID、PTY 代次和审批 gate，真实确认后得到同任务唯一完成摘要。粘贴断连及恢复画面问题仍未解决，不据此启用正式后台或宣称全目标完成。

## [1.251.0-rc2] - 2026-10-24

### Fixed
- 独立后台连接失效后，输入失败保持断连提示与重新连接入口，不再被“检查控制归属”提示覆盖；工具快照提供脱敏错误码以区分协议、超时和权限错误。

### Changed
- 新增真实隔离 QTerm 界面下的 WillDeep 联合验收模式；启动、提问、批准及退出由原生 UI 操作，驱动仅观察后台状态，不向已有终端注入输入或关闭进程。

## [1.251.0-rc1] - 2026-10-24

### Added
- 开始实施 WillDeep CLI 原生状态接入：终端专用私有上下文、仅状态绑定，以及会话/任务/人工决策归属元数据。项目分组、分屏与独立后台按 `docs/WILLDEEP_WORKSPACE_RUNTIME_PLAN.md` 分阶段实现和验收。
- 后台输出回放增加有界字节环形缓冲和独立进程代次游标，已连接独立服务；过期游标明确报告输出缺口，不能冒充完整终端恢复。
- 增加独立 PTY 后台服务开发实现：当前用户私有 Unix socket、协议版本与能力校验、创建/读写/订阅/调整尺寸/关闭、输入序号去重和控制代次校验；helper 已进入应用构建，外部传输已连接真实 SwiftTerm 测试窗口，正常产品入口仍未启用。
- 独立后台接入 WillDeep 原生状态并复用 Agent/待处理/事件归约；实际 CLI 在全部 UI 客户端断开后保持同 PID 与待审批，重连确认后完成。新增 Swift 后台连接器及跨进程验证；产品界面恢复接入仍在开发。
- 后台控制租约投影到产品输入锁，人工解锁等待服务确认，拒绝其他 owner 释放和迟到 AI 输入；CLI/MCP 后台控制和输入响应改为等待服务 ACK。设备回复使用受限协议通道，AI 接管期间保持终端查询可用；最新联合回归记录见验证目录。
- 增加独立后台工作区恢复记录：私有文件保存窗口、终端 UUID/进程代次、项目分屏与悬浮归属；退出先保存再断开查看端，保存失败保留窗口。恢复原会话不重放启动命令，原会话缺失时不新建替代 shell。完成控制器/实际 PTY 验证，完整应用退出重开 UI 验收尚待完成。
- 悬浮终端保留项目和分屏位置，关闭项目同时处理悬浮成员；恢复记录不复制 Profile 环境变量、启动命令或 SSH 额外选项，损坏记录保留并提示。正常产品后台仍未默认启用。
- 后台输入新增真实 echo/前台进程预检、安全批准回调与写前上下文校验；有界队列串行处理，取消排队内容不发送，状态变化时拒绝旧输入且不自动重发。设备回复及可信隧道/ZMODEM 字节保留独立路径。
- 恢复 AI 接管后重新建立私有输入存档，隐藏输入省略；工具状态可观测原 PTY PID/代次/连接状态。应用销毁悬浮窗口时保持退出标志，继续使用断开查看端的语义。
- 后台 Socket 协议更新为 3，原生 Agent 状态端点仍为 1；旧服务不强制重启。仅在所有终端已显式关闭后允许空服务维护退出。当前 536 项完整单测、20 项后台检查及实际 WillDeep 联调通过；真实 App 重启 UI 用例因 runner 初始化超时未执行。

### Changed
- 功能开发版本 `1.251.0-rc1`，Build `316`；本轮不发布或替换本机应用。

## [1.250.0-rc2] - 2026-10-23

### Fixed
- 普通终端响铃、命令失败、长命令完成和进程退出提醒接入统一待处理存储，标签红点由同一存储派生，避免红点与列表/数字不一致。
- 同一命令和同一代进程的重复结束回调去重，连续响铃合并并显示次数；查看后清理普通提醒，旧版本通知不能清除后续提醒。
- Agent 状态重置或关闭跟踪仅清理 Agent 事项，保留普通终端提醒；通知开关只控制通知呈现，保留各类提醒的触发条件。

### Changed
- Bugfix 预发布版本递增至 `1.250.0-rc2`，构建号 `315`；497 项测试通过，含普通提醒与 Agent 待处理界面验证。

## [1.250.0-rc1] - 2026-10-22

### Added
- Agent 待处理列表区分已读与已解决，聚合等待审批、等待回答及明确完成/失败结果；支持主窗口、紧凑侧栏和悬浮面板定位，通知点击校验事项身份与版本。
- CLI/MCP 新增 `list_attention`、`acknowledge_attention` 和 `wait_session`，按命令 ID、Agent 实例/运行 ID、事件游标或输出修订异步等待。
- MCP 长等待与消息接收分离，等待期间可续租和释放；支持取消通知、EOF 清理、超时、目标关闭/替换、游标过期与独立消费者。
- 增加 Agent 跟踪与提醒开关、中文审批样本、高输出/资源上限回归及过期响应清理。

### Changed
- 功能版本更新至 `1.250.0-rc1`，构建号 `314`；不自动安装 Claude/Codex 原生钩子。

## [1.249.0-rc1] - 2026-10-22

### Added
- 新增覆盖主窗口与悬浮面板的存活会话注册表、有界元数据事件日志，以及独立的应用运行标识和事件游标。
- Agent 状态感知第一阶段支持 Claude Code、Codex 的本机前台识别、受限审批画面识别和独立凭据的结构化上报；标签显示状态及证据来源，状态过期回到未知。
- CLI/MCP 新增状态绑定、上报、查询及事件分页读取；状态凭据只保存在本机私有绑定文件，不授予输入权限，不依赖输入租约。

### Changed
- 功能开发版本更新至 `1.249.0-rc1`，构建号 `313`；本次仅本地开发，未提交、未发布。

## [1.248.0-rc1] - 2026-10-22

### Added
- MCP 新增 `help`、`takeover_tab`、`renew_tab_control`、`release_tab`，提供按 MCP 进程隔离的标签租约与结构化接管状态。
- AI 接管标签展示图标，终端区域以淡色蒙版锁定人工输入，主窗口与悬浮窗口均支持手动解锁交还人工。
- 接管租约在 120 秒无输入或续租后释放，正常 MCP 退出尝试释放，进程退出和标签关闭也会释放；释放后拒绝旧输入，需重新接管。
- AI 可见输入存为本机私有 JSONL，省略密码模式输入并脱敏已知敏感模式，设置提供查看存档目录入口。

### Changed
- MCP 向已有标签输入不再选中目标标签；用户可在其他标签继续操作。
- 功能版本升级至 `1.248.0-rc1`，构建号升级至 `312`。

## [1.247.0-rc2] - 2026-10-21

### Changed
- 移除 AI 设置中的 some.im 浏览器登录卡片、设备码轮询和自动切换 Provider 流程；保留常规 Provider、Base URL、模型及 Keychain API Key 配置。
- 删除对应登录流程测试和中英文界面文案，AI 设置保持为轻量的手动配置页。
- Bugfix 预发布版本从 `1.247.0-rc1` 递增为 `1.247.0-rc2`，构建号递增至 `311`。

## [1.247.0-rc1] - 2026-10-21

### Added
- AI Provider 新增 Magpie 本地网关，并在用户尚未保存 AI 配置时自动识别本机 `127.0.0.1:3425` 的 Magpie 服务、读取可用模型；已保存的 Provider 配置保持优先。Magpie 通过 OpenAI 兼容 Chat Completions 接口服务 AI Explain 和自然语言命令辅助。
- Magpie 可在设置中手动选择并读取模型；本机默认使用 `magpie-museterm` 标识，配置 API Key 后也支持需要密钥的兼容网关。
- 功能版本升级至 `1.247.0-rc1`，构建号升级至 `310`。

## [1.246.0-rc1] - 2026-10-20

### Added
- 皮肤从 16 款扩充至 40 款：新增 Catppuccin 四款、Tokyo Night 四款、Rosé Pine 三款、Gruvbox 两款、Everforest 两款、Kanagawa 两款、Ayu 三款，以及 Monokai、Solarized Dark、Tomorrow、Tomorrow Night。
- 新方案保留上游前景、背景、光标及 ANSI 16 色，并同步派生窗口、侧栏和控件配色；配色来源固定到具体提交，保留上游许可证，运行时无需联网。
- 外观设置展示皮肤总数，支持全部／浅色／深色筛选；名称、描述与筛选文案均提供中英文资源，原有皮肤标识和用户选择保持兼容。
- 功能版本升级至 `1.246.0-rc1`，构建号升级至 `309`。

## [1.245.0-rc1] - 2026-10-06

### Added
- **⌘+点击打开终端里的链接**：按住 Command 悬停在 URL 或文件路径上会出现下划线，点击后：
  - `http/https` 网页：用默认浏览器打开。
  - 图片地址（`.png/.jpg/.jpeg/.gif/.webp/.heic/.heif/.avif/.bmp/.tif/.tiff/.ico`）：先下载到临时目录，再用默认看图 App（如"预览"）打开。下载最大 20 MB、请求超时 15 秒，响应须为 `image/*`；任一条件不满足就改用浏览器打开并提示。临时文件放在系统临时目录的 `MuseTermLinkPreviews`，超过 24 小时的在下次下载时清理。可在设置 › 行为关闭"图片链接用看图 App 打开"（偏好键 `terminal.openWebImagesInViewer`，默认开启），关闭后图片链接也用浏览器打开。
  - 本地文件：相对路径按当前标签工作目录解析，支持 `./`、`../`、`~/`、绝对路径和 `file://`；grep、编译器输出里的 `README.md:12:5` 会自动去掉行列号。Markdown 等文件交给系统默认 App 打开，目录在 Finder 中打开。
  - 安全：`.sh/.command/.py/.app/.pkg` 等脚本、安装包、App 包和无扩展名的可执行文件只在 Finder 中显示，不直接运行；SSH 远端会话里的路径不会在本机打开同名文件；`$HOME/...` 这类变量路径不展开。
  - 裸文件名兜底：SwiftTerm 内置识别沿用 Ghostty 规则，不认不带 `/` 的文件名（如 `ls` 输出里的 `CHANGELOG.md`）。⌘+单击没命中链接时，取点击处像文件名的词，按当前目录查找，本机存在就打开，找不到就不做任何反应（避免 ⌘+点到普通单词也报错）。这类文件名悬停时没有下划线。
  - 打不开时在点击处浮出提示（找不到文件、远端文件、图片下载失败等），几秒后淡出，不往终端里写字。
- 链接识别沿用 SwiftTerm 内置的 OSC 8 超链接和隐式 URL/路径识别。此前已能打开 OSC 8 超链接和普通网址，本次补齐本地路径、图片和安全分流。

### Tests
- 新增 `TerminalLinkResolverTests`（20 个用例）和 `TerminalLinkWordExtractorTests`（5 个用例，覆盖 ls 输出取词、行号保留与句末标点去除、`../` 和隐藏文件前导点、空白与越界、宽字符占位格）：覆盖网页/图片分流、远端会话、相对/父级/家目录/绝对路径和 `file://`、行列号后缀、目录、可执行文件只显示、找不到文件、变量路径、预览文件名补扩展名，以及偏好默认开启与关闭后持久化。
- 功能版本升级至 `1.245.0-rc1`，构建号升级至 `308`。

## [1.244.0-rc2] - 2026-09-24

### Tests
- **修复机器负载高时必挂的 3 个单元测试**：`testMCPSendTextReportsResponseMetadata`、`SessionTunnelTests.testBootstrapCommandRunsThroughInteractivePTY` 和 `testBridgeForwardsTCPThroughRemoteHelper`。原因是等待上限太紧，产品逻辑没有问题：测试进程里第一个拉起 `/usr/bin/ruby` CLI 的用例要承担冷启动（约 0.8 秒，加上 require 和 MCP 解析约 1.2 秒），负载高时会超过 2 秒的请求等待；隧道用例通过 `python3` 起助手，冷启动叠加负载会超过 5 秒。挂的并不固定是 SendText，而是当次第一个跑到的 CLI 用例。
- CLI tool request 的等待上限改为具名常量 `cliToolRequestTimeout`（15 秒）；隧道测试里等 PTY / python3 子进程就绪、退出的上限改为 `subprocessTimeout`（30 秒）。这些只是轮询或期望的最长等待时间，满足条件立即返回，正常情况下不会拖慢测试。
- Bugfix 预发布版本从 **1.244.0-rc1** 递增为 **1.244.0-rc2**，构建号从 **306** 递增为 **307**。

## [1.244.0-rc1] - 2026-09-24

### Added
- **选中即复制**：在终端里用鼠标拖选、双击选词、三击选行或 Shift 点击扩展选区，松开鼠标后选中文字自动写入剪贴板，无需再按 `Cmd+C`。默认开启，可在设置 › 行为关闭（偏好键 `terminal.copyOnSelect`）。
- 只在本次鼠标操作确实改动了选区时复制：鼠标上报模式（tmux、vim 开启鼠标）下的普通点击会转发给程序、不会把残留的旧选区再次写入剪贴板；纯空白选区也不复制。`Cmd+A` 全选等非鼠标选区不自动复制。

### Tests
- 新增 `TerminalCopyOnSelectTests`：覆盖开关、未改动选区不复制、空/空白选区不复制、复制内容不裁剪，以及偏好默认开启与关闭后持久化。
- 功能版本升级至 `1.244.0-rc1`，构建号升级至 `306`。

## [1.243.0-rc6] - 2026-09-21

### Fixed
- **终端配置选了 fish（或其他非登录 shell），侧边栏标签仍显示 zsh。** 本地 shell 继承了 App 进程的 `SHELL`（系统登录 shell），集成脚本按 `$SHELL` 上报，覆盖了实际启动的 shell 名。现在启动本地 shell 时把 `SHELL` 设为实际启动的 shell 路径，标签显示和子程序（如 vim `:sh`、tmux）都与所选 shell 一致；profile 中显式设置的环境变量仍优先。
- Bugfix 预发布版本从 **1.243.0-rc5** 递增为 **1.243.0-rc6**，构建号从 **304** 递增为 **305**。

## [1.243.0-rc5] - 2026-09-21

### Fixed
- **打字时整屏文字抖动、CPU 升高，zsh 右提示符（RPROMPT）逐键折行堆出多行。** 布局代码先把终端 frame 设为全宽再缩回，SwiftTerm 每次改尺寸都会 resize 终端并向 PTY 发 SIGWINCH；打字引起的 SwiftUI 刷新会反复触发这一步，列数来回跳，shell 按错误的列宽重绘提示符。现在终端 frame 一次算好再赋值，尺寸不变就不赋值。
- 标签只在切到前台（或挂到新窗口）时整屏重绘，不再在每次 session 状态刷新时全量重绘，降低打字时的 CPU 占用。
- Bugfix 预发布版本从 **1.243.0-rc4** 递增为 **1.243.0-rc5**，构建号从 **303** 递增为 **304**。

## [1.243.0-rc4] - 2026-09-16

### Fixed
- 补齐 Info.plist 中的隐私用途说明（桌面、文稿、下载、网络宗卷、可移除宗卷）：终端命令首次访问这些位置时，系统授权弹窗会显示用途说明，不再只有一个没有说明的弹窗。
- 新增 `InfoPlist.strings` 英文与简体中文本地化；同步修正 `AppVersion.swift` 此前遗留的 rc2 版本号。
- Bugfix 预发布版本从 **1.243.0-rc3** 递增为 **1.243.0-rc4**，构建号从 **302** 递增为 **303**。

## [1.243.0-rc3] - 2026-09-07

### Fixed
- 修复终端选中文字后选区透明度骤降、透出后方窗口文字的问题：选区高亮先与终端底色混合，再保留终端配置的不透明度。
- 构建号递增至 302，新增全部皮肤及多档透明度的选区回归测试。

## [1.243.0-rc2] - 2026-09-03

### Fixed
- **中文输入法下，WillDeep 等终端 TUI 需要按两次回车才能提交。** SwiftTerm 的 `NSTextInputClient` 路径在 Return 结束 marked text 时只把最终文字写入 PTY，这次 Return 本身被输入法消耗，下游 TUI 收不到提交键。现在仅当普通 Return 确实把 IME 组合态从有变无时，在已提交文字之后向 PTY 补发一次 Return；普通回车、其他按键、未结束的组合态和带修饰键的 Return 都不会重复发送。

### Tests
- 新增 IME Return 转发策略测试，覆盖主回车、小键盘回车和各类不应补发的边界。
- Bugfix 预发布版本从 **1.243.0-rc1** 递增为 **1.243.0-rc2**，构建号从 **300** 递增为 **301**。

## [1.243.0-rc1] - 2026-09-03

### Added
- 设置 › 字体的回退字体升级为有序列表，最多 8 个，支持增删与上下调序；Core Text 级联按列表顺序命中，中文字体与图标字体（如 icons-in-terminal）终于可以同时生效。

### Fixed
- 修正回退字体只能配置一个导致的图标缺字问题：此前选中文字体就画不出补丁版 `ls` 的私有区图标码位，选图标字体又会牺牲中文覆盖。

### Changed
- 偏好新增 `terminal.fallbackFontFamilies` 数组键，启动时自动从旧的 `terminal.fallbackFontFamily` 单值键迁移；写入时同步回写首项，便于降级安装到旧版本。
- 未安装的回退字体会被跳过而不再中断整条级联链。
- 功能版本升级至 `1.243.0-rc1`，构建号升级至 `300`。

### Tests
- 新增 `TerminalFontResolverTests`：覆盖去重截断、级联顺序、缺字时逐个向后查找、缺失字体跳过、旧键迁移、数组持久化与显式清空。

## [1.242.0-rc1] - 2026-09-02

### Added
- 设置 › 毛玻璃新增独立的窗口底色不透明度，可在不降低文字清晰度的前提下让桌面内容透入应用界面。

### Fixed
- 修正主窗口背景与终端面板底色覆盖毛玻璃的问题；毛玻璃开关现在明确切换模糊/清晰透视，窗口底色、终端底色与玻璃强度分别独立生效。
- 终端底色不透明度下限由 45% 放宽至 10%，便于需要高透明度终端的用户配置。
- 半透明终端自动切换到支持 alpha 合成的 Core Graphics 渲染；恢复 100% 不透明时重新启用 Metal，避免透明设置被不透明 drawable 吃掉。

### Tests
- 新增窗口底色、终端底色、玻璃开关与玻璃强度独立持久化回归。

### Changed
- 功能版本升级至 `1.242.0-rc1`，构建号升级至 `299`。

## [1.241.0-rc1] - 2026-08-27

### Added
- 原生内联图片正式支持 Kitty Graphics Protocol、iTerm2 Inline Images 与 Sixel；本地命令和 SSH 远端程序输出的图片可直接进入 SwiftTerm/Metal 渲染链路。
- 设置 › 行为新增每标签图片缓存预算，范围为 32–512 MB，默认 128 MB；超出预算时由终端内核淘汰较旧且未使用的 Kitty 图片。
- 新增三种真实控制序列的协议回归，以及图片能力声明、缓存边界和偏好持久化测试；Ruby 冒烟脚本会同时生成 JSON 与 Markdown 报告。

### Changed
- 终端子进程新增 `TERM_PROGRAM`、`TERM_PROGRAM_VERSION`、`LC_TERMINAL`、`LC_TERMINAL_VERSION`、`COLORTERM` 和 `MUSETERM_GRAPHICS_PROTOCOLS` 环境声明，便于本地及 SSH 工具识别 MuseTerm 的图形能力。
- 显式开启 Sixel 能力上报，并将 SwiftTerm 默认每标签 320 MB 的 Kitty 图片缓存调整为可配置的 128 MB 默认值。
- 功能版本升级至 `1.241.0-rc1`，构建号升级至 `298`。

### Tests
- 覆盖 iTerm2 OSC 1337 PNG、Kitty APC PNG 与 Sixel DCS RGBA 位图的完整解析回调。

## [1.240.0-rc5] - 2026-08-20

### Fixed
- 修复 QTerm 长时间后台运行且终端仍有输出时，工具桥每 350ms 全量生成所有标签页历史、命令诊断与 JSON 状态，导致未操作应用仍持续占用 CPU 的问题；状态写入现合并为最多每 2 秒一次，CLI/MCP 请求仍会立即强制刷新。
- 将敏感信息脱敏规则改为一次预编译并重复使用，避免每次工具快照为命令诊断反复编译全部正则表达式。

### Tests
- 新增工具状态写入节流回归，覆盖连续内容变化合并与外部请求强制即时刷新。

### Changed
- 修复版本升级至 `1.240.0-rc5`，构建号升级至 `297`。

## [1.240.0-rc4] - 2026-08-14

### Changed
- 补交 1.240.0-rc2 已记录但未随当时构建落库的应用侧代码：会话隧道「最近使用」预设（本地存储、创建面板回填 UI、工具快照携带预设）与 ZMODEM 本地进程 stdout 在可读回调内立即排空的修复及 8 MiB 回归测试。rc2/rc3 的构建实际不含上述 App 侧改动，自 rc4 起构建与 CHANGELOG 记录一致。
- 修复版本升级至 `1.240.0-rc4`，构建号升级至 `296`。

## [1.240.0-rc3] - 2026-08-13

### Fixed
- 修复 `qterm mcp` 无法被 Claude Code 等标准 MCP 客户端连接的问题：桥接此前只识别 LSP 风格的 `Content-Length` 分帧，而 MCP stdio 传输规范使用换行分隔的 JSON，握手消息读不到即静默退出。现在自动识别两种分帧，并按客户端使用的格式回复。
- 修复 MCP 宿主以裸环境（无 `LANG`）拉起 `qterm` 时 Ruby 回落到 US-ASCII，任何非 ASCII 标签标题或路径都会抛 `"\xE2" on US-ASCII` 的问题；脚本启动时显式将编码固定为 UTF-8。

### Tests
- 新增 MCP 传输分帧回归：换行分帧请求得到换行分帧回复（不带 `Content-Length` 头）、`Content-Length` 客户端保持向后兼容、以及无 `LANG` 环境下含中文标题的 `list_tabs` 调用完整回传。

### Changed
- 修复版本升级至 `1.240.0-rc3`，构建号升级至 `295`。

## [1.240.0-rc2] - 2026-08-11

### Added
- 会话隧道会自动保存最近 12 组名称、远端主机/端口和本机端口；创建面板展示可横向浏览的最近使用项，点击即可完整回填。
- MCP 新增 `list_session_tunnel_presets`，`start_session_tunnel` 新增 `preset` 参数，可按预设完整 ID、ID 前缀或名称启动；CLI 同步新增 `qterm tunnel presets` / `history`。
- 新增可重复执行的真实 ZMODEM 测试脚本，基于 `ssh root@h1.niuwoai.com` 对 `rz` 上传和 `sz` 下载执行 256 KiB 随机文件双向传输与 SHA-256 校验，并生成 JSON、Markdown 报告。

### Tests
- 新增隧道历史去重、最近使用排序、12 项上限、MCP 预设发现和按预设启动测试。
- 在 `root@h1.niuwoai.com` 上验证 GNU lrzsz `0.12.21rc` 的 `rz`/`sz` 双向传输，本机和远端进程均以 0 退出且 SHA-256 完全一致。
- 回归通过现有会话隧道静态助手、交互式 PTY 上传、真实 TCP 转发、MCP 启停与状态读取测试。
- 新增 8 MiB ZMODEM stdout 突发输出回归，验证本地桥接完整排空且按时结束。

### Fixed
- 修复 ZMODEM 本地进程 stdout 未在可读回调内立即排空，导致快速上传/下载期间重复触发通知、堆积异步任务并引发 CPU/内存异常升高的问题。

### Changed
- 功能版本升级至 `1.240.0-rc2`，构建号升级至 `294`。

## [1.239.0-rc13] - 2026-08-06

### Fixed
- 修复 Darwin 静态会话隧道助手的 gzip 副本被 Apple 公证服务解包后判定为未签名可执行文件的问题；发布包不再携带 Darwin `.gz` 副本，改用已由 Developer ID 签名的未压缩助手，Linux 远端继续使用压缩助手。

### Changed
- 修复版本升级至 `1.239.0-rc13`，构建号升级至 `292`。

## [1.239.0-rc12] - 2026-08-06

### Fixed
- 修复静态会话隧道助手的 loader 首条命令超过交互式 PTY canonical 单行输入上限、导致命令被截断且隧道启动超时的问题；loader 现使用单临时文件与短变量完成 Base64 解码、可选 gzip 解压、执行、TTY 恢复和清理。

### Tests
- 新增静态 loader 在极限主机名、32 位 token、压缩与非压缩 payload 下均小于 1024 字节的回归约束，并恢复真实交互式 PTY 上传、启动、停止与 shell 恢复测试。

### Changed
- 修复版本升级至 `1.239.0-rc12`，构建号升级至 `291`。

## [1.239.0-rc11] - 2026-08-06

### Fixed
- 将 AI 辅助的生成与关闭按钮移到输入条右下角，与左侧终端上下文共用底部信息行；正文获得完整横向宽度，窄窗口下优先截断上下文并完整保留操作按钮。

### Tests
- 扩展 AI 辅助底部信息行的布局约束测试，覆盖上下文与操作按钮之间的固定间距。

### Changed
- 修复版本升级至 `1.239.0-rc11`，构建号升级至 `290`。

## [1.239.0-rc10] - 2026-08-06

### Fixed
- 将 AI 辅助的本地/远程标识、用户与主机、当前目录和 shell 移到输入区底部独立一行，释放正文横向空间；生成与关闭按钮固定在右上，长文本可使用更宽的输入区域。

### Tests
- 更新 AI 辅助布局约束测试，覆盖输入正文与终端上下文之间的紧凑行间距。

### Changed
- 修复版本升级至 `1.239.0-rc10`，构建号升级至 `289`。

## [1.239.0-rc9] - 2026-08-06

### Fixed
- 修复 AI 辅助输入长文本时终端上下文被挤出提示条的问题；本地/远程标识、用户与主机、当前目录和 shell 现在会保留稳定展示宽度，空间不足时从中间截断，并可通过悬停查看完整内容。

### Tests
- 新增 AI 辅助终端上下文最小、理想与最大保留宽度的布局约束测试。

### Changed
- 修复版本升级至 `1.239.0-rc9`，构建号升级至 `288`。

## [1.239.0-rc8] - 2026-08-06

### Fixed
- AI 辅助输入框现在使用 `Enter` 直接生成命令建议，使用 `Shift+Enter` 在光标位置插入换行；事件仅在当前窗口的 AI 输入框聚焦时拦截，不影响其它输入区域。

### Tests
- 新增主键盘与数字键盘 Enter、Shift+Enter 换行以及其它组合键放行的键盘策略测试。

### Changed
- 修复版本升级至 `1.239.0-rc8`，构建号升级至 `287`。

## [1.239.0-rc7] - 2026-08-06

### Fixed
- AI 辅助输入条会随长文本自然换行并自适应增高，最多展示 5 行；继续输入时改为在输入区内纵向滚动，避免提示条无限占用终端空间。

### Tests
- 新增 AI 辅助输入区最多 5 行与最小高度的布局约束测试。

### Changed
- 修复版本升级至 `1.239.0-rc7`，构建号升级至 `286`。

## [1.239.0-rc6] - 2026-07-31

### Fixed
- 降低后台失败通知噪音：`cd`、`pwd`、`clear`、`export` 等导航或 shell 状态命令即使非零退出也不再发送系统通知。
- 失败通知不再向用户展示难以理解的 `exit 1` 等技术状态码，改为提示任务未成功完成并引导返回对应标签查看详情。

### Tests
- 新增长耗时且带错误信号的 `cd` 失败仍保持静默，以及失败通知正文不泄露退出码的策略测试。

### Changed
- 功能版本升级至 `1.239.0-rc6`，构建号升级至 `285`。

## [1.239.0-rc5] - 2026-07-31

### Fixed
- 修复在终端中手动执行远端 `rz` 后，ZMODEM 握手被当作普通文本显示且不弹出文件选择框的问题；现在会自动识别可分块到达的 `rz` 握手、暂存协议字节并启动本地 `sz` 上传桥接，取消选择时会同步终止远端 `rz`。

### Tests
- 新增手动 `rz` 二进制握手跨输出分块识别与普通终端输出误判保护测试。

### Changed
- 功能版本升级至 `1.239.0-rc5`，构建号升级至 `284`。

## [1.239.0-rc4] - 2026-07-31

### Fixed
- 修复设置页「MCP 与命令行」里点击「复制路径」后只写入剪贴板、没有任何用户反馈的问题；现在会在按钮下方显示复制成功的 CLI 路径，写入剪贴板失败时也会给出明确提示。

### Changed
- 功能版本升级至 `1.239.0-rc4`，构建号升级至 `283`。

## [1.239.0-rc3] - 2026-07-26

### Fixed
- **侧栏快捷路径提示条不会自动消失**：添加/移除/打开快捷路径后出现的状态提示（如"已从快捷路径移除 xxx"）此前只设置不清除，会一直挂在侧栏。现在提示显示 5 秒后自动淡出；期间再次触发新提示会重置计时，不会被旧计时器提前清掉。

### Changed
- 功能版本升级至 `1.239.0-rc3`，构建号升级至 `282`。

## [1.239.0-rc2] - 2026-07-25

### Fixed
- **rz/sz 传输结束后远端 shell 卡住不恢复**：本地 lrzsz 进程退出时，`terminationHandler` 直接摘掉 stdout 回调，退出前写出的最后一段输出（ZMODEM 的 ZFIN/OO 收尾帧）来不及转发给远端就被丢弃，远端 sz/rz 等不到应答只能挂着。现在终止时在串行输出队列上排空 stdout 尾部、确认送达远端后才上报退出。
- **传输死锁无兜底**：正式传输阶段此前没有任何超时（仅探测阶段有 10 秒），一旦两端卡死，终端字节被无限吞掉、侧栏永远转圈。新增 30 秒空闲看门狗：无双向数据即向远端发 ZMODEM cancel 连发（CAN×8）、终止本地进程、恢复终端与状态栏。
- **传输期间键盘输入污染协议流**：用户按键此前直通远端 PTY，会被混入二进制协议流引发反复重传。现在传输期间吞掉普通按键；Ctrl+C 变为"双端中止"：远端收 cancel 连发、本地进程终止、状态栏显示已取消。
- **PTY 死亡不回收桥接进程**：终端进程退出时未清理进行中的探测/传输，本地 lrzsz 进程泄漏、状态栏卡在"传输中"。现随 `processTerminated` 一并回收并给出失败状态。
- **stdin 写失败静默吞掉**：向本地 lrzsz 写入失败时此前只关管道不收尾，现在同时终止进程走正常退出上报。

### Added
- 侧栏文件传输区新增"取消"按钮（传输进行中显示），与 Ctrl+C 等效；探测阶段 Ctrl+C 也会同步结束本地等待。
- 被替换/迟到的旧传输进程退出回调按 token 丢弃，不再覆盖新传输的状态显示。

### Changed
- ZMODEM 桥接类型（探测/下载计划/进度解析/本地进程桥/工具定位）从 `TerminalHostView.swift` 抽出为 `TerminalZModemSupport.swift`，并转为 internal 供单元测试。
- 功能版本升级至 `1.239.0-rc2`，构建号升级至 `281`。

### Tests
- 新增 `ZModemTransferTests`：探测标记跨 chunk 匹配、进度解析（百分比/分数/文件名）、下载计划落盘、桥接进程退出前尾部排空、空闲看门狗超时（含远端 cancel 连发断言）、用户取消路径，共 9 例。

## [1.239.0-rc1] - 2026-07-21

### Added
- 左侧栏展开态支持拖拽加宽，当前 `220pt` 作为最小宽度，最大可扩展到 `420pt`，并持久化用户选择。
- SSH 主机列表的截断名称、目标地址和标签补充完整 tooltip，最近连接分组悬停时可直接查看完整值与现有连接摘要。

### Changed
- 功能版本升级至 `1.239.0-rc1`，构建号升级至 `280`。

## [1.238.0-rc1] - 2026-07-20

### Added
- MCP 新增 `start_session_tunnel`、`stop_session_tunnel` 和 `list_session_tunnels`，外部 AI 工具可为已经手工登录到二跳、三跳深层服务器的标签启动、停止和查询本机 `127.0.0.1` 会话隧道。
- CLI 新增 `qterm tunnel start`、`qterm tunnel stop` 和 `qterm tunnels`，与 MCP 共用工具桥请求、Keychain 客户端授权和响应元数据。
- 工具状态快照的标签摘要新增 `sessionTunnelStatus`，暴露隧道 phase、本机入口、远端目标、传输量、连接数和错误信息，便于 MCP 客户端轮询确认启动结果。

### Security
- 会话隧道启动和停止归入工具桥写操作，必须开启已配对客户端写入并通过逐客户端 Keychain token 验证；列表查询保持只读。

### Tests
- 新增 MCP 会话隧道工具列表、启动请求、停止请求和状态读取的 JSON-RPC 端到端测试。

### Changed
- 功能版本升级至 `1.238.0-rc1`，构建号升级至 `279`。

## [1.237.0-rc1] - 2026-07-20

### Added
- 集成 Sparkle 2 自动更新，应用启动后读取 some.im/muchtoken 的 `qterm` macOS stable appcast，并在 App 菜单提供本地化“检查更新…”入口。
- 新增 appcast URL 契约测试；测试进程不会启动网络更新检查。

### Security
- 启用 Ed25519 公钥校验和提取前验证，客户端仓库不保存 Sparkle 私钥或发布凭据。

### Changed
- 功能版本升级至 `1.237.0-rc1`，构建号升级至 `278`。

## [1.236.0-rc6] - 2026-07-20

### Fixed
- 修复终端快捷径回放时，旧数据或手工编辑数据中保存的换行符 `LF` 没有按终端提交键处理，导致多条 SSH/命令被粘连到同一行的问题；回放时现在会将 `LF` 与 `CRLF` 规范化为终端可执行的 `CR`。

### Tests
- 新增快捷径回放换行规范化回归测试，并补齐 SomeIM 更新配置测试的 Foundation import，确保相关测试目标可编译。

## [1.236.0-rc5] - 2026-07-20

### Fixed
- 修复远端 helper 在响应数据后紧接着发送 `close` 帧时，本地 `NWConnection` 可能在异步写入完成前被取消，导致客户端收到 `Empty reply from server` 的问题；现在本地会等待待发送响应 flush 完成后再关闭连接。

## [1.236.0-rc4] - 2026-07-20

### Fixed
- 修复静态 Go 会话隧道助手中 `data` 帧可能早于异步 `open` 拨号完成到达而被丢弃的问题；现在 helper 会为尚未完成连接的 channel 暂存待写入数据，并在连接建立后刷新，避免 HTTP/MySQL 首包丢失导致本地客户端一直等待响应。

## [1.236.0-rc3] - 2026-07-20

### Fixed
- 修复三跳等慢速交互式链路中，静态会话隧道助手 base64 payload 过大导致首次启动等待超时的问题；构建时同步生成 gzip 压缩版 helper，运行时优先上传压缩包并在远端解压执行。

### Changed
- 会话隧道首次启动超时从 90 秒放宽到 180 秒，适配压缩 helper 上传、远端解码与弱网抖动。

## [1.236.0-rc2] - 2026-07-20

### Fixed
- 修复静态会话隧道助手通过交互式 PTY 上传时，`dd` 读取短块导致远端临时二进制损坏、剩余 payload 被 shell 误执行的问题；静态助手改为 base64 文本 payload，并由远端 loader 使用 `head -c` 精确读取后再解码执行。

### Changed
- 会话隧道启动超时从 30 秒放宽到 90 秒，适配二跳、三跳和弱网环境下首次上传静态助手的耗时。

## [1.236.0-rc1] - 2026-07-20

### Added
- 会话隧道新增 Go 静态远端助手，随 App 打包 Linux amd64、Linux arm64、macOS amd64 和 macOS arm64 四个平台版本；启动时会先在最深层远端探测 `uname -s` / `uname -m`，自动上传匹配二进制并运行。
- 新增静态助手交叉编译脚本，使用 `CGO_ENABLED=0` 构建四个平台产物，并把产物纳入 App 资源打包检查。

### Changed
- 会话隧道启动流程从“必须远端有 Python 3”改为“优先 Go 静态助手，无法匹配平台时才回退 Python 3”；静态助手上传到远端临时文件，权限收紧为 `0700`，退出后恢复 tty 并删除临时文件。
- 静态助手上传 loader 改为 64KB 块接收，减少通过交互式终端上传二进制时的等待时间。

### Security
- 静态助手继续沿用随机 token 校验、JSONL + Base64 协议和本机 `127.0.0.1` 监听限制；远端二进制仅落在当前会话临时目录并在 wrapper 退出时清理。

### Tests
- 新增 Go 助手参数校验、启动停止和 TCP 转发单元测试；Swift 侧覆盖平台探测、资源选择、静态 loader PTY 上传、native 助手启动停止和桥接选择回归。

## [1.235.0-rc1] - 2026-07-19

### Added
- 新增“会话隧道”：在已经手工进入二跳、三跳服务器的终端标签中启动临时 Python 3 助手，把仅绑定 `127.0.0.1` 的本机端口多路复用到深层服务器可访问的 MySQL、PostgreSQL、Redis 或任意 TCP 服务；无需修改现有 SSH 链路，也不在远端落盘。
- 新增会话隧道创建面板、终端暂停蒙版与右侧实时检查器，展示本机入口、当前会话、远端目标、运行时间、传输量和连接列表；停止隧道后恢复原终端提示符。
- 新增会话隧道协议、远端助手、真实 TCP 回环转发和完整启动/停止流程的单元与 UI 自动化测试。

### Changed
- 会话隧道启动命令统一经 `/bin/sh` 执行，兼容当前登录 shell 为 zsh、bash 或 fish 的终端；终端工具写入与 rz/sz 文件传输在隧道占用标签期间会被明确拒绝，避免字节流互相污染。

### Security
- 本机监听固定为 `127.0.0.1`，不向局域网暴露；协议帧使用每次启动随机 token 校验，目标主机与端口经过参数校验和 shell 引用，远端助手退出即销毁。

### Tests
- 会话隧道 8 项单元测试覆盖配置、分帧、zsh/fish 启动、真实交互式 PTY、远端助手和端到端 TCP 回环；UI 测试覆盖创建面板、终端蒙版、右侧检查器与停止后恢复。

## [1.234.0-rc1] - 2026-07-17

### Added
- 设置窗口改为“外观、终端、连接、通知、智能、自动化”六组侧栏导航，并新增设置搜索与无结果反馈。
- 命令检查器新增渐进式“高级”区域，默认只保留搜索与失败过滤；Runbook、回放、变量、AI 范围、备注与敏感输出选项按需展开，并补齐无标签、无命令和过滤无结果三类空状态。
- CLI/MCP 工具桥新增逐客户端 Keychain 授权、撤销、默认只读写入总开关和 JSONL 授权审计；目录权限收紧为 `0700`，状态、请求、响应与审计文件收紧为 `0600`，工具权限与 AppleScript 权限相互独立。
- 新增设置搜索、命令检查器高级区、命令面板、SSH 测试夹具、运行中标签关闭确认、深色截图与关键图标可访问性的 UI 端到端覆盖。

### Changed
- 主题设置卡片使用每款皮肤真实的 sRGB 终端前景色与背景色，16 款主题均维持至少 4.5:1 的文字对比度。

### Fixed
- 修复生成的 Ruby CLI 对多个工具目录设置权限时参数形态错误、导致 CLI/MCP 启动即退出的问题。

### Security
- CLI/MCP 的新建标签、打开 SSH、回放录制和终端输入等写操作现在必须同时满足全局写入开关与当前客户端授权；鉴权使用常量时间比较，token 不写入日志。

### Tests
- 完整单元测试通过；新增 Keychain 授权、撤销、默认只读、主题对比度和 Ruby CLI 权限初始化回归测试。

## [1.233.0-rc2] - 2026-07-17

### Fixed
- 修复深色皮肤设置卡片沿用系统文字颜色、导致主题名称和说明在真实终端底色上对比度不足的问题；预览现在固定使用该皮肤的终端前景色、背景色和选中态叠层。
- 十六进制终端配色改为明确使用 sRGB 色域，避免系统色彩空间转换使屏幕实际对比度偏离主题定义。
- 为设置、任务与端口、新建标签、关闭标签、命令检查器、AI Explain、Runbook 和命令块操作等图标按钮补齐本地化可访问性标签，不再向辅助功能暴露 SF Symbols 内部名称。

### Tests
- 新增 16 款皮肤预览的 WCAG 4.5:1 对比度单元测试，以及主界面关键图标按钮的 UI 可访问性测试。

## [1.233.0-rc1] - 2026-07-17

### Added
- 悬浮面板透明度可调：分离出来的悬浮面板现在整窗半透（含文字），默认 50% 不透明度，真正透出并融入桌面。设置里新增独立的「悬浮面板」标签页，用滑杆调节该透明度（0.2–1.0），拖动实时生效；该值与终端玻璃透明度相互独立。
- 最近/常用**路径**「拉黑」：路径的「…」菜单新增「拉黑此路径」，拉黑后无论访问多频繁都不再出现在最近/常用列表，也不再被自动记录（不会因再次 `cd` 冒出来）。
- 常用**命令**「拉黑」：常用命令右键菜单新增「拉黑此命令」，拉黑后无论执行多少次都不再作为常用命令建议，也不再被学习记录。
- 拉黑管理：设置「行为」页新增「拉黑管理」区，列出已拉黑的路径与命令，可逐条撤销；撤销即时对运行中的窗口生效。

## [1.232.0-rc4] - 2026-07-17

### Fixed
- 彻底重写命令面板方向键滚动，消除长期存在的抖动：改用**纯索引算术**驱动滚动（行高固定），不再逐行测量全局坐标——此前的测量反馈环 + 撞边整屏居中是抖动根因。新行为：高亮在视口中部移动时**列表完全静止**，只有当高亮移出「顶部/底部各保留 3 行」的可视带时才整块滚动，并使高亮距离撞上的那条边保留 3 行上下文；hover 改选不再触发滚动，避免鼠标下的行被挪走导致的抖选。

## [1.232.0-rc3] - 2026-07-16

### Fixed
- 修复分离面板四角出现灰色直角块、右侧出现多条竖边的问题：圆角/边框改由窗口 contentView 图层的 `masksToBounds` 统一裁剪（SwiftUI 的 `.clipShape` 无法裁剪嵌入的 AppKit 视图，导致终端容器直角与边距条从圆角外戳出）。

## [1.232.0-rc2] - 2026-07-16

### Changed
- 分离面板的关闭确认与普通「关闭仍在运行的标签」确认合并为**同一个**「不再询问」开关（共用 `terminal.skipRunningTabCloseConfirmation`）：在任一处勾选「不再询问」后，两处都不再弹确认；并统一为仅当终端进程仍在运行时才确认，进程已退出则直接关闭。移除了此前独立的 `detachedPanel.suppressCloseConfirmation` 开关。

## [1.232.0-rc1] - 2026-07-16

### Added
- 标签「分离」功能：在左侧标签右键菜单选「分离为悬浮面板」，即可把正在运行的标签（如 `top` / `tail -f`）从主窗口摘出，放进一个无边框、半透明、带毛玻璃、能融入桌面的悬浮面板继续渲染——进程不断、输出继续滚，桌面融合效果参照 FuturePanel 窗口配方（`behindWindow` 混合 + `underWindowBackground` 材质）。面板默认置顶（可用图钉图标切换），鼠标悬停浮现控制条：图钉（置顶切换）、收回（变回主窗口标签，会话不终止）、关闭（结束该会话，首次点击弹确认并提供「以后不再询问」）。分离若会让主窗口一个标签不剩，自动补一个新标签避免空窗关窗。

## [1.231.0-rc6] - 2026-07-15

### Fixed
- AI API Key 改用独立 Keychain service，并自动迁移可读取的旧条目；Keychain 更新后必须实际回读一致才判定保存成功，旧访问控制导致“看似已写入、AI 却读取不到”的条目会删除重建。
- 设置窗口支持按 `Esc` 关闭；关闭前会先结束当前编辑并自动保存尚未提交的 AI API Key，保存失败时保留窗口和草稿并提示错误，不再静默丢失输入。

## [1.231.0-rc5] - 2026-07-15

### Fixed
- 修复命令面板通过方向键把高亮行移出可视区后没有可靠跟随滚动的问题；可见性判断改用行与滚动视口的同一全局坐标，越界后在下一次布局周期主动将目标行滚动回中部，同时保留前后多行。

## [1.231.0-rc4] - 2026-07-15

### Fixed
- 修复命令面板用键盘上下移动选择时每一行都强制居中、导致列表持续闪动的问题；当前高亮仍在可见区时列表保持静止，仅在选择越过顶部或底部时一次性重新居中并带入后续多行。

## [1.231.0-rc3] - 2026-07-15

### Fixed
- 命令面板显示期间由面板优先截获无修饰键的上箭头、下箭头、主键盘/数字键盘回车和 Esc；事件完成导航、执行或关闭后不再继续发送给底层终端，文字及带修饰键的编辑操作仍由搜索框处理。

## [1.231.0-rc2] - 2026-07-15

### Fixed
- 修复 `Command+Shift+P` 同时经过菜单快捷键和终端事件桥时重复触发显示通知，导致命令面板刚出现便立即关闭的问题；显示动作现在具备幂等性，重复通知仍会保持面板打开。

## [1.231.0-rc1] - 2026-07-15

### Added
- 终端支持双击 `Control` 进入 AI 命令辅助：用自然语言描述目标后，复用现有 AI Provider 生成最多两条单行命令候选，并结合当前本地/SSH、主机、目录、用户、shell 与环境上下文给出解释。
- AI 生成和候选结果以终端右上方高层级浮层展示，不挤压终端布局；浮层可用关闭按钮或 `Esc` 取消并结束本轮辅助，切换标签也会取消原会话。
- 候选命令由本地风险分析器再次分类；“填入当前终端”只写入命令文本、不发送回车，生产环境会额外提示检查后再执行。
- 设置 › 行为新增 AI 命令辅助唤起方式，可选择双击 `Control`、双击 `Shift` 或关闭。

### Changed
- AI Explain 网络客户端抽出通用流式生成入口，让命令解释与自然语言命令生成共用相同 Provider、模型、Base URL 与 Keychain 凭据。
- 只读命令识别补充 `journalctl`，避免日志查看建议被误标为影响未知。

## [1.230.0-rc1] - 2026-07-15

### Added
- 设置 › 行为新增“主要快捷键”配置，可录入、清除或恢复新建标签、关闭标签、命令面板、命令搜索、上一个标签和下一个标签的快捷键；菜单显示与终端窗口事件实时读取同一份持久化设置。
- 快捷键设置会自动解除重复绑定，并阻止覆盖系统菜单、复制粘贴、标签数字键等保留组合。

### Changed
- 全局命令面板默认快捷键从 `Cmd+P` 调整为更符合编辑器习惯的 `Cmd+Shift+P`。

## [1.229.0-rc1] - 2026-07-15

### Added
- `Cmd+P` 新增全局命令面板，可统一搜索应用操作、已学习命令、终端录制、快捷路径、SSH 主机与现有标签页；原任务与端口面板不再占用快捷键。
- 命令块和终端录制会记录本地/SSH 目标、目录、用户、UID、主机与 shell 等执行上下文；从命令面板或侧栏执行时默认新建匹配标签页，确认进入记录目录和用户上下文后再下发命令。
- 新增低开销的高频命令学习：同一条命令在完全相同且已由 shell 确认的上下文中累计 3 次、且至少成功 2 次后进入候选；过滤敏感、高危、交互式和纯上下文切换命令，并支持置顶、不再推荐和删除。进入嵌套 SSH 或提权 shell 后会暂停学习，直到目标上下文重新被确认，避免把命令错误归到原主机或原用户。

### Changed
- 录制捷径回放优先使用录制时上下文；旧录制没有上下文字段时继续兼容在当前标签页回放。

## [1.228.0-rc2] - 2026-07-14

### Fixed
- MCP/CLI 对外名称统一为 QTerm：安装命令改为 `qterm`，MCP server name、配置示例、工具说明、状态元数据与工具数据目录不再使用 MuseTerm。
- AppleScript 示例与脚本词典统一使用 `QTerm` 应用名和套件名称，继续保留既有 Apple Event code 与 Cocoa 内部类型名以维持脚本兼容性。

## [1.228.0-rc1] - 2026-07-14

### Added
- 设置 › 行为新增“回滚历史行数”配置，默认 3000 行，支持按 500 行步进调整，最高 20000 行。
- 终端控制器会把该偏好同步到 SwiftTerm 的 scrollback buffer，并在窗口重排或现有标签应用设置时继续保持该容量。

## [1.227.0-rc1] - 2026-07-13

### Changed
- 坚持单窗口运行：`Command-N` 不再新建独立窗口，而是与 `Command-T` 一样在当前窗口新建标签。通过 `CommandGroup(replacing: .newItem)` 覆盖 SwiftUI `WindowGroup` 默认的「新建窗口」命令并改绑到新建标签逻辑，同时从菜单中移除「新建窗口」项，避免多窗口分散会话。

## [1.226.0-rc2] - 2026-07-13

### Fixed
- 快捷路径侧栏反馈改为类似 Chakra UI 的语义 alert 条样式；从列表移除路径时使用 info 语义，添加/打开成功、缺失路径和打开失败分别使用 success、warning 和 error 语义。

## [1.226.0-rc1] - 2026-07-11

### Added
- 终端新增可配置的“跳到行首 / 跳到行尾”快捷键，默认使用符合 macOS 编辑习惯的 `Command-Left` / `Command-Right`，命中后向 shell 发送通用的 `Control-A` / `Control-E`。
- 设置 › 行为新增快捷键录制控件，支持直接按键改绑、Delete 清除、Esc 取消、恢复默认与冲突提示，配置会通过用户偏好持久化。

## [1.225.0-rc2] - 2026-07-11

### Fixed
- AppleScript 新增 `close tab … skipping confirmation true` 显式跳过关闭确认的能力，支持以 1-based 索引、tab 对象或 tab ID 指定目标，压测和批处理脚本可可靠清理标签，不再挂在运行中标签确认框；缺省行为继续保留确认。
- AppleScript 冒烟测试的标签清理改用跳过确认参数，并补充词典契约与工作区关闭策略测试。

## [1.225.0-rc1] - 2026-07-10

### Changed
- 设置页的字体选择改为直接下拉选择 macOS 已安装字体族，移除原先的搜索框与短列表交互，让主字体和回退字体配置更直接。
- 同步应用内 `AppVersion`、Xcode `MARKETING_VERSION` 与产品说明里的当前版本，避免版本展示与构建版本不一致。

## [1.224.0-rc2] - 2026-07-10

### Changed
- 在设置里切换默认 Profile 后，预热会话现在会主动重排：`TerminalWorkspace` 订阅 `TerminalProfileStore` 的 Profile 变化，默认 Profile 一变就（防抖后）按新 shell / 目录重新预热。此前重排只挂在「选中标签目录变化」上，切完默认 Profile 的第一个新标签可能命不中 warm shell、走一次冷建（结果仍正确，只是少了提速）；现已消除这个边界。

## [1.224.0-rc1] - 2026-07-10

### Changed
- 新标签预热改为「跟随默认 Profile」：此前预热只对系统默认 shell 生效，一旦把 fish（或任意非系统默认）Profile 设为默认，预热整体失效、每次新建标签都退回 ~1.5s 冷启动——恰好让最需要提速的用户享受不到提速。现在预热会话按当前默认 Profile 起（默认是 fish 就预热 fish、含其 `workingDirectory` 与 startup commands），「点 + / 快捷键开默认标签」这条最高频路径无论用哪种 shell 都能秒开。
- 预热复用条件由「是否系统默认」收紧为「继承目录 + Profile 身份（id）双重匹配」：目录或默认 Profile 任一对不上都老实冷建，绝不靠事后 `cd` / 换 shell 兜底。切换选中标签目录、或默认 Profile 变化后，会（防抖）按新目录 / Profile 重排预热会话。

## [1.223.0-rc2] - 2026-07-10

### Fixed
- 修复「默认 Profile 对 App 启动后的第一个标签不生效」的问题：把默认 fish（或任意非系统默认）Profile 设为默认后，冷启动的首个标签仍旧用系统登录 shell（zsh），只有后续新建的标签才用 fish。根因是 `TerminalWorkspace` 在 `init()` 里就创建了首个标签，而 `profileStore` 要等到 `ContentView.onAppear` 才注入，时序上晚了一步，首个标签只能回落系统默认。现改为在 `init` 阶段即注入共享的 `TerminalProfileStore.shared`，首个标签与后续标签一致地读取默认 Profile。

## [1.223.0-rc1] - 2026-07-10

### Added
- 设置窗口新增「Profile」标签页：可直接在设置里增删改本地终端 Profile、设为默认，风格与其它设置分区一致。侧栏原有的 Profile 区继续保留，两处共享同一存储、改动即时互相反映。

### Changed
- 增大设置窗口尺寸（720×590 → 880×680），容纳新增标签页与 Profile 列表。
- `TerminalProfileStore` 改为共享单例，供侧栏与设置窗口共用同一实例。

## [1.222.0-rc1] - 2026-07-09

### Changed
- 新标签预热改为「真正预热 shell 进程」：预热会话在离屏窗口里提前把 shell 起好、跑完 rc、打完首个提示符，等你点开标签时直接复用，省掉每次冷启动那 ~1.5s。此前预热只建视图不起进程，开标签仍要从零等 shell 冷启动。
- 预热会话现在会把「新标签将继承到的工作目录」烘焙进去并在该目录里 spawn，因此在非 home 目录也能命中快路径；此前只要当前标签不在 home 目录，预热就整体失效、每次都冷建。复用严格按目录精确匹配，绝不靠事后 `cd` 兜底，保证工作目录与 rc 副作用（direnv 等）正确。
- 切换选中标签或选中标签目录变化时，会（防抖后）按新的继承目录重新预热，让下一个新标签大概率命中 warm shell。
- 预热会话首次落到真窗口会触发一次尺寸重排，复用启动遮罩盖住这次重绘：因 shell 已就绪，遮罩约 0.5s 即揭幕，而非从零等冷启动。

## [1.221.0-rc1] - 2026-07-09

### Added
- 新增本地「终端 Profile」：每个 Profile 可自定义 shell（跟随系统/zsh/bash/fish/自定义路径）、提示符风格（系统默认/精简/路径/Git 分支/双行/自定义）、环境变量、启动命令与默认工作目录。侧栏新增「终端 Profile」区可增删改与设为默认，「+」旁的下拉图标可先选 Profile 再开标签。
- 有一个不可删除的默认 Profile：决定「+」新建标签的行为，初始等于当前系统登录 shell，上线零行为变化。

### Changed
- 提示符预设通过环境变量驱动共享的 shell 集成脚本实现：仅当 Profile 选择非「系统默认」时才改写 PROMPT/PS1/fish_prompt，系统默认 Profile 完全不改动用户既有 PS1。
- 终端 Profile 会随工作区快照一起持久化与恢复（按 id 回取最新配置，取不到则用快照内嵌副本）。

## [1.220.0-rc1] - 2026-07-09

### Added
- CLI/MCP 工具桥新增录制捷径列表能力：MCP 暴露 `list_shortcuts`，CLI 对应 `museterm shortcuts`，返回标题、ID、事件数、时长、是否包含受保护输入和是否可回放。

## [1.219.0-rc1] - 2026-07-09

### Added
- CLI/MCP 工具桥新增新建本地标签、按名称打开已保存 SSH Profile、回放终端录制捷径能力；MCP 暴露 `create_tab`、`open_ssh_profile` 和 `play_shortcut`，CLI 对应 `museterm tab`、`museterm ssh`、`museterm shortcut`。
- MCP/CLI 回放终端录制复用现有脚本安全策略，含受保护 echo-off 输入的录制捷径仍会被拒绝。

## [1.218.0-rc1] - 2026-07-09

### Changed
- 终端设置「外观」页把「皮肤」与「ANSI 字符配色」两套设置融合为一套：不再单独选择 ANSI 方案，改为每个皮肤内置一份与其底色最匹配的 ANSI 16 色（浅色皮肤用高对比深色字，深色皮肤沿用 Dracula / Nord / One Dark 等成熟方案）。皮肤卡片下方直接预览该皮肤的 16 色。

### Added
- 皮肤方案由 6 种扩展到 16 种：新增浅色「樱色微光、素笺本白、晴空天蓝、抹茶浅野、暖沙落日」与深色「暮山紫霭、极地深蓝、玄铁石墨、深海靛蓝、石榴暗红」，浅/深各 8 种。

### Removed
- 移除独立的 `terminal.colorPalette` 偏好项与 `TerminalColorPalette` 配色枚举；旧值不再读取，ANSI 配色完全跟随所选皮肤。

## [1.217.0-rc1] - 2026-07-09

### Added
- 快捷路径（最近路径 / 常用路径）的行内操作菜单新增“从列表移除”命令，可直接把某条路径从快捷路径列表里删掉，不必等目录失效后才被自动清理。

## [1.216.0-rc9] - 2026-07-09

### Fixed
- 快捷路径的最近路径和常用路径标题现在优先使用最末级目录名；遇到 `Downloads`、`Documents` 等泛化末级目录时会带上父级上下文，减少列表重名。

## [1.216.0-rc8] - 2026-07-09

### Fixed
- some.im 浏览器连接现在固定打开 `https://some.im/customer/login` 并使用 some.im 控制面轮询配对状态，避免把国内推理节点 `https://api.niuwoai.com/v1` 误当作网页登录入口。
- some.im 浏览器连接生成的设备码改为 `WD-` 前缀，匹配 some.im 端的 WillDeep 配对校验规则。

## [1.216.0-rc7] - 2026-07-09

### Fixed
- 快捷路径的“常用路径”现在至少访问 5 次才展示，并会排除已经显示在“最近路径”中的项目，避免手工添加或刚访问的目录在两个分组重复出现。

## [1.216.0-rc6] - 2026-07-08

### Changed
- 品牌升级为轻连 / QTerm：应用产物名和关于页推荐卡片统一到 Q 系列命名，输出 App 改为 `QTerm.app`。
- 关于页推荐应用更新为 QMailMate / QPic / QNote / QMarkView / QEcho 等新英文名与对应中文名，图片类推荐继续只保留轻图。

## [1.216.0-rc5] - 2026-07-08

### Fixed
- SSH 手动重连成功后会自动隐藏“重新连接”提示，避免连接已恢复但引导提示仍停留在终端上方。

## [1.216.0-rc4] - 2026-07-08

### Fixed
- 关于页推荐应用中，图片编辑、截图、上传分享类产品统一只保留轻图（QPic / qpic），不再展示 MuseSnip / 简图。

## [1.216.0-rc3] - 2026-07-08

### Added
- 录制捷径编辑按钮支持右键菜单，可用系统默认 App 或已安装的常见文本编辑器打开录制 JSON 文件。

## [1.216.0-rc2] - 2026-07-08

### Fixed
- 快捷路径支持手工选择本机文件夹添加，并可从每条路径菜单在文件夹中打开对应目录。
- 录制捷径列表的播放三角现在直接回放当前终端捷径，改名和删除移动到行尾菜单。
- 录制 JSON 编辑器下方新增文字输入、密码输入和等待时间写法提示，并可按录制捷径与密码名保存、更新或清除受保护输入。

## [1.216.0-rc1] - 2026-07-08

### Fixed
- “打开本地入口”在打开浏览器地址成功或失败时会给出侧栏反馈；帮助文案补充说明它只打开已建立 LocalForward 后的本机地址，不会自动建立 SSH 连接。
- 将 SSH 主机菜单里的“打开本地入口”改为“访问端口转发”，让标题直接指向 LocalForward / SOCKS 代理用途。

## [1.216.0] - 2026-07-08

### Added
- AI 设置新增 some.im 浏览器连接卡片：进入设置后自动准备登录请求，用户在浏览器完成 some.im 登录后，MuseTerm 自动保存返回的 API Key 到 Keychain，并切换到 some.im。
- 左侧栏在“录制捷径”上方新增“快捷路径”：本地 shell 会记录最近呆过和最常用的工作目录，默认展示最近 3 条与常用 3 条，常用路径可展开到最多 10 条；点击路径会在该目录新建本地标签。

### Changed
- AI Provider 默认从 OpenAI 改为 some.im，some.im 默认模型改为 `someim-auto-flash`；原有 Provider、Base URL、模型和 API Key 手动配置能力保留。

### Fixed
- 快捷路径记录不再在新建标签热路径上同步写盘或反复校验全部历史目录，改为内存即时更新、后台防抖保存，避免新开标签变慢。

## [1.214.0] - 2026-07-07

### Added
- 新建本地标签时，如果当前 active tab 也是本地标签，会默认继承其当前工作目录；SSH 标签不会作为继承来源，显式传入的启动目录仍优先。

## [1.213.0] - 2026-07-07

### Added
- AI Provider 设置新增内置 `some.im`，默认使用国内节点 `https://api.niuwoai.com/v1`，并可一键切换到国外节点 `https://some.im/v1`。

## [1.212.1-rc13] - 2026-07-07

### Fixed
- AI Provider 设置页不再用“粘贴后保存到 Keychain”作为 API Key 输入提示，已保存时改用掩码占位；保存按钮文案简化为“保存/清除”。
- API Key 保存后会立即从 Keychain 读回校验，只有确认可读取时才显示保存成功，避免设置页显示成功但 AI Explain 仍提示缺少 Key。

## [1.212.1-rc12] - 2026-07-06

### Fixed
- 多跳 SSH 生成配置时会把保活选项同步写入每个跳转机 Host block，空闲的二跳、三跳链路更不容易被中间网络或堡垒机断开。

## [1.212.1-rc11] - 2026-07-06

### Changed
- 侧栏 tab 列表的当前标签选中态改用更清爽的皮肤化浅色填充和边框，避免原先灰色块显得沉闷。

## [1.212.1-rc10] - 2026-07-06

### Changed
- 移除展开侧栏标签列表的“当前标签”标题和外层包围，让标签列表直接作为侧栏主功能呈现。

## [1.212.1-rc9] - 2026-07-06

### Changed
- 左侧栏标签列表改为“当前标签”主区域，增加浅背景与边框层级；录制捷径、文件传输和 SSH 主机区域改为可展开折叠，并默认收起，让低频工具不再挤占首屏标签空间。

## [1.212.1-rc8] - 2026-07-05

### Fixed
- SSH 列表热路径（搜索、分组、排序、标签过滤）不再反复做 Profile 全量归一化深拷贝：`displayName`/`target`/`groupDisplayName` 只修剪自己用到的字段，搜索 token 直接使用原字段，排序比较器读透传字段；大量主机时键入搜索明显更流畅。
- 每日命令统计定时刷新不再每 2 秒读盘解码 JSON，内存快照仍是当天时直接复用，只有跨天时才回读磁盘。

### Changed
- AI Explain 请求失败时按 HTTP 状态码补一句可操作提示：401/403 提示检查 API Key、404 提示检查模型与 Base URL、429 提示限流稍候重试、5xx 提示服务端错误。

## [1.212.1-rc7] - 2026-07-05

### Fixed
- 输出洞察分析改为复用预编译正则，命令输出高速滚动时不再逐行重复编译 URL/路径/commit 等匹配规则，降低主线程卡顿。
- 命令块输出摘要只扫描输出尾部 64K 窗口，长输出命令（如大型构建）不再随输出增长做全量重扫。
- 通知冷却时间戳字典增加过期清理，长时间运行多标签不再无界累积。
- SSH Profile 持久化编码失败时记录日志，不再无声丢弃本次改动。
- SSH 生效配置预览改为打开时生成一次，窗口内多处引用与重绘不再重复物化配置。
- 同步 Xcode `MARKETING_VERSION`（此前停留在 1.212.1-rc5，与应用内版本号不一致）。

### Changed
- 命令搜索面板的复制/保存/填入成功提示改为 3 秒后自动消失，错误提示保持常驻。
- 删除录制捷径前增加确认弹窗，说明会连同受保护输入一起删除且不可撤销。

## [1.212.1-rc6] - 2026-07-04

### Fixed
- 关闭最后一个标签不再自动补一个新标签，而是关闭当前窗口；最后一个窗口关闭后 App 直接退出。

## [1.212.1-rc5] - 2026-07-04

### Fixed
- 限制 SSH Profile 编辑窗口高度，中间配置内容改为滚动区域，确保底部取消和保存按钮始终可见。

## [1.212.1-rc4] - 2026-07-03

### Changed
- 终端录制改为按行合并输入事件，新 JSON 使用字符串形式的 `text` / `bytes` 字段并兼容旧数字数组，便于和 WillDeep 共用录制文件。
- 受保护输入改用本地 AES-GCM vault 保存，并自动从旧 Keychain 引用迁移读取结果，录制 JSON 可跨 MuseTerm / WillDeep 共用。

## [1.212.1-rc3] - 2026-07-03

### Changed
- 柔化左侧栏生产环境 `PROD` 标签与录制按钮的红色配色，保留提醒感但降低警报感。

## [1.212.1-rc2] - 2026-07-03

### Fixed
- SSH 运行时连接复用的 `ControlPath` 改用短本机临时目录，避免 macOS Unix domain socket 路径过长导致 SSH 反复断开重连。
- 过滤 Profile 高级选项里残留的 MuseTerm 旧生成 `ControlPath`，让已有长路径缓存不会阻止新的短路径生效，同时保留用户自定义 `ControlPath`。

## [1.212.0] - 2026-07-03

### Added
- 命令块底部图标新增更详细的中英文 tooltip，说明复制命令、复制输出、复制 AI 上下文、复制摘要、填入终端和 AI Explain 的具体作用。

## [1.211.0] - 2026-07-03

### Added
- AI Provider 设置新增 llama-server 选项，默认使用本机 `http://127.0.0.1:8080/v1` OpenAI 兼容端点。
- AI Provider 设置可从当前端点自动读取模型候选，支持 OpenAI 兼容 `/models`、Gemini `/models`、Anthropic `/v1/models`，以及 Ollama `/v1/models` 失败后的 `/api/tags` 兜底；点击候选模型会直接填入模型字段。

### Changed
- 切换 AI Provider 时，如果 Base URL 或模型仍是内置默认值，会自动替换成新 Provider 的默认值，避免从 Gemini 切到 Ollama 后继续保留 Google API URL。

## [1.210.1-rc2] - 2026-07-03

### Changed
- 命令搜索面板顶部区域继续微调压缩，收紧 header、选项网格、Runbook 变量卡片和操作按钮的垂直间距。

## [1.210.1-rc1] - 2026-07-03

### Changed
- 命令搜索面板顶部选项改为两列紧凑排布，压缩 Runbook 回放变量区和备注输入框高度，让下方命令块列表获得更多可浏览空间。
- 精简命令搜索面板相关中英文文案，减少窄侧栏内换行挤占。

## [1.210.0] - 2026-07-03

### Added
- AppleScript 支持（词典 + Cocoa Scripting 实现，`tell application "museterm"` 即可驱动）：
  - 对象模型：`tabs`（id/index/title/current directory/shell/busy/state/selected/contents/history/columns/rows）与 `command records`（shell integration 的结构化命令块：command/exit code/running/output/duration/working directory/started at/ended at，最近 50 条）；`selected tab` 可读写。
  - 动词：`create tab`（可带 `in directory`，返回 tab）、`close` / `select`、`write text ... to`（`newline false` 可关回车）、`send key`（键名与 CLI 一致）、`execute ... in ... timeout N` 同步执行——挂起 Apple 事件直到命令块结束，返回 `{succeeded, exit code, output, duration}` 记录、`open ssh profile`、`play shortcut`。
  - 安全：设置 › 工具 新增「允许 AppleScript 写入终端」总开关（默认开；关闭后 write text / send key / execute / play shortcut 拒绝，读取不受影响）；含受保护输入（echo-off 密码段）的快捷方式禁止脚本回放；自定义错误码 -31000 起，双语错误消息。
  - 设置页新增 AppleScript 示例代码块（带复制按钮）；`contents` / `history` / `output` 会清理终端空单元产生的 NUL 字符。
  - 需求文档见 `docs/APPLESCRIPT_SUPPORT.md`；新增 Ruby 冒烟测试 `scripts/applescript_smoke_test.rb`（JSON + Markdown 双报告）。

## [1.209.0-rc6] - 2026-07-02

### Added
- 设置页「工具」中的「CLI 示例」和「MCP 配置」代码块新增复制按钮：点击右上角图标一键复制全部内容，成功后按钮短暂变为绿色对勾并显示「已复制」反馈。

## [1.209.0-rc5] - 2026-07-02

### Added
- SSH 主机菜单新增「复制 SSH 命令」：写出当前生成的配置并复制一条可直接在系统终端运行的 ssh 命令（参数含特殊字符时自动加引号）。

### Fixed
- 消除 Tool Bridge 空转开销（采样实测为 rc3 修复后主线程最大消耗）：状态文件写盘前先做轻量内容签名脏检查，内容没变直接跳过——空闲时每 0.35s 的 tick 只剩一次请求目录轮询；每标签的历史文本改为复用输出节流快照的缓存（新增 `contentRevision`），不再独立全量扫终端 buffer；JSON 编码与写盘挪到串行后台队列，处理过工具请求的 tick 强制刷新一次状态保证时效。

## [1.209.0-rc4] - 2026-07-02

### Fixed
- 收起左侧栏后标签列表不再完全消失：折叠态保留一个窄版标签列表（状态点 + 截断标题），支持点击切换、右键关闭，悬停可查看完整标题与 ⌘ 快捷键，未读提醒红点保留。

## [1.209.0-rc3] - 2026-07-02

### Fixed
- 修复大量输出时 CPU 100%、普通字符串输出变慢：此前每段进程输出都会在主线程全量扫描终端历史 buffer（`fullHistoryText()`），历史越长越慢。现改为节流快照——普通输出至多每 250ms 合并取一次快照（含尾随收口），仅命令边界（shell integration 事件）立即取快照保证命令输出切分准确；键盘输入路径的历史快照改为 `@autoclosure` 惰性求值，仅回车提交命令或 Ctrl-C 中断时才真正扫描。

## [1.209.0-rc2] - 2026-07-02

### Fixed
- 移除侧栏头部（展开与折叠两种状态）中纯装饰的终端图标，避免被误认为可点击按钮；折叠/展开状态仍由侧栏切换按钮表达。

## [1.209.0-rc1] - 2026-07-02

### Fixed
- 折叠左侧栏宽度从 56pt 调整为 88pt，避免隐藏标题栏下 macOS 红黄绿窗口按钮覆盖终端内容。

## [1.209.0] - 2026-07-02

### Added
- SSH 最近连接记录可在主机菜单中清除，主机 hover 摘要会显示最近连接时间和累计打开次数，让自动浮出的最近主机更透明、可控。

## [1.208.0] - 2026-07-02

### Added
- SSH 主机会自动记录最近连接时间和打开次数；非收藏的最近主机会固定到 SSH 列表顶部“最近连接”分组并显示时钟标记，帮助高频但未收藏的机器快速回到手边。
- SSH config 导入会展开 `IdentityFile` 里的 `%h`、`%n`、`%r`、`%d` 和 `%%` 令牌，让模板化密钥路径导入后直接指向真实 key。

## [1.207.0] - 2026-07-02

### Added
- SSH 主机支持收藏：可从主机菜单收藏或取消收藏，收藏主机会固定到 SSH 列表顶部的收藏分组，并用星标显示；旧 Profile 数据会默认保持未收藏。
- SSH config 导入会展开 `HostName` 中的 `%h`、`%n` 和 `%%` token，让 `Host *` 默认块里的 `HostName %h.example.com` 这类配置导入后得到真实主机名。

## [1.206.0] - 2026-07-02

### Added
- SSH config 导入会把 `Host *.internal` 这类只包含模式的 Host block 作为匹配 alias 的默认配置，并支持 `!host` 否定模式；含明确 alias 的混合 block 仍只按明确 alias 导入，不会被误当默认配置。
- SSH config 默认导入入口会展开 `Include` 指令，支持相对路径与 glob 文件匹配，并跳过递归 include，减少拆分配置文件时漏导 Profile 的情况。

## [1.205.0] - 2026-07-02

### Added
- SSH config 导入会把 `Host *` 中的全局默认配置应用到明确 Host Profile，例如默认用户、密钥、保活、连接复用和高级选项；具体 Host block 的同名标量配置会覆盖这些默认值，多值配置如 `IdentityFile` 会继续叠加。

## [1.204.0] - 2026-07-02

### Added
- SSH config 导入会把同一个 `Host prod prod-short` block 中的多个明确 alias 展开为多个 MuseTerm Profile，同时继续跳过通配符、否定 alias 并去重，避免导入后少掉用户常用短别名。
- SSH Host Key 修复向导在 OpenSSH 输出包含具体 known_hosts 路径时，会生成带 `-f` 的 `ssh-keygen` 清理命令，并正确引用带空格的文件路径。

## [1.203.0] - 2026-07-02

### Added
- SSH 高风险选项分析会规范化带引号的值，并检查 `UserKnownHostsFile` / `GlobalKnownHostsFile` 的多值列表，避免 `StrictHostKeyChecking "no"` 或 `UserKnownHostsFile "/dev/null" ~/.ssh/known_hosts` 这类写法漏掉安全提醒。

## [1.202.0] - 2026-07-02

### Added
- SSH Host Key 修复向导会规范化 IPv6 known_hosts 目标，默认端口使用裸 IPv6，自定义端口使用 `[IPv6]:端口`，并避免手动填入 bracketed host 时生成双重方括号。
- SSH 主机列表的分组标题可收起/展开，并提供全部展开、全部收起快捷按钮，便于主机较多时先折叠不常用分组。

## [1.201.0] - 2026-07-02

### Added
- SSH config 导入会规范化 `ProxyJump` 里的 bracketed IPv6 跳板主机，例如 `ops@[2001:db8::10]:2200` 会导入为内部 host `2001:db8::10`，并避免裸 IPv6 跳板被最后一段数字误判成端口。

## [1.200.0] - 2026-07-02

### Added
- SSH config 导入会规范化端口转发里的 bracketed IPv6 endpoint，例如 `[::1]:8443` 和 `[2001:db8::20]:443` 会导入为不带括号的内部 host，再由摘要、编辑器和导出统一渲染为 `[地址]:端口`。
- SSH 主机菜单新增本地入口快捷菜单，可直接打开浏览器可访问的 LocalForward URL，并可复制 DynamicForward 的 SOCKS 代理地址。

## [1.199.0] - 2026-07-02

### Added
- SSH Profile 编辑器会在端口转发文本框下方实时预览已解析的 Local、Remote 和 Dynamic 转发，展示监听端点、目标端点和本地入口，减少保存前才发现配置写错的情况。

## [1.198.0] - 2026-07-02

### Added
- SSH 生成的 OpenSSH config 会把端口转发里的 IPv6 监听地址和目标地址写成 `[地址]:端口`，避免 LocalForward、RemoteForward 和 DynamicForward 参数出现 IPv6 冒号歧义。

## [1.197.0] - 2026-07-02

### Added
- SSH 端口转发摘要会把 IPv6 监听地址和目标地址显示为带方括号的 endpoint，例如 `[::1]:8443`，避免地址冒号和端口冒号混在一起。

## [1.196.0] - 2026-07-02

### Added
- SSH 端口转发摘要会对重复的本地入口去重，保留完整转发规则列表，但 hover 和复制内容里的可访问 URL 不再重复出现。

## [1.195.0] - 2026-07-02

### Added
- SSH 主机 hover 摘要新增连接行为说明，会直接展示保活、连接复用、自动重连和端口转发失败处理策略，并能识别高级 SSH 选项里的手动覆盖。

## [1.194.0] - 2026-07-02

### Added
- SSH 端口转发摘要会附带本地可访问入口，本机转发给出 `http/https` 地址，动态转发给出 `socks5` 代理地址，复制摘要和 hover 提示都会带上这些入口。

## [1.193.0] - 2026-07-02

### Added
- SSH 生效配置预览的建议卡片会提供推荐检查命令的快捷复制和剪贴板解析入口，让用户可直接沿着建议继续排障。

## [1.192.0] - 2026-07-02

### Added
- SSH 生效配置预览窗口的下一步建议卡片会展示关联步骤标题、检查命令和证据行，让用户在界面中就能看到诊断结论的判断依据。
- SSH 诊断建议在已有检查通过但仍有剩余步骤时，会锚定下一条未完成检查，并在预览卡片和 Markdown 报告建议区带出对应步骤与命令。

## [1.191.0] - 2026-07-02

### Added
- SSH 诊断 Markdown 报告的建议区会前置关联证据行，和建议、关联步骤、关联命令放在一起，便于复制报告后直接说明判断依据。

## [1.190.0] - 2026-07-02

### Added
- SSH 诊断 Markdown 报告的建议区会直接附上关联检查命令，并继续复用报告脱敏和 shell fenced code block 规则，减少复制报告后再向下查找命令的来回。

## [1.189.0] - 2026-07-02

### Added
- SSH 诊断 Markdown 报告的关联步骤会同时写入步骤编号和步骤标题，避免复盘时只看到数字而不知道建议锚定的是哪项检查。

## [1.188.0] - 2026-07-02

### Added
- SSH 诊断 Markdown 报告会写入当前诊断建议，包含建议标题、状态、关联步骤、原因和下一步动作，让复制出的排障记录保留 MuseTerm 的判断结论。

## [1.187.0] - 2026-07-02

### Added
- SSH 诊断 Markdown 报告新增敏感内容检测状态，复制报告时会明确标明是否检测到疑似敏感内容，以及检测到时是否已经脱敏。
- SSH 生效配置预览窗口会根据已解析的检查结果给出下一步建议，区分 DNS、TCP、配置展开、verbose OpenSSH 失败、需关注、未知、继续检查和全部通过等状态。

## [1.186.0] - 2026-07-02

### Added
- SSH 生效配置预览窗口新增检查结果承接能力，可从剪贴板解析 DNS、TCP、`ssh -G` 和 `ssh -vvv` 输出，在命令行内展示通过、失败、需关注或未知状态、证据行与汇总，并可复制 Markdown 检查结果报告。

## [1.185.0] - 2026-07-02

### Added
- SSH 生效配置预览窗口新增本机检查命令区，可一键写入当前生成配置并复制 DNS、TCP、`ssh -G` 和 `ssh -vvv` 检查命令，减少排查跳板链路时手动拼 `-F` 与 alias 的步骤。
- SSH 诊断 Markdown 报告默认复用 Runbook 敏感信息脱敏规则，复制前会遮蔽常见 token、password、Authorization Bearer、私钥块和 URL 凭据，并在报告头部标明脱敏状态。

## [1.183.0] - 2026-07-02

### Added
- SSH 主机菜单新增“预览生效配置”窗口，可查看 MuseTerm 为当前 Profile 生成并传给 OpenSSH 的配置文本、目标 alias、Host 块数量和行数，并可一键复制完整配置。
- SSH 诊断计划的结果复制升级为 Markdown 报告，包含 Profile、链路、生成时间、汇总、每项检查的状态、证据和原始命令，方便粘贴到 Runbook 或问题记录。

## [1.182.0] - 2026-07-02

### Added
- SSH 诊断计划窗口新增“从剪贴板解析输出”入口，每个步骤可读取用户复制的诊断命令输出，并展示通过、失败、需关注或未知状态、摘要和证据行；窗口会汇总已解析结果，并支持复制或清空诊断结果。

## [1.181.0] - 2026-07-02

### Added
- SSH 主机列表新增端口转发徽标和摘要复制入口，可直接看到 Profile 配置了多少条 Local/Remote/Dynamic 转发，并复制可读的监听与目标端点清单。
- SSH 诊断计划新增结果解析模型，可根据 DNS、TCP、生成配置和 verbose OpenSSH 检查的退出码与输出，归类为通过、失败、需关注或未知，并保留关键证据行。

### Fixed
- SSH 路由诊断的 verbose 成功结果会优先展示 `Exit status 0` 作为证据，避免被较早出现的认证日志行抢占。

## [1.180.0] - 2026-07-02

### Added
- SSH 主机列表新增健康徽标，会把连接前预检问题和高风险 SSH 选项前置展示，并在 hover 摘要里列出需要处理的配置问题或安全提醒。

[1.179.0 及更早版本的变更记录](docs/CHANGELOG-archive.md)
