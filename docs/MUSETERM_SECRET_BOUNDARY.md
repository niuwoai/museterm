# MuseTerm 密钥管理：明文边界与读写契约

版本：v1.266.0-rc2。当前范围是共同层：本机存储、原生管理、生成请求和读写脱敏。`read_museterm`、`write_museterm` 指模型读写边界，不是两个工具名。

## 密钥、引用与管理

- 自动生成值的格式为 `sk-museterm-` 加 32 字节系统随机数的无填充 Base64URL 编码。前缀便于识别，不增加熵。导入的第三方凭据保留原格式；不要把原值写进名称、命令或聊天。
- 独立的 macOS Data Protection Keychain 服务只供主 App 使用，禁止同步，使用 `WhenUnlockedThisDeviceOnly` 和 `biometryCurrentSet`。运行时后台、CLI 和 MCP 本身不读这个钥匙串服务。仅同一密钥的原生「查看／复制」可复用那次应用内 Touch ID 的同一个 LAContext，绝对期限为认证成功后 60 秒，不随读取续期，退出设置页即失效。添加、修改、轮换、删除和工具生成请求各自重新认证并清掉旧读取会话，不复用设备解锁，也不回退到登录密码。触控请求最多等待 30 秒。
- 在「设置 › 自动化 › 密钥」管理。查看最多 15 秒，退出页面或失去焦点即尝试遮挡；复制按钮、明文拖选后的 ⌘C／复制菜单均使用受控的仅本设备剪贴板，附带 Concealed/Transient 标记；15 秒后仅清除仍由 MuseTerm 写入的那份内容。明文选择的拖出／Services 导出关闭，避免绕开复制保护。系统剪贴板不是访问控制机制，无法撤回已被读取或粘贴的内容。进程异常退出时定时清理也可能无法执行。
- 引用是类似 `muse-secret-ref:<uuid>` 的定位符，不是凭据。没有任何 CLI/MCP 工具可以将引用兑换成明文。Git 不按文件内容忽略密钥；`sk-` 不保证被 GitHub 识别。支持自定义扫描的仓库可额外为 MuseTerm 格式配置规则与推送保护，不用真实凭据测试扫描。

## 写入：只允许生成请求，不向普通终端注入密钥

1. 已配对、且获准写入的工具可调用 MCP `secret_generate`（只传 `name`），或者 CLI `museterm secret generate NAME`。MuseTerm 收到请求后使用 Touch ID 确认，成功时只回复 `status` 和 `reference`。不接受 `value` 字段，也没有读取、复制或修改明文的模型接口。请求超时或取消后不得自动重试。
2. 通用工具的文本、可解码的输入字节和结构化内容在写入 CLI 请求文件之前检查；App 收到请求后重新检查，普通 PTY 入口再做检查。检测到明文时拒绝请求，不将替换后的命令继续执行，不回显原值。文件权限不是同一 macOS 用户内的进程隔离；已被用户或调用方写入其他位置的数据不归 MuseTerm 控制。
3. 首版无 `secret_use`，不会把引用自动展开到普通 PTY、命令参数、环境变量、通用剪贴板或工作区文件。未来若接入固定受信目标或专用交互，必须使用单独受控的投递通道，并避免把接收端原始输出交还给模型。关闭回显不构成隔离。

## 读取：先脱敏，再截断与落盘

- 工具快照在落盘之前投影成脱敏内容，屏幕和历史在交给工具层前处理；命令输出在派生尾部与摘要前过滤 MuseTerm 格式。CLI/MCP 读取旧快照或构建回执时二次过滤。AppleScript 的查询与执行结果，以及 App 对模型发出的提示词，有各自的强制过滤入口，不依赖界面上的可选脱敏偏好。
- 本机识别固定的 MuseTerm 格式、常见的凭据格式和部分折行场景。已经缺失上下文的旧截断数据、任意编码、主动拆分和未知密钥只能尽力防护。**模型不接触受管明文，靠的是共同层根本不把它投递进普通终端，而不是靠正则识别所有变体。** 原始 PTY 回放、用户自行粘贴、同用户任意程序及系统屏幕采集不属于这个工具桥的保密边界。

## 构建和验收

- 发行签名必须给主 App 保留由其 provisioning profile 授权的 `com.apple.application-identifier`，见 [Apple TN3137](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)。仅有开发者签名和 entitlement、但未嵌入匹配的描述文件的本地构建，已实测返回 `errSecMissingEntitlement`（`-34018`）。不把访问权赋予 CLI 或后台，也不降级到传统钥匙串或文件。签名、硬件或指纹状态不可用时拒绝敏感操作。指纹集合变化可能使原条目失效，需由用户重新导入或生成。
- 本机开发构建可显式启用 `PROVISIONING_PROFILE_REQUIRED=YES`，避免得到有签名但未嵌入描述文件的应用。2026-12-07 已验证 Xcode 自动配置后的 Debug 产物签名完整、描述文件覆盖应用标识，且 `testSignedAppCanQueryAnEmptyIsolatedKeychainService` 执行通过、未跳过。该检查只查询独立的空服务，不验证 Touch ID 或实际密钥读写。
- 2026-12-07 在真实 macOS 登录会话中，用独立开发签名的 QA 应用和单独的钥匙串访问组复用生产 `MuseTermSecretVault`。通过三次 Touch ID 分别写入、读取并删除一个合成值，读回内容与写入一致，删除后访问组为空；未输出明文，未读写正式 MuseTerm 的密钥库。这不是发行包或管理界面的验收。
- 自动化测试只用合成值和临时请求目录。[Ruby 契约测试](../scripts/test/museterm_secret_bridge_test.rb)覆盖生成、取消、回执及读写边界；带发行签名的 App 仍需在真实 macOS 登录会话中验证 Touch ID、钥匙串读写、授权取消、前后台切换和剪贴板清理；未经过这项验证不得视为已通过发行验收。

## 接入点

- [`MuseTermSecretVault.swift`](../museterm/MuseTermSecretVault.swift)：系统随机数、钥匙串、Touch ID 授权。
- [`TerminalSecretBoundary.swift`](../museterm/TerminalSecretBoundary.swift)：Swift 侧的读写边界。
- [`TerminalSecretCLI.swift`](../museterm/TerminalSecretCLI.swift)：生成接口与 CLI/MCP 兜底过滤。
- [`TerminalToolBridge.swift`](../museterm/TerminalToolBridge.swift)：工具快照、App 请求校验和生成回执。
