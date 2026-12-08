# MuseTerm 密钥管理：明文边界与读写契约

版本：v1.272.0-rc2。当前范围是共同层：本机存储、原生管理、生成请求和读写脱敏。`read_museterm`、`write_museterm` 指模型读写边界，不是两个工具名。

## 密钥、引用与管理

- 自动生成值的格式为 `sk-museterm-` 加 32 字节系统随机数的无填充 Base64URL 编码。前缀便于识别，不增加熵。导入的第三方凭据保留原格式；不要把原值写进名称、命令或聊天。
- 主 App 使用私有的 `~/Library/Application Support/MuseTerm/Secrets/`，目录权限 `0700`，库文件权限 `0600`。密钥条目、完整快捷录制快照及两者引用共用 CryptoKit AES-256-GCM 库和同一 `vault.json`；`vault.json` 保存版本、加密密钥校验摘要、名称、UUID、录制引用和逐条加密的值，密文绑定对应 UUID；随机加密密钥存放于 `vault.key`。库校验文件属主、权限及额外 ACL 授权，采用原子替换、目录同步和实例间文件锁。录制提交、绑定、解绑和密钥删除均在完整快照与同一锁内检查引用，避免悬空引用。密钥丢失或不匹配时停止写入，不会自动重建或清空已有库。未完整提交的首次初始化可能只留下随机密钥文件，不含密钥条目；下次初始化沿用此文件。
- 列表只显示名称和引用，无需触控 ID。设置页完成某条目的首次查看／复制认证后，仅该条目的这两类操作可在固定 60 秒内复用应用内授权，后续读取不延长截止时间；原生选区复制也检查同一截止时间，到期拒绝复制并遮挡。缓存只保存条目 UUID 与单调时钟截止时间，不保存明文、LAContext 或已消费许可。换条目、创建、修改、轮换、删除、工具生成与通用读取始终重新验证，不复用设备解锁证据，不回退到登录密码。失活、睡眠、会话切换、页面退出、库变更、失败或取消撤销复用；在途读取用失效代数防止旧认证回调重建窗口。触控请求最多等待 30 秒，每次存储访问仍使用新的单次操作许可，复用读取的许可不越过剩余窗口。**触控 ID 不参与文件解密**：同一 macOS 账号下可访问两个文件的程序，以及同时持有两份文件的备份持有者，都可以解密。不要把密钥库同步、分享或提交到 Git；备份时将两个文件结对保存，并保护备份。插件沙箱禁止访问该目录，运行时后台、CLI 和 MCP 不直接读取库。
- v1.269.0-rc2 的钥匙串条目保留原处，不会出现在新版列表；新版不读取、迁移或删除旧库。已知原值可通过「添加密钥 › 输入值」重新录入（会分配新引用）。只保存在旧库的值，需用保留旧钥匙串权限的兼容版本读取，或在原服务生成替代值。AI Provider 凭据、工具配对的钥匙串兼容路径不在此次变更范围；旧版录制仅存于 `com.museterm.credentials` 的受保护值会在首次导入时读取一次，之后只从私有文件库读取。
- 旧录制值缺失或密文不可解时，仍导入其余值及全部可解析录制；缺失步骤保留旧别名，并在快照内显式登记为未解析旧引用；任意新增或被篡改的缺失别名仍会被拒绝，最后一个缺失步骤被修复或删除后撤销该登记。修复别名时在同一事务内转换所有录制引用，保证引用统计与拒删保护立即生效。原生回放到该步骤即失败停止，不跳过后继续输入；在录制 JSON 编辑器内可为该步骤输入新值、绑定已有密钥或解除绑定删除步骤。旧 `shortcuts.json` 整体损坏、权限不安全、并发变更仍拒绝导入。
- 停止录制落盘失败时，原始步骤只保留在当前窗口的未保存草稿中，侧栏显示数量、标题和“重试保存录制”按钮。草稿不会进入已保存列表、导出或工具快照；后续保存不清掉其他草稿。退出后无法找回，须先完成重试保存。
- 在「设置 › 自动化 › 密钥」管理。查看最多 15 秒，退出页面或失去焦点即尝试遮挡。明文采用只读可选择的原生文本视图；复制按钮、Command-C、右键复制和文本系统剪贴板导出统一走仅本设备、ConcealedType 与 TransientType 的纯文本写入。Services、拖出选区及其他剪贴板导出不提供明文。15 秒后仅清除仍由 MuseTerm 写入的那份内容，旧计时器不能清除新复制或用户后来写入的内容；拆除视图清空文本、选区和复制回调。系统剪贴板不是访问控制机制，无法撤回已被读取或粘贴的内容。进程异常退出时定时清理也可能无法执行。
- 引用是类似 `muse-secret-ref:<uuid>` 的定位符，不是凭据。没有任何 CLI/MCP 工具可以将引用兑换成明文。Git 不按文件内容忽略密钥；`sk-` 不保证被 GitHub 识别。支持自定义扫描的仓库可额外为 MuseTerm 格式配置规则与推送保护，不用真实凭据测试扫描。

## 写入：只允许生成请求，不向普通终端注入密钥

1. 已配对、且获准写入的工具可调用 MCP `secret_generate`（只传 `name`），或者 CLI `museterm secret generate NAME`。MuseTerm 收到请求后使用 Touch ID 确认，成功时只回复 `status` 和 `reference`。不接受 `value` 字段，也没有读取、复制或修改明文的模型接口。请求超时或取消后不得自动重试。
2. 通用工具的文本、可解码的输入字节和结构化内容在写入 CLI 请求文件之前检查；App 收到请求后重新检查，普通 PTY 入口再做检查。检测到明文时拒绝请求，不将替换后的命令继续执行，不回显原值。文件权限不是同一 macOS 用户内的进程隔离；已被用户或调用方写入其他位置的数据不归 MuseTerm 控制。
3. 首版无 `secret_use`，不会把引用自动展开到普通 PTY、命令参数、环境变量、通用剪贴板或工作区文件。未来若接入固定受信目标或专用交互，必须使用单独受控的投递通道，并避免把接收端原始输出交还给模型。关闭回显不构成隔离。

## 读取：先脱敏，再截断与落盘

- 工具快照在落盘之前投影成脱敏内容，屏幕和历史在交给工具层前处理；命令输出在派生尾部与摘要前过滤 MuseTerm 格式。CLI/MCP 读取旧快照或构建回执时二次过滤。AppleScript 的查询与执行结果，以及 App 对模型发出的提示词，有各自的强制过滤入口，不依赖界面上的可选脱敏偏好。
- 本机识别固定的 MuseTerm 格式、常见的凭据格式和部分折行场景。已经缺失上下文的旧截断数据、任意编码、主动拆分和未知密钥只能尽力防护。**模型不接触受管明文，靠的是共同层根本不把它投递进普通终端，而不是靠正则识别所有变体。** 原始 PTY 回放、用户自行粘贴、同用户任意程序及系统屏幕采集不属于这个工具桥的保密边界。把任意终端命令的执行权限交给代理，也会让代理获得同一账户的文件访问能力；工具桥的引用和脱敏规则不能代替文件隔离。

## 构建和验收

- 发布构建必须使用 `museterm/SecretsVault.entitlements`（`com.apple.application-identifier = $(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER)`）并嵌入包含该 App ID 与 keychain-access-groups 的 Developer ID 描述文件。缺少此权限时 `MuseTermSecretVault.signedAccessGroup` 为 nil，密钥查看、复制、`secret_use` 与生成会返回 `errSecMissingEntitlement(-34018)`；已安装的 1.271.0 同样缺少该权限，属于既有发布配置缺口。文件库不需要 Data Protection Keychain 的专用 entitlement 或描述文件。正常发行签名、公证和触控 ID 的系统要求不变。
- 自动化测试仅使用合成值和隔离临时目录，覆盖文件权限、重启读回、重命名及轮换、损坏或缺加密密钥时保留数据、提交前取消不落盘和插件访问拒绝。[Ruby 契约测试](../scripts/test/museterm_secret_bridge_test.rb)覆盖生成、取消、回执及读写边界。
- 发行验收仍需在签名 App 的真实 macOS 登录会话中验证触控 ID、文件库存取、授权取消、前后台切换和剪贴板清理。旧钥匙串实现的验证不能代替这项验收。

## 接入点

- [`MuseTermSecretVault.swift`](../museterm/MuseTermSecretVault.swift)：系统随机数、逐次 Touch ID 写授权与同条目设置读取窗口。
- [`MuseTermSecretTextView.swift`](../museterm/MuseTermSecretTextView.swift)、[`MuseTermSecretClipboard.swift`](../museterm/MuseTermSecretClipboard.swift)：受控选区复制与剪贴板所有权清理。
- [`MuseTermLocalSecretStore.swift`](../museterm/MuseTermLocalSecretStore.swift)：文件权限、独立加密密钥、原子写入与错误恢复。
- [`TerminalSecretBoundary.swift`](../museterm/TerminalSecretBoundary.swift)：Swift 侧的读写边界。
- [`TerminalSecretCLI.swift`](../museterm/TerminalSecretCLI.swift)：生成接口与 CLI/MCP 兜底过滤。
- [`TerminalToolBridge.swift`](../museterm/TerminalToolBridge.swift)：工具快照、App 请求校验和生成回执。
