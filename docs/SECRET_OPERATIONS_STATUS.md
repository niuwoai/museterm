# 受控密钥操作：阶段 3 状态

目标契约：[MCP 传输与密钥操作](MCP_TRANSPORT_AND_SECRET_OPERATIONS_DESIGN.md) §6/§7。测试只用合成密钥与假命令目标，不连接真实 Kubernetes，不读取真实凭据，不触发 Touch ID 硬件验收。

## secret_use

- 模板注册 `TerminalSecretOperationRegistry`：仅本机文件 `Tools/secret-operation-templates.json`，严格校验绝对可执行路径、固定参数、白名单参数类型/长度、声明的 binding slot、超时和可选输出投影字段；MCP 没有注册或修改入口。
- Agent 只提交 `tab`、模板 UUID、非秘密参数和 `muse-secret-ref:<uuid>` 绑定；值不能出现在参数、argv、录制、回放、剪贴板、请求文件、日志或回执。
- `TerminalSecretUseCoordinator` 在读取前向本机用户显示不含密钥的目标与操作确认，绑定 tab UUID／generation／control epoch／模板版本／策略版本／参数与引用指纹；读取前、审批后、发送前重新解析 token 与目标，过期、撤销、策略或目标变化立即中止。
- 执行经 runtime 新增的 `protectedOperation`：固定最小环境、无 shell、明文只写子进程 stdin；模板参数不包含密钥。默认只返回固定状态；模板声明投影字段时，runtime 只从 stdout JSON 提取声明字段，原始 stdout/stderr 永不返回。
- App 侧再次只保留声明字段；审计只写操作 ID、模板、tab、generation、状态和引用 UUID，不写值。

## secret_capture_kubernetes

- 校验 token `secret.capture`、tab 目标、context/namespace/Secret/key/目标名，只接受单字段请求，不批量、不列出。
- **当前实现 fail-closed**：返回固定 `protected_channel_unavailable`。原因是现有 runtime 为新子进程提供最小环境，无法证明与已登录 tab 的 Kubernetes 身份／上下文绑定；用本机 kubeconfig 或 shell 输出读取会违反契约。未写入密钥库、未产生半条目。
- 待实现：由已登录 tab 的受控通道提供单个字段；落库成功后才返回 `stored` 与引用。替换需显式目标引用、预期修订和独立确认；二进制/超限值拒绝。

## 验证

- 最终联合回归：**147/147 通过，0 失败／0 跳过**，结果包 `.derivedData/Logs/Test/Test-museterm-2026.12.08_17-11-21-+0800.xcresult`。覆盖阶段一至三：principal、执行上下文、HTTP、租约、密钥查看/复制、模板与捕获拒绝、agy。
- `TerminalSecretOperationTests` 首轮 60/61，唯一失败：
  `XCTAssertEqual failed: failure(invalidParameters) != failure(protectedChannelUnavailable)`。
  真实原因是捕获请求把 `destinationName`（显示名，可含空格）误用了“无空白标识符”校验，在进入 fail-closed 通道前就被拒绝；不是断言凑绿。已把显示名校验与 namespace/Secret/key 标识符校验分开（仍拒绝控制字符、换行和疑似凭据），单类复跑全部通过。该用例首轮耗时 4.3s 属于测试宿主启动开销，路径中没有主线程等待、超时或 Touch ID。
- `scripts/verify_runtime_secret_operation.rb`：**7/7 通过**（status-only 不泄露、投影只返回声明字段、过期策略拒绝、相对路径拒绝、超时终止、明文不在 arguments）。
- `scripts/verify_runtime_execution_context.rb`：**11/11 通过**，阶段一回归未受影响。


## 未验证与限制

- 未连接真实 Kubernetes、数据库或远端主机；模板执行器是受信的本地程序，不能隔离恶意模板自身把密钥外传。
- runtime 单次操作在守护进程内同步等待，最长受模板超时限制；模板应保持短小。
- 真实 Touch ID 与签名发行 App 的密钥添加/查看/复制已在 1.272.0-rc4 真机走通；`secret_use` 的真机审批、第三方 MCP 客户端仍未验证。
- 捕获通道尚未实现，明确 fail-closed；不发布、不安装、不重启、不推送。
