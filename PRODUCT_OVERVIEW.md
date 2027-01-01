# Product Overview

> 最后更新：2027-01-02 | 当前版本：v1.307.0（Build 499） · 官网 v1.307.0-rc2

官网可按已登记的推广活动统计访问和 Mac 下载点击，包含美国 Google 搜索广告。访客同意后，Umami 与 GA4 接收核准的活动标签。点击记录无法证明下载完成或安装。

在插件中心重新确认 termBot 的检查权限后，试试「查看磁盘占用」「在第二个标签页查看 README.md」。内置插件在空闲且已启用 Shell 集成的非生产终端自动执行限定检查。其他命令仍需确认并手动按回车。跟踪成功时原对话展示退出码、可展开的脱敏输出和模型分析。停止等待不会终止命令。

termBot 在生成回复时即可显示 Markdown 表格、标题、列表、引用和代码。表格按列对齐，内容太宽时可以在表格内左右滚动。命令确认按钮只在回复完成且建议通过校验后出现。

官网首页对比 AI agents and SSH 与 termBot 两种首屏。实验沿用同一网址，访客同意统计后才记录分组。2027 年 1 月 29 日 14:00（北京时间）结束分流，默认展示 termBot。仅比较首页下载点击，不推断实际安装。

官网重点展示 termBot 的英文交互示例和使用指南。工具目录与八个工具页可进入安装指南，语言切换仅保留在安装指南中。

官网在访客同意后通过自托管 Umami 和 GA4 统计页面访问及 Mac 下载点击。免费工具、Agent 资源、演示与示例报告不加载统计。

termBot 在本次对话中记住刚切换或单独分析的标签。手动切换后问「这里为什么报错了」，会读取当前选中的标签，继续问「那怎么解决」也会沿用它。想继续讨论切换前的标签，可以在切换后直接问「刚才那个标签为什么报错了」。新建对话或清空上下文可结束关联。

termBot 可以直接听懂「切到第二个标签，然后看看输出」「附加第三个标签」「对比第一和第二个标签」「清空上下文」。单独切换或管理附加项只在本地处理。明确要求查看或对比时，输入框只保留点名的标签，模型收到这些终端的脱敏片段。遇到重名可点击或回复序号继续。

点击插件右上角的外箭头，把当前面板移到独立窗口。在窗口内点击「放回右侧栏」可继续在主窗口使用。两种位置间切换会保留未发送的草稿。点击已分离插件的侧栏图标会唤回原窗口。右上角「···」菜单按插件类型提供查看日志、重启、重载网页或清空对话。

termBot 选定标签或模型后会立即收起弹窗并回到输入框。对比多个标签时，点击「再选一个」追加标签。选中不会自动发送问题。

termBot 模型菜单中的服务商下拉列表跟随插件主题，勾选当前项，选中后自动收起并聚焦模型搜索框。可搜索模型、输入模型 ID 或恢复跟随 MuseTerm 设置。选择只在当前面板中使用，不改全局偏好。

在插件中心启用 [termBot](examples/museterm-termbot/README.md)，就能从右侧栏聊天、切换或新建本地标签，以及对比最多四个所选终端。插件默认关闭。没有附加标签且未要求查看终端时，聊天不带终端内容。每条建议命令都先显示目标，确认后填入，最后由用户按回车。

[隐私政策](docs/legal/privacy.md)列明运营主体杭州若然科技有限公司、隐私请求邮箱和各项统计的关闭与删除方式。

侧栏「录制捷径」用更大的指纹图标标识需要身份验证的捷径。无论是否带标签，图标都在行内垂直居中。

插件可以在主终端右侧打开自己的聊天或网页面板。拖动分隔线调整宽度，应用会记住每个面板的偏好。插件可设置宽度范围并根据可见性和焦点暂停或恢复工作；只加载本地 HTML 的静态 WebView 侧栏可在插件 SDK 中省略 Worker `entry` 与面板 `export`。详见[插件指南](docs/PLUGIN_SYSTEM.md)。

桌面宠物周围的空白区域允许点击和拖选下方内容。切换上一个或下一个标签时遵循项目侧栏顺序，跳过折叠项目和隐藏标签。

安装统计仅限主动同意后发送一次。详细使用统计已暂停，升级清理待发详细事件，保留删除入口。底部提示不阻塞操作，不选择就不发送。「设置 → 行为」可关闭和删除数据。同意后根据本次是否触发首次引导估算首启，未触发或后来才同意的按存量接入处理。详见[隐私说明](docs/legal/privacy.md)。

官网新增三语安装指南、Mac 终端对比、Codex MCP 教程和按服务拆分的诊断步骤。[本地计算器](docs/help/14-tools.md)提供证书提醒日期和 CPU 归一化负载计算，不上传输入。

[官网搜索和分析](docs/ops/WEBSITE.md)支持 Search Console 网域验证、自动生成站点地图，以及经访客同意后启用的 GA4 统计。Mac 应用及离线演示未接入 GA4。

[英文帮助中心](docs/help/README.md)包含 SSH、端口转发、Claude Code 接入与 Linux 巡检解读。官网发布包包含独立录屏页、视频索引信息、响应式 WebP 截图与规范地址跳转。发布时运行 `tools/ops/seo_test.rb` 检查搜索入口。

[Creem 授权与订阅](docs/ops/CREEM.md)使用托管结账、桌面授权和单独部署的订阅状态服务。服务接收签名回调，按许可证 ID 返回权益和截止时间。[部署及测试指南](docs/ops/CREEM_DEPLOY.md)覆盖 Docker 持久化、健康检查与真实沙盒订单。正式商店尚未配置。

[MuseTerm 英文主站](docs/ops/demo/index.html)介绍 Mac 终端、SSH 与 AI 协作，包含真实操作录屏。[MuseTerm Ops](docs/ops/demo/ops.html)是集成在终端内的运维产品，单独展示[运维套餐](docs/ops/demo/pricing.html)、多客户交互演示和英文示例报告。见[官网打包和部署说明](docs/ops/WEBSITE.md)。[英文帮助](docs/help/README.md)、隐私政策、服务条款和退款政策已随官网部署至 [museterm.app](https://museterm.app/)。1.298.0 公开下载含 Ops 预览。可在本地试用，真实收款关闭。

[运维总览与订阅](docs/ops/DASHBOARD.md)现已集成在「SSH 主机 → 客户与定时巡检」。支持客户筛选、主机状态、批次趋势、持续异常合并与恢复提醒。Free、Ops Pro 和 Agency 按定时主机、趋势天数与品牌数量区分。可主动试用 Agency 14 天。正式商店尚未配置，当前不收款。

在「SSH 主机 → 客户与定时巡检」可启用[后台巡检与交付设置](docs/ops/AUTOMATION.md)。当用户登录且电脑唤醒时，应用退出后仍可按计划检查。每个客户可单独配置一个外部异常渠道（HTTPS Webhook、Slack、Telegram、Resend 邮件）及中英文报告品牌。按计划保存最新 HTML、后台调度、外发通知均默认关闭。

[MuseTerm Ops](docs/ops/NATIVE.md) 已在原生侧栏提供多主机健康检查和自动化剧本逐步核验。可在 SSH 主机中选择服务器，组合基础资源、1/5/15 分钟负载、Docker 容器异常、Nginx 工作进程与 SSL 证书到期检查，导出按主机编号汇总的 Markdown。本机保留最近 100 次检查。在[巡检历史与报告](docs/ops/HISTORY.md)中可按主机比较历史读数、按需分析异常，并预览、导出客户报告。无需安装插件或 Ruby。另见[商业化计划](docs/ops/PLAN.md)和[离线演示](docs/ops/demo/demo.html)。 [客户与定时巡检](docs/ops/AUTOMATION.md)支持独立客户分组、本机定时任务、漏检记录及可选的 macOS 异常通知。

设置中的[移动端接入](docs/MOBILE_LAN_CONTINUATION.md)可让已配对的兼容版 WillDeep Android 在公网或局域网连接 Mac 上的 MuseTerm。默认选择“通过互联网”但不自动开启，开启后会持久化接入意图并支持防闲置休眠与后台驻留。公网扫码进入独立的 MuseTerm 专属空间，按「1 个标签 = 1 个会话」查看各终端标签及 Agent 状态；在 Mac 设备卡片按设备独立开启「允许新建终端标签」和「允许对话操控终端标签」后，手机端可通过 Mac 侧 WillDeep 中枢大脑新建本地 Shell 标签并用自然语言操控对应标签（如切换目录、启动 `agy` / `codex` / `claude` / `willdeep` 并持续对话）。终端输入与新建均不随扫码自动授予，密钥库、快捷方式、SSH 配置启动与鼠标事件保持隔离。旧局域网模式的查看、发送与新建仍由 Mac 按设备独立授权。配对码默认只携带证书指纹，五分钟内有效并按剩余时间倒计时；公网配对只显示 `MTR1:` 码，旧版 Android 可切换到局域网兼容码。

## 项目简介

MuseTerm 是一个轻快的 macOS 多标签终端应用，使用 SwiftUI 构建外壳界面，并通过 SwiftTerm 提供本地 shell 终端能力。

## 核心功能

- 技能指南可在设置与菜单中预览、复制或导出。使用 `museterm skill` 或 `museterm help --full` 查看完整指南，MCP 的 `help` 和 `skill` 工具支持按主题查询。
- 本机密钥管理：在「设置 › 自动化 › 密钥」生成、导入、查看、复制和管理密钥；录制保存的受保护输入也显示在同一列表，并标注来源和引用录制。录制被引用时拒绝删除；删除录制或步骤只解除引用，密钥由用户单独确认删除。录制库与密钥密文同处 MuseTerm 私有加密快照，旧 WillDeep 录制只读导入并保留原文件；旧录制的钥匙串值尝试回收，缺失值保留为可修复步骤；旧版“密钥管理”专用钥匙串条目不自动导入。保存录制失败时保留窗口内草稿并支持重试，退出前需完成保存。设置页同一条目的查看／复制在固定 60 秒内复用应用内触控 ID 授权；换条目、通用读取及所有写操作仍逐次验证，失活、睡眠和页面退出撤销复用。明文选区复制沿用仅本设备、隐匿／临时标记及 15 秒清理；能读到两个库文件的同账号应用可解密。CLI/MCP 可请求生成但只获得引用；普通终端工具不会解析引用或接收可识别的明文。详见[密钥读写边界](docs/MUSETERM_SECRET_BOUNDARY.md)。

- 性能报告默认关闭，保留此前保存的选择。用户在「设置 → 行为」开启后，MuseTerm 在 CPU 持续高负载时向 some.im 发送 CPU 指标、脱敏调用栈及前后台状态。用户也可在此关闭并删除已发送的报告。详见[性能报告](docs/PERFORMANCE_REPORTS.md)。

- 全局 SSH 命令追踪开关与连接级 Shell 钩子共同控制新建或重连会话，独立于多行粘贴确认。内置追踪脚本按专用来源处理，用户输入继续遵循安全策略；关闭追踪后需重连以移除已有会话的临时钩子。

- 调整窗口后切换标签，会同步实际 PTY 尺寸并通知前台子进程重绘。退出并重开时，终端按原有尺寸变化顺序回放；如果长时间运行的 WillDeep 只剩下截断后的增量输出，支持此能力的后台也会在窗口尺寸没变时请求原进程重绘输入区和状态栏。

- SSH 进程确认结束后，先解析已接收的输出，再退出可能残留的备用屏幕并恢复终端交互模式，断连与自动重连提示显示在恢复后的普通屏幕中。原有普通屏幕与滚动历史保留，重连继续使用当前标签；后台进程仍存活时，查看器失联不会触发退出清理。

- MCP 扩展：独立访问 token 可按有效期、工具权限、录制 UUID 与终端执行上下文授权；stdio 可用环境 bearer，HTTP 为默认关闭、仅本机 loopback 的 Streamable HTTP（`2025-11-25`），支持 JSON 与单事件 SSE。受限 token 不能在标记为 production 或上下文未知的标签上接管、输入或播放；标记来自录制显式设置与实际 SSH 目标 hook，先于首字节持久化，重连不清除。

- 受控密钥操作与 Harness 协同：任意 AI 通过 `send_text`（或用户手动 `Cmd+V` 粘贴）可直接嵌入 `${SECRET:<name>}`（可选 `:json`/`:base64`/`:shell` 编码），MuseTerm 原生弹窗一键确认（支持本 Tab 会话级信任，高危外发命令如 `curl`/`nc` 强制再确认）并经 Touch ID 注入真实值到 PTY，同时在终端输出流渲染前实时将明文掩码回 `${SECRET:<name>}`，做到远端/文件生效真实值而终端画面、本地存档与 AI 读取均不见明文；亦继续提供 `secret_list`、`secret_request`、`secret_run_in_tab`（`{{SLOT}}` + `muse-secret-ref:<uuid>`）、模板化 `secret_use` 与 fail-closed 的 `secret_capture_kubernetes`。

- Bun + TypeScript 插件中心与 Sidecar 面板：设置页提供多源插件中心（远端服务端 / GitHub 索引源、本地 `.zip` 安全安装与本地开发目录），由 Seatbelt 沙箱内的 Bun 直接驱动 TypeScript 插件并向后兼容 Node；支持原生 SwiftUI Sidecar 聊天栏与沙箱 `WKWebView` 两种侧边面板形态，通过宿主能力桥安全代理 MuseTerm 已配置的 Provider/Model 与脱敏终端上下文，绝不暴露 API Key。声明了 `sidebarEntry` 的已启用侧边栏插件统一汇总在窗口右侧边缘的极窄竖排 Icon 栏中（无可用入口时自动隐藏），点击按插件宽度按需展开并记忆宽度；内置「粘贴历史」支持将图片原图数据一键复制回系统剪贴板。

- 侧栏 Agent 徽标识别 Claude Code、Codex、WillDeep 与 `agy`；`agy` 使用 Antigravity 官方品牌字形（取自本机安装的 Antigravity 资源），未知屏幕状态不猜测完成或空闲。随应用内置「AGY 优化器」 `0.5.0-rc1`，默认关闭。沿用 `0.3.0` 的三项权限。宿主按当前菜单分别处理本地命令、工具及文件编辑和创建审批，复读时核对可见变更，删除和普通问答留给用户。通知和桌面宠物的延迟或静默由宿主在本地处理。通过 `Option+V`、`Command+V` 或 `Ctrl+V` 贴图时，右侧按顺序展示上传预览，宿主按新增附件数移除预览，识别带折叠箭头的 `📎 2 media attached` 回显。失败或等待满 20 秒的预览也会移除，最后一项移除后图片栏自动收起。详见 [Agent 审批自动应答](docs/AGENT_AUTO_RESPOND.md)。本地 CLI 写入配对采用 `0600` 私有令牌文件并兼容旧 Keychain 自动迁移，原地升级不破坏既有配对；磁盘 App 更新与后台 Runtime 版本不一致时在画布与设置页给出清晰提示。

- 标签右侧可展开一列窄图片缩略图。程序通过私有 OSC 7771 序列报出自己的图片后列才出现，点缩略图看大图，草稿图片带删除图标；列表为空或程序退出时列收起，终端恢复满宽。普通文本粘贴不触发图片错误；无缩略图时的图片粘贴错误以浮动提示展示，不额外占用列宽。往已接入该序列的程序（如 willdeep）粘贴图片时，缩略图立即出现；草稿缩略图的删除请求会通过运行时输入队列发送给程序，并由程序移除草稿后确认。协议见 [图片列协议](docs/GALLERY_PROTOCOL.md)。

- 展开和紧凑侧栏的终端标签在目录、运行状态或徽标发生变化时更新，持续输出日志时保持稳定。

- 侧栏六个分区的展开与收起选择会持久保存，冷启动首屏恢复并在多个窗口间即时同步；隐藏后再显示和重新排序不丢失选择。未调整过的快捷路径、常用命令默认展开，其余分区默认收起。

- 侧栏展开宽度可在 220–420pt 间拖动并保存；可在侧栏拖动分区标题，或在“终端设置 → 侧栏”拖动分区把手来调整顺序，排序即时同步并持久化。顶部工具行适配最小宽度，项目导入/新建按钮保持完整的 24pt 点击区域，右侧保留至少 14pt 留白，并适配系统常驻滚动条。折叠为 88pt 时，项目操作按钮位于标题下方。

- 主窗口保留系统标题栏空白热区，可拖动窗口，并按 macOS“桌面与程序坞”设置响应双击缩放、填充、最小化或无操作；终端窗格标题和按钮位于标题栏下方。

- 默认皮肤为“午夜岩蓝”（Midnight Slate），深蓝背景搭配靛蓝高亮；新安装、尚未设置皮肤或偏好值无效时使用，已有有效皮肤选择保持不变。

- 皮肤设置支持一键复制当前皮肤，也可右键指定的内置或自定义皮肤进行复制和编辑；内置皮肤的编辑会先生成副本，原始预设不会被改动。副本自动生成不重名的名称并即时选中。自定义皮肤可改名、删除，并分别调整前景、背景、光标及 ANSI 16 色；自定义内容在重启后保留，窗口界面层级继续沿用来源皮肤。

- 录制捷径可以按条设置回放前验证本人，以及是否允许 AI 回放。验证走触控 ID，没有可用指纹时改用这台 Mac 的登录密码；AI 回放关闭后，MCP、CLI 和 AppleScript 都会被拒绝，本人点击仍可回放。

- 终端输出订阅或 App 启动恢复时遇到 Runtime 暂时不可用/超时，自动按 0.25、1、3 秒退避重试，随后每 5 秒继续限速重连，断线期间可手动立即重连；输入通道临时失败也会启动恢复。仍存活的原会话按 UUID 和代次附着，不重放输入；身份变化、协议不兼容等错误停止重试。并发冷启动等待同一个后台就绪，更新应用时保留后台及其进程。创建前同步保存私有工作区的待创建服务身份，退出发生在创建确认前时可在相同后台接回替代进程；明确拒绝创建时清除待创建状态并恢复重试资格。

- 后台明确确认保存的本地会话已不存在时，在原目录重新打开普通 shell，使用新的进程代次、保留项目/分屏布局，并提示原任务未恢复。该策略只适用于已知普通本地 shell，不自动执行 Profile 启动命令；SSH、自定义程序、已删除 Profile、未知配置和身份不匹配均不会自动替换。已结束会话提供“新建本地终端”入口；失败窗格保持可见，不连带隐藏正常分屏。主窗口和悬浮窗口的恢复提示独立占行，不覆盖终端文字。

- 图片与 Markdown 预览：来源终端旁按需展开右栏，可调整宽度或独立窗口查看，支持缩放、复制、源码切换及本地文件刷新；`museterm preview` / MCP `preview` 可供 Agent 请求显示结果，也可直接传入 base64 图片，不必先落成本机文件。预览脚本关闭，网络图片手动加载，细节见 `docs/MEDIA_PREVIEW.md`。

- 项目导入：从 Claude Code、Codex、WillDeep、Qoder、WorkBuddy、dsh 的本地目录元数据勾选导入，跨来源按真实路径去重；导入保持当前终端与焦点，点击分组才打开终端。侧栏采用单行图标入口并支持项目折叠，具体范围见 `docs/PROJECT_IMPORTS.md`。

- 项目可在标题右键菜单中删除；项目内存在前台运行任务时，确认提示会说明关闭影响。

- Agent 标识优先显示 Codex、Claude Code、WillDeep 品牌图标，以小终端框区分 CLI；运行、等待与退出用小状态标记表达，完整名称及识别依据可悬停查看，缺少图标时回退名称。

- rc26 普通应用默认使用独立后台持有新终端；退出/重开界面接回原进程，显式关闭终端才终止该进程。退出前保存失败会取消退出并保留当前会话。旧 LocalProcess 运行会话不承诺无缝迁移，测试宿主仍需显式启用隔离后台。完整单测 621/621、未签名 Universal Release 构建及同一 Release 后台的真实 WillDeep/SSH 验证通过；Release App 未启动，本机应用尚未替换。当前权威验收索引见 `docs/verification/willdeep-workspace-runtime/README.md`，下文能力详述中保留的阶段状态以该索引为准。

- rc24 增加损坏后台端点的 5 项真实客户端/PTY 回归，拒绝异常后保持原进程；完整回归 616/616。实际回环 SSH 认证、网络断开、显式重连和错误密钥拒绝 10 项通过，失败夹具也清理临时密钥；外部服务器、GUI/Profile 与正式入口仍继续验收。

- rc23 后台粘贴将正文与标记作为完整单请求，拒绝不留下半次粘贴，保持输入法组合态清理；悬浮按钮可见并可收回。干净 zsh、批准/拒绝及最终完整回归 611/611 通过。实际主窗口/悬浮/收回粘贴保持原终端，真实 WillDeep 审批跨悬浮/收回保持唯一，批准完成及定向已读通过；自有 QA 与私有 Runtime 已清理。正式后台入口仍关闭，其他验收继续推进。

- 项目 CLI/MCP 的 14 项操作已在真实中文单窗口 GUI 验证：后台创建和移动不抢焦点、原进程保持，实际 MCP stdio 调整比例与关闭，显式定位后输入只到目标终端。关闭回执与 PID 实际退出分开核验。隔离 QA 只使用私有文件及进程内测试凭据，不读取正式配对令牌；其他窗口/布局/语言场景继续验收。

- 当前界面已实际接回 rc5 同协议旧后台的原 PTY，保持原进程和普通输入；缺失工具能力明确报错、不强换服务。当前 WillDeep 审批在该旧后台跨 UI 强制结束及离线至少 51.700 秒后仍唯一，恢复批准和已读清零通过；其他版本、协议不兼容及损坏端点仍待专项核验。

- 独立后台的 64 会话列表已通过真实 PTY/Swift 连接器容量验收，合法路径转义、命令和 Agent 元数据不再使旧 256 KiB 队列溢出断线。请求与响应分开设限，超大响应明确报错；第 65 个会话拒绝而不影响原进程。正常后台入口仍待整体联合验收后开放。

- 项目/分屏中文实际主流程已验证独立输入、指定目录新项目、移动叶子保持原进程、拖动比例保存、取消/确认关闭及原身份恢复。纯布局变更会自动更新工具快照；项目编辑目标与弹窗绑定，首次重命名不会误开新建表单。完整 CLI/MCP GUI、多窗口/全布局、悬浮和窄窗口仍待专项验收。

- 后台已读请求在途时，重复调用明确返回 pending 结果且不重复发送；旧版本已读只刷新当前事项，调用方可按最新版本重试。重复点击不误报后台断线，查看器释放后也会完成原回调。

- 后台已解析输出位置会按工作区定期保存，持续输出不无限推迟检查点；隔离 App 实际强制结束后重开已验证原 PTY、原焦点及唯一普通提醒保持，旧命令不重复处理，新离线命令仍能识别。恢复边界为最后成功保存位置，未保存窗口不承诺零丢失；真实 WillDeep 审批中强制结束 UI、离线 42.534 秒后重开也已验证原进程/任务/唯一审批保持，批准后同任务完成、点击已读 UI/后台清零；多窗口和全布局仍待联合验收。

- 项目布局 CLI/MCP：按稳定 UUID 查询、创建、重命名、移动、重排、分屏、调整比例和关闭，返回按项目汇总的 Agent/待处理状态；写入复用配对与开关，默认保留当前焦点和未读。请求绑定 UI 运行代次及有限有效期；布局仍需 UI 在线，创建身份与进程就绪、关闭请求与结束确认分别核验。协议见 `docs/PROJECT_LAYOUT_TOOLS.md`。

- WillDeep 原生状态、项目分组/分屏与独立后台已经实现并取得隔离联合验证；当前阶段逐项审计见 `docs/verification/willdeep-workspace-runtime/completion-audit.md`。原方案阶段 0–5 的实现与约定验收已完成，完整单测 621/621、后补同名同目录项目用例 1/1、Rust 原生模块 16/16；当前真实待处理导航和原进程恢复已复验。历史失败及未覆盖场景分别保留，尚未提交、发布或安装。
- 独立后台提供私有 Unix socket、真实 PTY 创建/读写/订阅、resize、关闭、输入去重、控制代次及有界回放。rc26 普通应用源码默认启用，测试宿主仍须显式隔离；真实 App 正常退出和强制结束后重新接回原 shell/WillDeep/审批已有证据。本机旧安装尚未替换。
- 后台持有 WillDeep 原生状态、事件和待处理归约；全部查看端离线仍保留原任务和审批。真实输入锁、人工解锁与输入 ACK 有回归覆盖；项目 CLI/MCP 的 14 项实际界面联合操作通过，关闭请求与目标 PID 实际退出分别核验。
- 独立后台恢复与手动配置快照分开：退出先保存项目/分屏、终端 UUID/代次、悬浮归属，再断开查看端；保存失败取消退出，附着原 PTY 不重发启动命令。私有记录不复制环境或凭据；正常退出、强制结束、记录缺失找回及实际项目布局恢复已有验证，未知配置仅附着、不猜测启动命令。
- 手动文本粘贴单次最多 8 MiB（按 UTF-8 字节计）。多行确认覆盖整段文本，拒绝时不会写入粘贴标记。超过单帧容量的文本按序分块发送，每块都会核对回显状态、前台进程和控制权，整段共用一对括号粘贴标记。仅在后台明确因缓冲区已满而拒收时等待重试。若部分内容已发送后中断，会提示检查终端，并取消后续排队输入，避免回车提交残缺命令。
- 中文实际主窗口/悬浮/收回粘贴与原生审批连续性通过。中英文 220 点侧栏已核对。rc27 捕获到 shell 初始化 echo 变化触发正确写前拒绝，重启成功路径改等真实提示符，安全拒绝后显式恢复；两项各 60 次共 120/120、完整 621/621 通过，原失败报告保留。SSH Profile 的真实认证、手动/自动重连、重试上限和错误主机密钥拒绝有离屏 AppKit/PTY 证据，不冒充外部机器或完整 App 菜单验证。

- 通用 Agent 绑定、报告、事件和等待自动路由后台，与 WillDeep 原生状态共用权威存储；状态上报不授予输入权限。命令等待使用真实 shell 命令身份，普通提醒由后台生成和去重；项目布局经在线 UI 工具桥操作。实际生成 CLI 与原生端点双等待通过，查看端离线后同任务完成，取消/EOF 会清理等待。

- 普通终端提醒与 Agent 共用待处理列表，独立后台已接管提醒生成、去重和已读，界面退出后继续积累；新鲜原生 Agent 响铃复用语义事项，未知且没有语义事项时保留普通响铃兜底：按现有分类开关及阈值接入响铃、命令失败、长命令完成和进程退出；列表数量与红点共用存储，红点表示未读且仍受通知/徽标显示设置控制。重复命令/进程结束回调去重，连续响铃合并；普通提醒查看后解决，Agent 问题查看后仍保留。

- 会话事件与 Agent 状态：主窗口和悬浮面板共用存活会话注册表及有界元数据事件日志；支持 Claude Code、Codex 本机前台识别、有限审批规则和状态专用凭据上报。侧栏聚合待处理事项，已查看的问题仍保留至明确继续工作或关闭；通知可定位原终端。CLI/MCP 支持绑定、上报、查询、事件读取和按具体身份异步等待，等待期间可取消、续租和释放；不自动续租、不自动审批。设置提供 Agent 跟踪和提醒开关。使用方法和局限见 `docs/AGENT_STATE_EVENTS.md`。

- Runtime 会话快照在同一进程代次内按 revision 单调更新，迟到的状态响应不能撤销已确认的接管、恢复已释放的租约或回退续租期限。接管／续租只有在 ACK 交付时当前 owner、控制 epoch 和期限仍有效才报告成功。

- MCP 标签接管：先通过 `help` 学习协作流程，再用明确的标签 UUID 调用 `takeover_tab`、`renew_tab_control` 与 `release_tab`。接管标签显示 AI 图标，主窗口和悬浮窗口覆盖淡色输入锁；人工解锁即交还人工并拒绝迟到的 AI 输入。租约在 120 秒内无输入或续租时自动释放，长任务应每 60 秒显式续租；正常 MCP 退出尝试释放，终端退出和标签关闭也会释放。释放不会中断运行中的 shell 命令。MCP 写入已有标签不再切换当前标签，支持人在其他标签工作。接管期间的可见输入以本机私有 JSONL 文件存档，密码输入省略、已知敏感模式脱敏，设置 › 工具提供存档目录入口；部分输入在回车或释放时落盘，文件保留至手动删除。

- 原生内联图片：终端直接渲染 Kitty Graphics Protocol、iTerm2 Inline Images 与 Sixel 图片，适用于本地命令及 SSH 远端程序；独立终端后台将 Kitty 的放置、帧确认和协议错误送回请求程序。启动环境声明 MuseTerm、版本、真彩色与协议能力，设置 › 行为可将每标签图片缓存配置为 32–512 MB，默认 128 MB。
- 自动更新：通过 Sparkle 2 读取 some.im/muchtoken 的签名 appcast，支持启动后自动检查与 App 菜单手动检查。appcast 内嵌 Markdown 但未声明 `sparkle:descriptionFormat` 时，更新弹窗中的发布说明用系统 Markdown 解析器重新渲染为富文本（标题、列表、加粗、斜体、行内代码），检测失败时回退纯文本显示。
- 会话隧道：在用户已经通过交互式 SSH 手工进入二跳、三跳服务器后，可直接把当前终端会话临时切换为 TCP 隧道载体。本机仅在 `127.0.0.1` 监听指定端口，远端优先通过随 App 打包的 Go 静态助手连接最深层服务器可访问的 MySQL、PostgreSQL、Redis、Web 服务或任意 TCP 服务，并使用带随机 token 的 JSONL + Base64 协议复用多个本机客户端连接。启动时会先探测最深层远端的 Linux/macOS 与 amd64/arm64 架构，通过低于交互式 PTY canonical 单行上限的短 loader 自动上传匹配二进制到临时文件并以 `0700` 权限运行；远端确认收到一块后才继续传下一块。若平台不匹配或缺少对应资源且远端有 Python 3，则回退到内存中运行的 Python 助手。最近使用的 12 组名称、远端主机/端口和本机端口会持久化并在创建面板中一键回填，同一份历史也通过 MCP `list_session_tunnel_presets` 暴露，并可由 `start_session_tunnel.preset` 直接复用。终端区域显示高辨识度蒙版并暂停人工输入，右侧检查器展示三段路由、运行时间、流量和连接明细；停止、标签关闭或进程退出时会清理监听、远端连接和临时助手文件并恢复终端。启动命令经 `/bin/sh` 包装，兼容当前登录 shell 为 zsh、bash 或 fish。
- 在「录制捷径 → 自动化剧本」创建多步骤剧本。编辑器按三列显示目标，默认选中当前终端，自动填写剧本标题和步骤名称。可以只写命令，也可以展开变量和步骤选项，选择多个已保存的 SSH 主机。编辑器支持切换 AI Provider 与模型、在空自然语言输入框按 `Tab` 填入示例提示、用自然语言生成待审阅草稿以及根据已填步骤让 AI 生成剧本用途；用户可先做格式与风险测试，再显式运行，或通过菜单选择「复制 YAML」/「下载 YAML」导出及导入受限 Ansible YAML。运行前核对目标和展开命令，生产环境需额外勾选确认。使用 Bash 或 Zsh 命令追踪逐步核对退出码，超时、失败、失联或取消后停止该目标后续步骤。剧本引用 SSH 配置，不复制凭据。「忽略错误」只作用于 Ansible 导出。运行记录仅保留当前工作区最近一次，暂不自动重试或回滚。
- 外部 AI 可通过 [MCP 提交剧本草稿](docs/PLAYBOOK_DRAFTS.md)。在「录制捷径 → 自动化剧本」选择「审阅 MCP 草稿」，确认目标和命令后保存。待审阅列表最多临时保留 8 份，退出应用时清空。

- AI 自然语言命令辅助：默认在终端内双击 `Control` 唤起输入条，也可在设置 › 行为改为双击 `Shift` 或关闭；输入区至少两行；输入条上可以选择服务和模型，两者联动：选定服务后，模型列表换成该服务可发现的模型，默认包含 Ollama 和 Magpie 本地网关；这次选择只用于当前这一轮生成，不改设置里保存的 Provider。用户用自然语言描述目标后，MuseTerm 会把当前本地/SSH 目标、主机、目录、用户、shell 与环境标记交给所选 Provider，生成最多两条单行命令候选。生成与解释显示在终端右上方高层级浮层，不改变终端宽度；浮层明确展示上下文、命令解释和本地复核后的风险等级。关闭按钮或 `Esc` 会取消请求并结束本轮辅助，切换标签也会取消原会话；“填入当前终端”只写入命令文本、不发送回车，生产环境会提醒检查后再执行，最终执行权始终留给用户。AI API Key 使用独立 Keychain service 保存并兼容迁移旧条目；设置窗口按 `Esc` 时会先自动保存未提交的 Key，保存成功后再关闭。
- AI 服务接入 Magpie：用户尚未保存 AI Provider 配置时，MuseTerm会短暂检查本机默认 Magpie 网关并读取其模型列表；已配置的 Provider 始终优先。设置支持手动选择 Magpie、本机模型发现及兼容网关 API Key；模型候选按面板宽度分行展示，不需要横向滚动。
- 全局命令面板与上下文快捷命令：`Cmd+Shift+P` 默认打开类似编辑器的居中命令面板，统一搜索应用操作、自动学习的高频命令、终端录制、快捷路径、SSH 主机与现有标签页；命令块与录制会记录本地/SSH 目标、目录、用户、UID、主机和 shell。相同命令在完全相同且已由 shell 确认的上下文累计执行 3 次且至少成功 2 次后，进入命令面板和侧栏“快捷命令”；敏感、高危、交互式、纯 `cd`/`ssh`/提权切换命令不会学习，进入嵌套 SSH 或提权 shell 后也会暂停学习直到上下文重新确认。快捷命令支持置顶、不再推荐和删除，执行时默认新开匹配标签页，等待 shell 上报真实上下文后再切目录并执行；需要不同用户时采用一次性 `sudo -iu … sh -lc …`，避免永久停留在提权 shell。
- 悬浮终端面板：运行中的标签可分离为无边框悬浮面板，终端进程和输出持续保活；面板支持置顶、收回主窗口和关闭，可在设置中独立调整整窗透明度。关闭运行中会话与普通标签共用同一确认偏好，窗口圆角由 AppKit 内容层统一裁剪。
- 快捷项拉黑管理：最近/常用路径和自动学习的常用命令均可加入黑名单，拉黑后不再记录或推荐；设置 › 行为提供路径与命令黑名单列表，可逐条撤销并即时作用于现有窗口。

- 多标签终端：左侧纵向标签列表，支持新建、切换、关闭标签；新建本地标签时会默认继承当前本地 active tab 的工作目录，显式传入目录和 SSH 标签不受影响；展开侧栏时标签列表直接作为主功能区域呈现，当前标签使用更清爽的皮肤化浅色选中态，侧栏可从当前 `220pt` 最小宽度向右拖拽加宽并持久化；本地 shell 会记录最近呆过和最常用的工作目录，并在“录制捷径”上方展示“快捷路径”，可手工选择本机文件夹加入，点击路径即可在该目录新建标签，每条路径菜单也可在文件夹中打开对应目录，快捷路径反馈使用 info、success、warning、error 语义 alert 条展示，路径记录会即时更新并后台防抖保存，避免拖慢新开标签；常用路径至少访问 5 次才展示，并排除已经显示在最近路径中的目录，避免同一路径重复刷屏；最近路径和常用路径标题优先展示最末级目录名，遇到 `Downloads`、`Documents` 等泛化末级目录时带上父级上下文；录制捷径、文件传输和 SSH 主机等低频工具保持折叠区分层；侧栏标题使用两行紧凑工具区，应用名保持单行显示；标签行会显示当前会话 shell 短标；关闭按钮仅在鼠标悬停到整块标签行时显示，并可通过侧栏图标或设置开关折叠列表。
- 标签快捷键：支持 `Cmd+T` 新建、`Cmd+W` 关闭当前标签、`Cmd+Shift+[` / `Cmd+Shift+]` 前后切换，以及 `Cmd+1` 到 `Cmd+9` 直达标签；命令行默认用 `Cmd+Left` / `Cmd+Right` 跳到行首 / 行尾，并转发 shell 通用的 `Control-A` / `Control-E`，两项均可在设置 › 行为中直接录入新组合、清除或恢复默认；`Cmd+W` 会在本地事件层、菜单命令和终端窗口关闭请求层按同一次键盘事件去重，并在关闭确认弹窗期间阻止重入关闭，只移除当前标签，运行中的终端进程关闭前会确认一次，确认后也会保留其它标签和 App 窗口，关闭最后一个标签时关闭当前窗口、最后一个窗口关闭后 App 退出；标签标题后用浅色 `⌘N` 标注对应快捷键。
- 侧栏与终端窗格顶部显示同一个终端标题。本地终端使用当前目录名，SSH 会话保留连接名称。展开侧栏时，悬停标题可显示全名，Agent 状态图标可查看任务名。

- 标签 shell 标识：本地和 SSH 会话会在侧栏标签摘要前显示轻量 shell badge，例如 zsh、bash、fish，方便区分不同 shell 环境。
- 工作区保存与恢复：标签菜单支持 `Option+Cmd+S` 保存当前本地/SSH 标签、选中标签和本地工作目录，`Option+Cmd+O` 可确认后从上次快照恢复；本地 shell 会直接启动到已保存目录，SSH 标签恢复连接入口，但不会冻结或恢复已经运行的进程现场。
- 快速建签：预热下一份终端控制器，并延后补位以减少新建标签后的主线程阻塞。
- 本地 shell：每个标签启动一个独立登录 shell。
- SSH 主机：侧栏可保存并打开 SSH profile，支持从 `~/.ssh/config` 导入明确 Host 条目，默认导入入口会展开 `Include` 指令，支持相对路径与 glob 文件匹配，并跳过递归 include；导入时会把 `Host *` 和 `Host *.internal` 这类只包含模式的默认块按 alias 匹配后应用到明确 Host Profile，并支持 `!host` 否定模式；`HostName` 会展开 `%h`、`%n` 和 `%%` token，`IdentityFile` 会展开 `%h`、`%n`、`%r`、`%d` 和 `%%` token；具体 Host block 的同名标量配置会覆盖这些默认值，多值配置如 `IdentityFile` 会继续叠加；同一个 `Host` block 里的多个明确 alias 会展开成多个 Profile，并继续跳过通配符、否定 alias 和重复 alias；导入 bracketed IPv6 端口转发和 `ProxyJump` 跳板主机时会把 `[地址]:端口` 规范化为内部 host，再由摘要、编辑器和导出统一渲染；也可把单个 Profile 复制为 OpenSSH config 片段且不改写用户原文件；列表可把收藏主机固定到顶部收藏分组并显示星标，也会把非收藏的最近连接主机固定到顶部最近连接分组并显示时钟标记；列表可按名称、主机、用户、环境、分组、标签与跳转机信息搜索，支持按标签筛选、按分组展示，并可收起/展开单个分组或一键展开/收起全部分组；Profile 编辑器可维护分组和标签，并在端口转发文本框下方实时预览已解析的 Local/Remote/Dynamic 规则、监听端点、目标端点和本地入口；编辑窗口会限制高度并固定底部取消/保存按钮，中间配置区可滚动；单击主机名整块区域即可直接连接，「…」菜单保留收藏/取消收藏、清除最近记录、编辑、复制配置、预览生效配置、复制端口转发摘要、访问端口转发、打开诊断计划与删除；主机行会用健康徽标前置展示连接前预检问题和高风险 SSH 选项，并在 hover 摘要里列出最近连接时间、累计打开次数、需要处理的配置问题或安全提醒；hover 摘要还会解释当前连接行为，直接展示保活、连接复用、自动重连和端口转发失败处理策略，并识别高级 SSH 选项里的手动覆盖；端口转发徽标会显示 Local/Remote/Dynamic 转发数量，hover 摘要和复制摘要会直接列出监听与目标端点，IPv6 endpoint 会显示为 `[地址]:端口`，生成的 OpenSSH config 也会用同样的括号格式避免 IPv6 冒号歧义，并附上去重后的本地 HTTP/HTTPS 入口或 SOCKS 代理 URL；主机菜单可直接打开已建立 LocalForward 后浏览器可访问的本机 URL，并在打开成功或失败时给出侧栏反馈，也可复制 DynamicForward 的 SOCKS 代理地址；支持用户名、端口、不同密钥文件、额外 SSH 选项、目标主机与跳转机协议层保活、OpenSSH 连接复用、按断线原因分类并展示原因的保守自动重连、断线后手动重连、结构化端口转发、跳板链路摘要、常见连接失败诊断提示、链路失败位置摘要、结构化链路探测计划、链路检查结果解析、可粘贴链路探测命令、Host Key 修复向导、远端 shell hook 和连接后启动命令；Host Key 修复向导会为 IPv6 主机生成正确的 known_hosts 清理目标，默认端口使用裸 IPv6，自定义端口使用 `[IPv6]:端口`，并在 OpenSSH 报出具体 known_hosts 位置时生成带 `-f` 的清理命令且正确引用带空格路径；SSH 高风险选项分析会识别带引号的 `ForwardAgent`、`StrictHostKeyChecking` 和 known_hosts 相关选项，也会检查 known_hosts 多值列表中的 `/dev/null` 或 `none`；生效配置预览窗口会展示 MuseTerm 为当前 Profile 生成并传给 OpenSSH 的配置文本、目标 alias、Host 块数量和行数，并可一键复制完整配置，也可写入当前生成配置后复制 DNS、TCP、`ssh -G` 和 `ssh -vvv` 本机检查命令；预览窗口还能从剪贴板解析这些检查命令的输出，在命令行内展示通过、失败、需关注或未知状态、证据行和汇总，并根据已解析结果提示下一步建议，建议卡片会带出关联步骤标题、检查命令和证据行，并可直接复制推荐检查命令或从剪贴板解析这条推荐检查输出；当已有检查通过但仍有剩余步骤时，建议会锚定下一条未完成检查并带出对应命令，也可复制带诊断建议的 Markdown 检查结果报告；诊断计划窗口可按链路展示 DNS、TCP、生成配置和逐跳 verbose 检查，并支持复制全部命令或逐条填入本地终端，填入时不自动回车执行；每个诊断步骤可从剪贴板解析刚复制的命令输出，把结果归类为通过、失败、需关注或未知并保留证据行，复制结果会生成包含 Profile、链路、汇总、当前诊断建议、关联步骤标题、关联命令、关联证据、证据和命令的 Markdown 报告，并默认复用 Runbook 脱敏规则遮蔽常见 token、password、Authorization Bearer、私钥块和 URL 凭据，报告头部会标明是否检测到疑似敏感内容以及是否已脱敏；编辑器会对重复端口转发监听、目标主机或跳转机密钥路径不可用、私钥权限过宽等连接前配置问题给出静态体检提示，并对 `ForwardAgent yes`、关闭 Host Key 校验、known_hosts 写入 `/dev/null` 等高风险高级选项给出可见提醒。
- SSH 环境标记：SSH profile 可标记开发、预发、生产环境，侧栏与标签行会显示 DEV/STG/PROD 短标；生产环境使用柔和暖色提醒，避免高饱和红色造成过强警报感。
- 跳转机：SSH profile 支持一跳、二跳、三跳及更多多跳路由，每一跳可配置自己的用户、端口和密钥。
- 终端录制：侧栏可录制当前终端输入，生成可回放的终端捷径，并保留原始输入延迟；录制事件会按换行/Enter 合并为整句输入，新 JSON 使用字符串形式的 `text` / `bytes` 字段，同时兼容旧数字数组格式。
- 录制编辑：录制捷径列表点击播放三角会在当前标签回放；行尾菜单可以改名、删除，也可以单独打开「回放前验证本人」和关闭「允许 AI 回放」。打开验证后，点击、命令面板和自动化回放都要先通过触控 ID 或这台 Mac 的登录密码，取消、失败和超时都不会播放。关闭 AI 回放后，MCP、CLI 和 AppleScript 会被拒绝，本人点击仍可回放。JSON 里对应 `requiresUserAuthentication` 和 `allowsAutomationPlayback`，旧录制不写这两项时保持直接回放并允许 AI 回放；录制捷径支持 JSON 编辑，编辑按钮右键可用系统里已安装的常见文本编辑器打开整份录制的草稿，应用修改前会检查原录制是否有更新，编辑器下方提供文字输入、密码输入和等待时间的写法提示，并可按录制捷径与 `protectedBytesReference` 密码名录入、更新或清除受保护输入；删除前会弹确认框说明受保护输入会一并删除且不可撤销；录制文件存放在 WillDeep 共用的 `~/Library/Application Support/WillDeep/terminal-shortcuts/shortcuts.json`，不回显输入通过本地 AES-GCM protected vault 保存，JSON 仅保存引用；首次读取旧 MuseTerm 录制会自动迁移到共用目录。
- 单条录制编辑与标签：录制行的「…」菜单可在外部文本编辑器打开该条录制的输入步骤。保存 JSON 后回到 MuseTerm 选择「应用修改」，通过校验后才会写入录制。受保护输入只导出引用。「管理标签」可以逐个添加、改名和移除标签；侧栏在名称下方显示胶囊标签，容纳不下时显示其余标签的数量，悬停可查看完整列表。标签以 `tags` 字段保存，旧录制默认无标签。
- rz/sz 文件传输：侧栏提供上传和下载入口，上传可选择本机文件并通过远端 `rz` 接收，下载先输入远端文件路径，再选择本机文件夹；自动沿用远端文件名，已有同名文件时自动加序号，保留原文件。上传转义控制字节以兼容交互式多跳 SSH，并按受控窗口分块等待终端确认，避免数据过快进入后台时丢失；工具探测忽略命令回显，兼容 Bash、Zsh 和 fish 提示符。传输失败、取消或超时后取消远端工具并按独立结束标记恢复终端；未收到恢复确认时明确提示，不把协议帧当成正常终端输出。mosh 会话会提示改用普通 SSH 或 scp/rsync。
- 传输进度：上传和下载都显示当前文件名、百分比、已传输量／总量，以及工具可提供的平均速度；暂未获得总量时使用不确定进度条。取消按钮放在第二行，避免挤压上传／下载按钮；三个按钮的整块背景均可点击。
- 传输依赖提示：开始传输前检查远端 `rz`/`sz` 支持；远端缺少 `lrzsz` 时会在终端提示常见 Linux 发行版和 macOS 的安装命令，本机缺少 `lrzsz` 时提示使用 Homebrew 安装。
- 标签保活：切换标签时终端渲染视图常驻，避免已有输出丢失或变空白。
- 终端状态：自动同步终端标题、当前目录和进程退出状态。
- 通知提醒：设置页提供通知分组，可开启终端响铃、明显命令失败和长任务完成提醒；当前标签保持静默，App 前台时非当前标签只在侧栏显示小圆点，App 不活跃时才发送系统通知；标签正被 AI 接管时，后台的任务完成不发系统通知，人在处理该标签时才发，失败、响铃、进程退出和需要回答的事项不受影响；失败提醒会结合耗时阈值和错误输出信号，长任务完成、单标签冷却时间和通知中是否包含脱敏命令文本均可配置；通知 payload、单标签冷却 key 和命令隐私开关有独立契约测试，减少通知疲劳和后续改动跑偏。
- 多屏选区与滚屏历史：在终端中拖拽选择文本时，鼠标靠近视图顶部或底部会自动滚动 scrollback，并持续延伸当前选区，支持一次选中跨多屏输出；默认开启选中即复制，拖选、双击选词、三击选行或 Shift 点击扩展选区后松开鼠标即写入剪贴板，鼠标上报模式（tmux、vim）下的普通点击和纯空白选区不会覆盖剪贴板，可在设置 › 行为关闭；设置 › 行为可配置每个终端标签的回滚历史行数，默认 3000 行，最高 20000 行。
- ⌘+点击打开链接：按住 Command 悬停在终端输出里的 URL 或文件路径上会出现下划线，点击即打开。`http/https` 网页用默认浏览器；图片地址（png、jpg、gif、webp、heic 等）先下载到临时目录（最大 20 MB、须为 `image/*`），再用默认看图 App（如"预览"）打开，失败自动改用浏览器，可在设置 › 行为关闭改为一律用浏览器；本地 Markdown 等文件按当前标签工作目录解析相对路径、`~/` 和 `file://`，并自动去掉 `:行号:列号` 后缀，交给默认 App 打开；`ls` 输出里不带 `/` 的裸文件名同样可以 ⌘+单击打开（悬停无下划线，找不到时不提示），目录在 Finder 中打开；脚本、无扩展名可执行文件和 `.app` 等只在 Finder 中显示，不直接运行；SSH 远端会话里的路径不会在本机打开，会在点击处给出提示。
- 结构化命令块：旁路记录用户提交的命令、工作目录、时间、输出尾部、紧凑输出摘要、命令生命周期状态、命令风险画像、命令开始来源、退出/中断状态、完成来源、命令边界可信度和边界原因码，可区分 shell hook、用户输入推断、进程退出兜底、用户中断与覆盖结束，并用 `running`、`succeeded`、`failed`、`interrupted`、`superseded`、`completed_unknown_status` 稳定描述生命周期，用 `read_only`、`mutating`、`dangerous`、`unknown` 和稳定 reason code 描述命令是否只读、会修改状态、高危或无法可靠判断，用 `high`、`medium`、`low` 标明边界质量，用 `shell_integration_start`、`process_exit_completion`、`command_still_running` 等稳定 reason code 解释边界判断来源，为历史搜索、Runbook 和 AI Explain 提供基础数据。
- Shell integration：本地 zsh 和 fish 会加载 MuseTerm 专用 preexec/postexec hook 以回传命令开始和真实退出码，本地 bash 通过生成 rcfile 挂载 `PROMPT_COMMAND` 回传退出码；本地会话会记录登录 shell 名，SSH 启动时会先发送轻量 shell 探测 marker，把 `$SHELL` 归一化为 `zsh` / `bash` / `fish` 等稳定 shell 名；SSH profile 可为远端 zsh 回传命令开始和退出码，为远端 bash 回传退出码，不写入远端启动文件；其他 shell 暂时使用保守识别。
- 命令搜索面板：右侧检查面板可搜索当前标签的命令、目录、命令块输出和原始滚屏历史，支持仅看失败命令，并支持 `risk:dangerous`、`risk:mutating`、`risk:unknown`、`lifecycle:failed`、`boundary:low` 等结构化查询 token 与普通全文词组合过滤；顶部选项使用紧凑两列排布，控制区间距、Runbook 变量卡片和操作按钮采用更低占高，给下方命令块列表留出更多可浏览空间；命令块会轻量识别错误、警告、URL、文件路径、JSON/YAML、堆栈和 commit hash，失败命令卡片会直接展示首条关键诊断行，并可复制命令、输出尾部、输出摘要、滚屏片段或 AI 上下文；每个命令块底部图标都带有较详细的悬停说明，解释复制、摘要、填入终端和 AI Explain 等动作的影响范围；JSON 输出摘要会自动带上格式化后的 pretty JSON。
- 任务与端口面板：右侧面板可查看运行中的结构化命令块和本机监听 TCP 端口，支持刷新、按进程名/PID/监听地址/端口号/常见服务名/进程工作目录过滤端口，端口行会显示服务名 badge 与工作目录名；`lsof` 返回的 `\xNN` / 八进制字节转义会按 UTF-8 还原，中文进程名和中文目录可正常展示与搜索；支持打开 `localhost` URL、复制监听地址，并可将本机 `kill PID` 填入本地终端等待确认执行；当前会话工具可向本地或 SSH 标签填入端口扫描、进程列表、PID 详情、SIGTERM 和 SIGKILL 命令；面板还展示本次会话命令统计、当天跨重启累计统计、最长耗时、最近失败诊断、连续同类失败提醒和轻量成就徽章。
- AI Explain：命令搜索面板可直接对单条命令块请求 AI 解释，覆盖命令意图、输出状态、失败原因、风险点和下一步建议，并在 Provider 返回内容时流式增量显示；AI 上下文可选择只发命令、当前命令块或当前过滤结果摘要；AI 设置默认推荐 some.im 浏览器连接，浏览器登录固定打开 `https://some.im/customer/login` 并通过 some.im 控制面完成配对，连接成功后自动保存 API Key 并使用 `someim-auto-flash`，同时保留 OpenAI 兼容接口、Anthropic、Google Gemini、Azure OpenAI、OpenRouter、Ollama、llama-server 和自定义端点的手动 Provider / API Key 配置。
- Runbook 导出与回放：命令搜索面板可把当前过滤出的命令块生成 Markdown，支持备注、敏感信息脱敏、输出摘要、失败诊断、最近失败命令 ID、最近失败诊断命令 ID、最近失败工作目录、最近失败诊断工作目录、最近失败输出尾部行号与证据行、最近失败退出码、最近失败耗时、最近失败生命周期状态、最近失败命令来源、最近失败完成来源、最近失败边界可信度、最近失败边界原因码、诊断优先级分数与因素、诊断分类、分类依据与可信度、连续同类失败摘要、连续失败全部命令块 ID、唯一命令、唯一工作目录、上下文变化标记、稳定性枚举与变化原因、平均失败间隔、最近失败间隔、最近间隔趋势、失败节奏分类、暂停重试建议、强度、决策、决策可信度、决策锚定命令 ID、决策依据、决策刷新触发条件、冷却时间、最早重试时间与原因、首次/最近命令文本、命令 ID、工作目录、输出尾部行号与证据行、建议排查命令、结构化建议排查动作、稳定动作 ID、动作来源分类与可信度、动作优先级分数与因素、动作证据锚点、动作作用域、动作预期结果类型、动作预期结果字段、动作预期结果信号、动作结果解析提示、动作结果解释提示、动作结果决策提示、动作结果局限提示、动作敏感结果字段、动作结果脱敏提示、动作结果刷新触发条件、动作结果隐私级别、动作结果分享策略、动作结果保留策略、动作执行模式、执行目标、动作结果适用范围、动作结果新鲜度策略、动作结果复用键字段、动作结果复用策略、动作结果复用验证检查、重试条件、执行前检查、自动化护栏、用户决策点、完成判据、动作观察信号、动作降级步骤、回放脚本、复制到剪贴板和保存为 `.md` 文件；回放脚本可参数化本机路径，并可编辑 `RUNBOOK_HOME` / `RUNBOOK_WORKDIR` 默认值，默认对每条命令逐步确认；单条命令可填入当前终端待执行，但不会自动回车；Runbook 会记录疑似敏感输出数量、脱敏状态、参数化状态、变量默认值、逐步确认状态，以及每条命令的生命周期状态、命令来源、完成来源、边界可信度、边界原因码、错误/警告、URL、路径、commit 和堆栈线索。
- 安全确认：可在设置中开启/关闭多行粘贴确认和高危命令确认；SSH profile 可选择继承全局、强制确认或关闭确认，多行粘贴弹窗会提示一次提交多条命令的风险，识别到 MuseTerm 远端 SSH 命令追踪初始化脚本时会改用专门文案说明临时 shell hook 的用途、边界和失效条件；终端右键菜单可将选中文本转义后作为路径参数填入命令行，普通文件名会单引号转义，已有 `$'...'` / 反斜杠转义形式会原样保留，菜单项保持可点击并在无可用选区时给出系统反馈；右键选区菜单还可复制脱敏文本、Markdown 代码块、AI 解释提示词，识别 URL、路径、明确端口、PID、Git hash、JSON 和常见编码转换，并且端口、PID、Git、路径等排查动作只填入命令等待用户确认；裸数字优先作为 PID 处理，`:3000` 或 `localhost:3000` 等明确端口才展示端口动作，`Foo.swift:42` 等常见文件行号不会误触发端口动作，带 `http://` 或 `https://` 但端口无效的文本不会落入路径菜单；路径子菜单会避开普通短句和语义化版本号等低可信选区，本机路径可在 Finder 中显示，简单单引号和反斜杠转义路径会先静态还原以便识别已存在目录和 `cd` 动作，ANSI-C `$'...'` 不做 shell eval；删除类 `rm -i --` 动作也只填入终端输入区；`rg` 搜索填入动作只面向普通短单行文本，URL、明确端口、PID、Git hash、JSON 和过长单行选区会交给各自上下文动作；Base64 解码动作会过滤短文本、非法 padding 和不可打印结果，避免普通日志片段误触转换入口；高危命令支持内置规则和自定义文本/正则规则，命中规则时会在写入 PTY 前展示预览，取消则不会执行；命令搜索面板会提示疑似敏感输出，并在脱敏开启时对展示、复制、导出和 AI 上下文使用脱敏内容。
- 标签标题：本机会话优先显示当前目录，远端/SSH 标题保留 `user@host` 便于识别。
- App 图标：默认使用 Q 版企鹅终端图标，并支持在设置中切换多款动物头像 Dock 图标；设置页只保留一个企鹅入口，避免默认图标与备选图标重复展示。
- 关于页：系统 App 菜单提供独立“关于MuseTerm”窗口，打开或重新唤起时居中且不保留初始焦点状态，展示 128px 企鹅 PNG 序列动画、可点击的作者主页 `https://83d.me`，并以整卡链接展示来自 83d 产品页的其他 macOS App 与图标；图片编辑、截图、上传分享类推荐统一只保留轻图（QPic / qpic）。
- CLI/MCP 工具桥：支持安装 `museterm` CLI，供本机 AI 工具读取标签页屏幕、历史文本、最近命令块、发送文本或控制键，也可通过 MCP `send_mouse` 在接管的标签中按 1-based 单元格位置发送左键、中键或右键终端点击（须启用目标 TUI 的鼠标跟踪和 MuseTerm 鼠标报告设置，不操作 macOS 指针），并可新建本地标签、按名称打开已保存 SSH Profile、列出和回放终端录制捷径，并可通过 `start_session_tunnel` / `stop_session_tunnel` / `list_session_tunnels` 为已手工登录到二跳、三跳深层服务器的标签启动、停止和查询本机 `127.0.0.1` 会话隧道。工具桥默认只读；写操作必须同时开启“允许已授权客户端写入”并通过逐客户端 Keychain token 验证，授权可随时撤销，授权成功与拒绝均写入权限为 `0600` 的本地 JSONL 审计日志，请求/响应文件使用 `0600`，工具目录使用 `0700`；工具权限与 AppleScript 权限相互独立。回放录制沿用脚本安全策略：含受保护 echo-off 输入的录制会被拒绝，用户关闭了 AI 回放的录制也会被拒绝；要求验证本人的录制会等用户在这台 Mac 上通过触控 ID 或登录密码，通过后才回放；状态快照、命令诊断快照以及 `tabs` / `commands` / MCP `read_commands` 输出会暴露 `schemaVersion`，状态快照还会带单调递增的 `snapshotSequence`、标签 `shellName` 和可选 `sessionTunnelStatus`，并透传到 CLI/MCP 元数据响应，输入/按键/新建标签/打开 SSH/回放录制/会话隧道请求响应也会返回契约版本、App 版本、快照序列号、action 和成功目标 tab；命令诊断快照会提供最近失败命令、最近失败退出码、最近失败耗时、最近失败生命周期状态、最近失败命令来源、最近失败完成来源、最近失败边界可信度、最近失败边界原因码、连续失败窗口全部命令块 ID、唯一命令、唯一工作目录、上下文变化标记、稳定性枚举与变化原因、平均失败间隔、最近失败间隔、最近间隔趋势、失败节奏分类、暂停重试建议、强度、决策、决策可信度、决策锚定命令 ID、决策依据、决策刷新触发条件、冷却时间、最早重试时间与原因、首次/最近命令文本、命令 ID、工作目录和输出证据行、0-100 的 `diagnosticPriorityScore` 和稳定 reason code 组成的 `diagnosticPriorityFactors`，方便外部工具按排查优先级排序并解释分数来源；`museterm input --json`、`museterm key --json`、`museterm tab --json`、`museterm ssh --json` 与 `museterm shortcut --json` 可输出完整 response 元数据，`--timeout SECONDS` 可调整等待 App response 的时间，默认短消息输出保持兼容；MCP `send_text`、`send_key`、`create_tab`、`open_ssh_profile`、`play_shortcut`、`start_session_tunnel` 与 `stop_session_tunnel` 也支持 `timeout` 和 `metadata`，默认短消息兼容，`metadata: true` 时返回完整 response 元数据；MCP `list_tabs metadata:true` 也会返回 `schemaVersion`、App 名称、版本、选中标签 ID 和带 `shellName` / `sessionTunnelStatus` 的标签数组；`screen --json`、`history --json`、`commands`、MCP `read_screen metadata:true`、`read_history metadata:true` 与 `read_commands` 顶层 payload 会带 App 名称、版本、`shellName`、`currentDirectory`、选中标签 ID、标签来源、命令总数、返回命令数、输出尾部截断上限、建议动作执行目标、建议动作结果适用范围、建议动作结果新鲜度策略、建议动作结果复用键字段、建议动作结果复用策略、建议动作结果复用验证检查、建议动作证据锚点、建议动作作用域、建议动作预期结果类型、建议动作预期结果字段、建议动作预期结果信号、建议动作结果解析提示、建议动作结果解释提示、建议动作结果决策提示、建议动作结果局限提示、建议动作敏感结果字段、建议动作结果脱敏提示、建议动作结果刷新触发条件、建议动作结果隐私级别、建议动作结果分享策略、建议动作结果保留策略、建议动作重试条件、建议动作执行前检查、建议动作自动化护栏、建议动作用户决策点、建议动作完成判据，以及每个命令块的生命周期状态、边界可信度、边界原因码和输出尾部截断状态，方便外部工具按 JSON 契约版本兼容处理并判断轮询时是否读到新快照。
- AppleScript 支持：随 App 打包 sdef 词典（含 Standard Suite），`tell application "MuseTerm"` 可枚举标签（标题、目录、shell、busy、屏幕内容、历史、命令记录）、新建/关闭/切换标签、`write text` / `send key` 写入、`execute` 同步执行并取回退出码/输出/耗时（依赖 shell integration 命令边界，挂起 Apple 事件直至命令结束）、按名称打开 SSH 收藏、回放录制快捷方式（含受保护输入的一律拒绝）；`close tab` 默认保留运行中标签确认，压测或批处理可显式传 `skipping confirmation true` 跳过确认并可靠清理；设置 › 工具 提供「允许 AppleScript 写入终端」总开关（默认开，关闭后只读能力保留），错误以 -31000 起的自定义码和本地化消息回传；详见 `docs/APPLESCRIPT_SUPPORT.md`。
- CLI/MCP 命令查询：`museterm commands --query` 与 MCP `read_commands.query` 支持 `risk:`、`lifecycle:` / `state:`、`boundary:` 和普通全文词组合过滤，过滤先于输出尾部截断执行，并在顶层返回 `filteredCommandCount`、`commandQuery` 与 `commandQueryFilters`，便于外部 AI 工具直接读取目标命令块，并解释查询 token 如何被解析。
- AI Provider 设置：设置页支持 OpenAI、Anthropic、Google Gemini、Azure OpenAI、OpenRouter、some.im、Ollama、llama-server 和自定义端点；切换 Provider 时会把仍停留在内置默认值的 Base URL / 模型同步切换到新 Provider 默认值，避免 Ollama 等本地服务继续沿用 Gemini URL；some.im 推理默认 `https://api.niuwoai.com/v1` 国内节点，并可切换到 `https://some.im/v1` 国外节点；some.im 浏览器登录入口始终使用 `https://some.im` 主站，避免把国内推理节点误当作客户控制台页面；Ollama 默认 `http://127.0.0.1:11434/v1`，llama-server 默认 `http://127.0.0.1:8080/v1`；设置页可从 `/models`、Gemini `/models`、Anthropic `/v1/models` 或 Ollama `/api/tags` 自动读取模型候选，用户点击候选即可填入模型；API Key 仅保存到本机 Keychain，保存后会立即读回校验，输入框在已保存时用掩码占位提示。
- 终端 Profile：支持定义多个本地 Profile，每个可自定义 shell（跟随系统/zsh/bash/fish/自定义路径）、提示符风格（系统默认/精简/路径/Git 分支/双行/自定义）、环境变量、启动命令与默认工作目录；侧栏「终端 Profile」区可增删改与设为默认，「+」旁的下拉图标可先选 Profile 再开标签。默认 Profile 不可删除、决定「+」的行为，且随工作区快照持久化恢复。提示符预设通过环境变量驱动共享 shell 集成脚本实现，系统默认 Profile 不改动用户既有 PS1。
- 皮肤系统：提供 40 款皮肤，保留原有 16 款，新增 Catppuccin 四款、Tokyo Night 四款、Rosé Pine 三款、Gruvbox 两款、Everforest 两款、Kanagawa 两款、Ayu 三款、Monokai、Solarized Dark、Tomorrow 与 Tomorrow Night；共 15 款浅色、25 款深色，设置中可按明暗筛选。每款同时应用窗口、侧栏、控件与终端 ANSI 16 色；卡片使用方案自身的 sRGB 前景与背景预览。色值与许可见 [配色来源](docs/terminal-skin-sources.md)。
- 字符配色：ANSI 16 色已并入皮肤，不再单独选择。每个皮肤内置一份与其底色最匹配的 ANSI 调色板（浅色皮肤用高对比深色字，深色皮肤沿用 Dracula / Nord / One Dark / Solarized 等成熟方案），随皮肤切换自动生效，设置卡片下方直接预览。
- 透明与毛玻璃配置：支持独立调整窗口底色不透明度、终端底色不透明度、毛玻璃开关、材质和玻璃强度；关闭毛玻璃后仍可保留清晰透视，开启后显示桌面模糊，且不会降低文字不透明度。
- 字体配置：设置页直接用下拉菜单从 macOS 已安装字体族中选择主字体；回退字体是一份有序列表（最多 8 个，可增删和上下调序），按顺序加入 Core Text 级联，主字体画不出的字符依次向后查找，因此中文字体与图标字体（如 icons-in-terminal）可以同时生效。未安装的回退字体会被跳过而不中断整条链。
- 中文输入法与终端 TUI：Return 确认并结束 IME 组合文本时，MuseTerm 会在写入最终文字后向 PTY 补发同一次 Return，WillDeep 等终端 TUI 可一次回车提交；普通回车、未结束的组合文本和带修饰键的 Return 不会被重复转发。
- 排版配置：支持字号和行高调节。
- 光标配置：支持区块 / 竖线 / 下划线三种样式，并可单独开关闪烁。
- 设置窗口：支持 `Cmd+,` 快捷键，打开或重新唤起时居中且不保留初始焦点状态；使用“外观、终端、连接、通知、智能、自动化”六组侧栏信息架构，并支持设置项搜索，避免十个平铺标签挤在同一行。行为分组可配置标签列表、Option/Meta、鼠标上报、回滚历史行数、主要应用快捷键、行首/行尾快捷键、粘贴确认、危险命令确认和光标。主要快捷键支持直接录入、清除、恢复默认与重复绑定自动让位；命令面板默认 `Cmd+Shift+P`，命令搜索默认 `Cmd+F`，任务与端口面板从侧栏或命令面板进入。
- 紧凑侧栏：折叠态会保留足够宽度避让 macOS 红黄绿窗口按钮，底部仅保留设置图标入口，减少常驻控件占用。

## 技术栈

- 应用：SwiftUI + AppKit
- 终端内核：SwiftTerm
- 平台：macOS 13.0 及以上（覆盖 macOS 13.7）
- 本地化：`Localizable.strings`
- Runbook 导出：`RunbookMarkdownExporter.swift` 独立负责 Markdown 生成、诊断摘要写入、回放脚本生成、路径变量参数化和回放确认包装。
- 敏感信息脱敏：`RunbookSensitiveRedactor.swift` 独立负责 Runbook、AI 上下文、命令搜索展示和诊断摘要里的 token、API Key、URL 凭据与私钥块脱敏。
- AI Explain 客户端：`AIExplainClient.swift` 独立负责 Provider 配置校验、OpenAI/Anthropic/Gemini 兼容流式请求、SSE 增量解析和错误映射，让主视图文件保持在 2000 行以下。
- 安全输入分析：`TerminalSafetyInputAnalyzer.swift` 独立承载多行粘贴识别、高危命令规则、自定义文本/正则规则解析和确认预览控件，让终端宿主视图保持在 2000 行以下。
- 诊断契约：`CommandDiagnosticAction.swift` 独立承载结构化建议排查动作和稳定 action code，`LocalServiceScanner.swift` 独立负责本机监听端口扫描、`lsof` 字段解析、服务名识别和端口搜索匹配模型，`TaskPortPanel.swift` 保留面板、统计与诊断生成逻辑。
- 统计持久化：`PersistentCommandStatsStore.swift` 独立负责每日命令统计的本地 JSON 读写，让任务与端口面板文件保持在 2000 行以下。
- 通知契约：`TerminalNotifications.swift` 将通知触发策略、系统通知 payload 构建、冷却 key 和命令隐私开关拆成可测试的纯逻辑，避免提醒文案、脱敏命令内容与冷却策略在后续迭代中互相漂移。
- SSH Profile 存储不变量：`SSHConnectionStore.profiles` 的所有写入路径（load/upsert/import/favorite/recent）都保存 `normalized` 值；侧栏列表、搜索与排序热路径依赖该不变量直接读取字段，不再逐次做全量归一化深拷贝，新增写入路径必须继续维持该不变量。

## 运行

- 打开 `museterm.xcodeproj`
- 选择 `museterm` scheme
- 在 Xcode 中运行

## 命令行分发

- `npm install -g @niuwoai/museterm@rc` 安装与当前版本一致的命令行。包在 `npm/museterm`，安装时下载 `https://img.niuwoai.com/mac-apps/cli/<版本>/museterm-cli-macos-universal.tar.gz`，核对 SHA256 后放到包内 `bin`。
- 发布用 `ruby scripts/publish_npm_museterm.rb --version <版本>`。它先确认 README 有内容，再下载并核验压缩包，然后以 `rc` 标签发布到 npm。离线契约测试是 `ruby scripts/test/npm_museterm_test.rb`。

## API 概览

Ops 的订阅验证和回调接口见 [Creem 服务说明](docs/ops/CREEM.md)。CLI/MCP 通过本机 `~/Library/Application Support/MuseTerm/Tools` 目录交换状态与输入请求，状态包含标签页屏幕、历史文本、最近结构化命令块、命令诊断摘要和标签 `shellName`，并在顶层暴露 `schemaVersion` 与单调递增的 `snapshotSequence`；`museterm tabs`、`museterm commands` 和 MCP `read_commands` 响应也会透传顶层 `schemaVersion` 与 `snapshotSequence`，MCP `list_tabs` 默认继续返回标签数组，传入 `metadata: true` 时会返回包含 `schemaVersion`、`snapshotSequence`、App 名称、版本、选中标签 ID 和带 `shellName` 标签数组的对象，外部工具无需读取原始状态文件即可判断契约版本、shell 环境和轮询时是否读到新快照；输入/按键请求的 response 文件会返回 `schemaVersion`、App 名称、版本、`snapshotSequence`、`action` 和成功目标 `tabID`，便于外部工具定位请求处理环境，`museterm input --json` 与 `museterm key --json` 可直接输出这份完整响应，`--timeout SECONDS` 可调整等待 App response 文件的时长；MCP `send_text` / `send_key` 支持 `timeout` 和 `metadata` 参数，默认返回短消息，`metadata: true` 时返回完整 response 元数据；`museterm screen --json`、`museterm history --json` 以及 MCP `read_screen` / `read_history` 的 `metadata: true` 会返回 App 名称、版本、标签 `shellName`、`selectedTabID`、文本、字符数、返回字符数、截断上限和截断状态，默认纯文本输出保持兼容；命令块包含生命周期状态、风险等级、风险原因码、开始来源、完成来源、边界可信度、边界原因码和紧凑输出摘要，便于外部工具判断命令是否仍在运行、成功、失败、中断、被覆盖或完成但状态未知，命令本身是只读、会改状态、高危还是暂时无法可靠判断，以及命令边界来自 shell hook 还是输入推断、退出码来自 shell hook 还是进程退出兜底，并直接读取错误、URL、路径和 commit 等关键线索；命令块读取响应会在顶层返回 App 名称、版本、`tabID`、`shellName`、`selectedTabID`、`commandCount`、`filteredCommandCount`、`returnedCommandCount`、`commandQuery`、`commandQueryFilters` 和数字或 `null` 类型的 `outputTailLimit`；命令块输出元数据会区分 App 内部保存的 `outputTail` 是否已相对完整输出截断，以及 `--chars` / MCP `chars` 是否又对返回 tail 做了二次限制：字段包含 `commandLifecycleState`、`commandRiskLevel`、`commandRiskReasons`、`commandBoundaryConfidence`、`commandBoundaryReasons`、`outputTailCharacters`、`outputTailReturnedCharacters`、数字或 `null` 类型的 `outputTailLimit`、`outputTailTruncated` 和 `outputTailStoredTruncated`；命令诊断摘要包含自己的 `schemaVersion`、失败命令数、诊断优先级分数、诊断优先级因素、诊断严重级别、诊断分类、诊断分类依据、诊断分类可信度、最近失败命令、最近失败生命周期状态、最近失败命令风险等级、最近失败命令风险原因码、最近失败边界可信度、最近失败边界原因码、最近失败诊断、失败指纹、连续同类失败、匹配方式、连续失败时间窗、持续时长、平均失败间隔、最近失败间隔、最近间隔趋势、失败节奏分类、暂停重试建议、强度、决策、冷却时间、最早重试时间与原因、建议下一步查看项、建议排查命令和结构化建议排查动作；建议动作包含稳定 `id`、来源诊断分类、动作可信度、动作优先级分数、动作优先级因素、证据锚点、作用域、预期结果类型、预期结果字段、预期结果信号、结果解析提示、结果解释提示、结果决策提示、结果局限提示、敏感结果字段、结果脱敏提示、结果刷新触发条件、结果隐私级别、结果分享策略、结果保留策略、结果适用范围、结果新鲜度策略、结果复用键字段、结果复用策略、结果复用验证检查、执行模式、执行目标、重试条件、执行前检查、自动化护栏、用户决策点、完成判据、标题、原因、命令、执行后观察信号、观察不到预期信号时的降级步骤、安全级别、确认原因和确认要求，`executionMode` 当前为 `stage_only`，外部工具只能填入或展示建议动作，执行仍必须由用户确认；`actionScope` 会描述建议动作主要检查本地网络、权限边界、shell 环境、工作目录、Git 仓库、连续失败上下文或当前会话；`expectedResultKind` 会描述建议命令预期返回监听端口列表、身份与权限信息、PATH、目录列表、Git 状态或上下文快照；`expectedResultFields` 会描述建议命令输出中应重点抽取端口、PID、进程名、当前用户、目录权限、PATH 条目、Git 分支、upstream 和 dirty 状态等字段；`expectedResultSignals` 会描述哪些输出信号代表只读检查已经拿到可用证据；`resultParsingHints` 会描述建议命令输出应如何解析，例如按行文本、空白分隔列、PATH 列表、组合命令输出、目录列表、Git porcelain 状态或可选 Git 输出；`resultInterpretationHints` 会描述建议命令输出应如何解释，例如空端口列表表示本机无监听者、权限输出需要比较用户与权限位、Git dirty 状态需要用户决策；`resultDecisionHints` 会描述建议命令结果应触发的保守决策分支，例如端口 owner 需要用户决定、权限不匹配需要明确提权、缺失 PATH 条目可能需要激活环境或安装、Git dirty 状态需要先处理工作树；`resultCaveats` 会描述建议命令结果的适用局限，例如本机端口扫描只覆盖当前网络命名空间、PATH 只代表当前 shell、Git status 需要位于仓库内；`sensitiveResultFields` 会描述建议命令结果中哪些字段可能携带路径、用户、进程、Git 或目录元数据等敏感上下文；`resultPrivacyLevel` 会汇总建议命令结果的隐私敏感级别；`resultSharingPolicy` 会声明建议命令结果应直接分享、先脱敏再分享，还是仅本地查看；`resultFreshnessPolicy` 会声明建议命令结果是实时快照、上下文绑定，还是仅对当前失败尝试有效；`resultReuseKeyFields` 会声明复用建议命令结果前应比较的上下文字段，例如终端会话、工作目录、Shell 环境、Git 仓库、监听端口、权限元数据或失败指纹；`resultReusePolicy` 会声明历史建议命令结果应先刷新再用、仅在复用键匹配时可用，还是不能跨失败尝试复用；`resultReuseValidationChecks` 会描述复用历史建议命令结果前应完成的机器可读检查，例如刷新动态快照、匹配工作目录、Shell 环境、用户身份、Git 状态或失败指纹；`executionTarget` 会描述建议命令应在当前终端会话、当前工作目录、当前 shell 环境、当前 Git 仓库或当前终端网络命名空间中理解；`retryCondition` 会描述用户考虑重跑失败命令前应满足的条件；`confirmationReasons` 会用稳定 code 说明该动作为什么仍需用户确认，例如上下文敏感、可能暴露敏感上下文、后续可能修改状态或存在重复失败循环风险；`preflightChecks` 会描述填入建议动作前应确认的上下文；`automationGuardrails` 会描述建议动作不能自动越过的边界；`userDecisionPoints` 会描述哪些判断必须交给用户拍板；`completionCriteria` 会描述这一轮排查何时可以收口；`evidenceAnchors` 会用稳定 code 标明建议动作锚定的诊断证据来源；`museterm commands` 和 MCP `read_commands` 会返回 `diagnostics` + `commands` 的 JSON 对象。CLI 支持 `tabs`、`screen`、`history`、`commands`、`input`、`key` 和 `mcp`。任务与端口面板通过系统 `lsof` 读取本机监听 TCP 端口，只展示并填入命令，不会直接结束进程；当前会话进程工具同样只向选中终端填入命令，是否执行由用户按回车确认。录制捷径与受保护录制输入保存在 `~/Library/Application Support/MuseTerm/Secrets/vault.json` 私有加密库（旧 WillDeep 数据只读导入，原文件保留）；工作区快照保存在 `~/Library/Application Support/MuseTerm/Workspaces/last-workspace.json`，每日命令统计保存在 `~/Library/Application Support/MuseTerm/Stats/daily-command-stats.json`，SSH profile 与 AI Provider 非敏感配置保存在用户偏好中，AI API Key 通过 Keychain 保存，仅在 AI Explain 请求时进入对应 Provider 的请求 header 或 query，不写入 MCP 状态；命令搜索面板的脱敏开关会在 Runbook、AI 上下文和 AI Explain 请求中替换常见 token/password/API Key 形态，Runbook 与 AI 当前过滤上下文还会带上最近失败、最近失败命令风险等级、最近失败命令风险原因码、失败指纹、连续同类失败摘要、匹配方式、连续失败时间窗、持续时长、平均失败间隔、最近失败间隔、最近间隔趋势、失败节奏分类、暂停重试建议、强度、决策、冷却时间、最早重试时间与原因、建议排查命令、结构化建议排查动作、稳定动作 ID、动作来源分类与可信度、动作优先级分数与因素、动作证据锚点、动作作用域、动作预期结果类型、动作预期结果字段、动作预期结果信号、动作结果解析提示、动作结果解释提示、动作结果决策提示、动作结果局限提示、动作敏感结果字段、动作结果脱敏提示、动作结果刷新触发条件、动作结果隐私级别、动作结果分享策略、动作结果保留策略、动作结果适用范围、动作结果新鲜度策略、动作结果复用键字段、动作结果复用策略、动作结果复用验证检查、动作执行模式、动作执行目标、动作重试条件、动作确认原因、动作执行前检查、动作自动化护栏、动作用户决策点、动作完成判据、动作观察信号、动作降级步骤、诊断分类、诊断分类依据、诊断分类可信度、诊断严重级别、诊断优先级分数和诊断优先级因素；运行时 SSH config 生成到 `~/Library/Application Support/MuseTerm/SSH`，包含 SSH profile 的保活、连接复用、保守自动重连、端口转发、跳板和高级选项；本地 zsh/bash/fish shell integration 生成到 `~/Library/Application Support/MuseTerm/ShellIntegration`，远端 shell hook 仅在当前 SSH 会话内临时生效。版本号通过应用内 `AppVersion` 和 Xcode `MARKETING_VERSION` 保持一致，发布最低系统版本通过 Xcode `MACOSX_DEPLOYMENT_TARGET` 管理。

补充：CLI/MCP 工具桥在 `1.220.0-rc1` 已包含 `tab` / `ssh` / `shortcuts` / `shortcut` CLI 命令和 `create_tab` / `open_ssh_profile` / `list_shortcuts` / `play_shortcut` MCP 工具；这些写入类请求同样返回 response 元数据。回放录制捷径会拒绝受保护 echo-off 输入，也会拒绝用户关闭了 AI 回放的录制；要求验证本人的录制要等用户通过触控 ID 或登录密码后才回放。列表返回标题、ID、事件数、时长、是否包含受保护输入、是否要求本人验证、是否允许 AI 回放和当前是否可回放，不暴露录制的原始输入字节。

补充：SSH 运行时配置文件仍写入 `~/Library/Application Support/MuseTerm/SSH`，但 OpenSSH 连接复用 socket 的 `ControlPath` 使用 `/tmp/mtssh-<uid>/cm-%C` 短路径目录，并在写入前确保目录权限为 `0700`，避免 macOS Unix domain socket 路径长度限制导致连接反复断开；如果 Profile 高级选项里残留 MuseTerm 旧生成目录下的长 `ControlPath`，渲染运行时配置时会忽略该派生值并重新写入短路径，用户自定义的其它 `ControlPath` 不受影响。

补充：连续失败暂停重试字段完整包含决策可信度、决策锚定命令 ID、决策依据和决策刷新触发条件；建议动作的 `evidenceAnchors` 会在暂停决策已锚定最新失败命令块时输出 `retry_pause_decision_anchor_command_id`，便于外部工具解释排查动作与当前失败尝试的绑定关系。

补充：`museterm commands --query` 与 MCP `read_commands.query` 支持和 App 命令搜索一致的结构化 token，包括 `risk:`、`lifecycle:` / `state:`、`boundary:` 以及普通全文词组合；命令块读取响应会返回 `filteredCommandCount`、`commandQuery` 和 `commandQueryFilters`，让外部工具无需拉全量命令后再自行过滤，并能解释查询 token 被解析成哪些过滤器。

`latestFailedCommandID`、`latestFailedWorkingDirectory`、`recentFailureCommandID` 与 `recentFailureWorkingDirectory` 会在 Runbook、AI 当前过滤上下文和 CLI/MCP `commandDiagnostics` 中暴露最近失败命令与最近失败诊断对应的结构化命令块 ID 和工作目录；建议动作的 `evidenceAnchors` 也会包含 `latest_failed_command_id`、`recent_failure_command_id`、`recent_failure_working_directory` 与适用时的 `retry_pause_decision_anchor_command_id`，方便外部工具从诊断结果跳回原始 `commands` 数组中的命令块，并确认失败发生在哪个项目上下文，以及建议动作是否锚定当前暂停重试决策。

`repeatedFailureDiagnostic.commandIDs`、`uniqueCommands`、`uniqueWorkingDirectories`、`contextChanged`、`contextStability`、`contextChangeReasons`、`averageIntervalMilliseconds`、`latestIntervalMilliseconds`、`latestIntervalTrend`、`cadence`、`retryPauseRecommended`、`retryPauseSeverity`、`retryPauseDecision`、`retryPauseDecisionConfidence`、`retryPauseDecisionAnchorCommandID`、`retryPauseDecisionReasons`、`retryPauseDecisionRefreshTriggers`、`retryPauseCooldownMilliseconds`、`retryPauseUntil`、`retryPauseReasons`、`firstCommandID`、`latestCommandID`、`firstCommand`、`latestCommand`、`firstWorkingDirectory`、`latestWorkingDirectory`、`firstOutputTailLineNumber`、`firstOutputTailLineText`、`latestOutputTailLineNumber` 与 `latestOutputTailLineText` 会在 Runbook、AI 当前过滤上下文和 CLI/MCP `commandDiagnostics` 中暴露连续同类失败窗口的完整命令块 ID 列表、唯一命令、唯一工作目录、上下文变化标记、稳定性枚举、稳定变化原因 code、平均失败间隔、最近失败间隔、最近间隔趋势、失败节奏分类、暂停重试建议、强度、决策、决策可信度、决策锚定命令 ID、决策依据、决策刷新触发条件、冷却时间、最早重试时间与原因，以及窗口两端的结构化命令块 ID、命令文本、工作目录和输出证据行，方便外部工具判断重复失败期间是否已经换过命令或目录，并直接定位两端原始输出；`retryPauseReasons` 使用 `immediate_retry`、`accelerating_retry` 或 `stable_context` 解释为何建议先暂停重试，`retryPauseSeverity` 使用 `none`、`advisory` 或 `strong` 区分无提醒、轻提醒和强提醒，`retryPauseDecision` 使用 `none`、`inspect_before_retry` 或 `wait_before_retry` 描述外部工具应展示的下一步决策，`retryPauseDecisionConfidence` 使用 `none`、`medium` 或 `high` 标明暂停决策可信度，`retryPauseDecisionAnchorCommandID` 在存在暂停决策时指向该决策锚定的最新失败命令块 ID，`retryPauseDecisionReasons` 使用稳定 reason code 解释暂停决策来源，`retryPauseDecisionRefreshTriggers` 使用 `cooldown_elapsed`、`new_command_result` 和 `context_changed` 说明何时刷新暂停决策，`retryPauseCooldownMilliseconds` 使用毫秒值表达建议冷却时间，`retryPauseUntil` 使用最近失败时间加冷却时间得到建议最早重试时间，`latestIntervalTrend` 使用 `accelerating`、`steady` 或 `slowing` 描述最近重试节奏相对整段平均值的变化，`latestIntervalMilliseconds` 用于判断最近两次失败是否又短间隔重试，`cadence` 使用 `immediate_retry`、`rapid_retry` 或 `spaced_retry` 概括重复失败节奏，命令文本沿用敏感信息脱敏策略。

`latestFailedExitCode`、`latestFailedDurationMilliseconds`、`latestFailedCommandLifecycleState`、`latestFailedCommandRiskLevel`、`latestFailedCommandRiskReasons`、`latestFailedCommandStartSource`、`latestFailedCompletionSource`、`latestFailedCommandBoundaryConfidence` 与 `latestFailedCommandBoundaryReasons` 会在 Runbook、AI 当前过滤上下文和 CLI/MCP `commandDiagnostics` 中暴露最近失败命令的退出码、耗时、生命周期状态、风险等级、风险原因码、开始来源、完成来源、边界可信度与边界原因码；CLI/MCP JSON 使用数字、字符串数组、字符串或 `null`，方便外部工具直接判断失败类型、区分快速失败和慢失败，识别失败命令是否只读、会改状态、高危或未知，并识别命令边界来自 shell integration 还是用户输入推断、退出码来自 shell integration、进程退出兜底、用户中断还是覆盖结束，而不必重新解析命令块列表。

`resultRetentionPolicy` 会声明建议命令结果可完整保存、只能保存脱敏摘要，还是仅保留在本机会话；Runbook、AI 上下文和 CLI/MCP `commandDiagnostics.suggestedNextAction` 会同步暴露该字段，供外部工具在记录日志或建立索引前选择保留边界。

`resultRedactionHints` 会提示建议命令结果中应优先脱敏的内容类型，例如路径、用户、进程、监听地址、Git 分支和 upstream；Runbook、AI 上下文和 CLI/MCP `commandDiagnostics.suggestedNextAction` 会同步暴露该字段，供外部工具在摘要、分享或持久化前选择更准确的脱敏策略。

`resultRefreshTriggers` 会声明哪些上下文变化会让建议命令结果过期，例如进程、监听端口、工作目录、权限、PATH、文件系统或 Git 状态变化；Runbook、AI 上下文和 CLI/MCP `commandDiagnostics.suggestedNextAction` 会同步暴露该字段，供外部工具在重用旧诊断结果前判断是否需要重新取证。

`resultInterpretationHints` 会描述建议命令输出应如何解释，例如空端口列表表示本机无监听者、权限输出需要比较用户与权限位、Git dirty 状态需要用户决策；Runbook、AI 上下文和 CLI/MCP `commandDiagnostics.suggestedNextAction` 会同步暴露该字段，帮助外部工具少依赖自然语言猜测排查结果含义。

`resultDecisionHints` 会描述建议命令结果应触发的保守决策分支，例如端口 owner 需要用户决定、权限不匹配需要明确提权、缺失 PATH 条目可能需要激活环境或安装、Git dirty 状态需要先处理工作树；Runbook、AI 上下文和 CLI/MCP `commandDiagnostics.suggestedNextAction` 会同步暴露该字段，让外部工具在解析和解释输出后仍保持“只建议、不越权”的执行边界。

`resultCaveats` 会描述建议命令结果的适用局限，例如本机端口扫描只覆盖当前网络命名空间、PATH 只代表当前 shell、Git status 需要位于仓库内；Runbook、AI 上下文和 CLI/MCP `commandDiagnostics.suggestedNextAction` 会同步暴露该字段，帮助外部工具避免把只读检查结果过度推广到容器、远端、其他 shell 或后续已变化的上下文。

`resultParsingHints` 会描述建议命令输出应如何解析，例如按行文本、空白分隔列、PATH 列表、组合命令输出、目录列表、Git porcelain 状态或可选 Git 输出；Runbook、AI 上下文和 CLI/MCP `commandDiagnostics.suggestedNextAction` 会同步暴露该字段，帮助外部工具先稳定拆解输出，再应用解释、脱敏和复用策略。

`resultValidityScope` 会声明建议命令结果可在哪个范围内复用，例如当前终端会话、网络命名空间、工作目录、Shell 环境或 Git 仓库；Runbook、AI 上下文和 CLI/MCP `commandDiagnostics.suggestedNextAction` 会同步暴露该字段，帮助外部工具避免把本地、远端、目录或仓库上下文混用。

`resultFreshnessPolicy` 会声明建议命令结果是实时快照、上下文绑定，还是仅对当前失败尝试有效；Runbook、AI 上下文和 CLI/MCP `commandDiagnostics.suggestedNextAction` 会同步暴露该字段，帮助外部工具在复用历史诊断结果前判断是否必须重新取证。

`resultReuseKeyFields` 会声明复用建议命令结果前应比较的上下文字段，例如终端会话、工作目录、Shell 环境、Git 仓库、监听端口、权限元数据或失败指纹；Runbook、AI 上下文和 CLI/MCP `commandDiagnostics.suggestedNextAction` 会同步暴露该字段，帮助外部工具避免把不同目录、环境、仓库或失败场景的历史诊断结果混用。

`resultReusePolicy` 会声明历史建议命令结果应先刷新再用、仅在复用键匹配时可用，还是不能跨失败尝试复用；Runbook、AI 上下文和 CLI/MCP `commandDiagnostics.suggestedNextAction` 会同步暴露该字段，帮助外部工具在读取历史诊断结果时选择刷新、保守复用或重新取证。

`resultReuseValidationChecks` 会描述复用历史建议命令结果前应完成的机器可读检查，例如刷新动态快照、匹配工作目录、Shell 环境、用户身份、Git 状态或失败指纹；Runbook、AI 上下文和 CLI/MCP `commandDiagnostics.suggestedNextAction` 会同步暴露该字段，让外部工具在复用历史诊断前有明确的验证清单。

## 已知问题 / 待办

- [ ] 增加终端配色 palette 的完整 16/256 色映射。
- [ ] 增加标签重命名、手动选择新标签启动目录和自定义启动命令。
- [ ] 为远端 fish 与更复杂的 nested shell/tmux 场景增强 shell integration 准确性。
- [ ] 为 SSH profile 增加批量标签管理和更适合大量主机的分组折叠。
- [ ] 按 `docs/SSH_EXPERIENCE_PLAN.md` 继续推进诊断结果持久记录、连接成功后的转发入口和端口转发交互细节。
