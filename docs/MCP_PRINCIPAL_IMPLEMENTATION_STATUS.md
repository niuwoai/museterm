# MCP principal、传输与执行上下文：阶段 1–2 状态

目标契约：[MCP 传输与密钥操作](MCP_TRANSPORT_AND_SECRET_OPERATIONS_DESIGN.md)。现有租约与密钥交互修复保持；阶段 3（受控密钥使用／K8s 捕获）未开始。本文不代表已发布或已完成真机验收。

## 阶段 1：principal、token 与终端执行上下文

- `TerminalMCPPrincipal.swift`：分离旧 Keychain 配对与独立 token。token 记录 UUID、有效期、撤销、传输、工具权限、录制 UUID 策略、目标上下文策略与策略版本；持久层只保存 256 位 bearer 的 SHA-256 摘要，原子私有写入，限额并有损坏校验。
- `TerminalToolBridge.swift`：旧配对保持既有行为；独立 token 认证失败不回退旧配对。scoped 路由在执行入口按动作、录制 UUID 和 runtime 权威上下文判定，未接线动作默认拒绝。
- 上下文来源：录制 `assignedSafetyContexts` 与按实际 SSH 配置目标匹配的 hook 规则合并；规则只做字面 host／port／user 匹配（大小写、末尾点、IPv6 规范化），ProxyJump／额外配置选项使链路保持 unknown，不读取标题或提示文本。
- 权威状态：runtime 的 `RuntimeExecutionSecurity` 持久保存标签；每次写入前重载 token 策略。`input` 排队时校验身份，`flushInput` 前再查；冲突即释放租约并清空真实待写队列。`refresh` 每 250ms 复查，撤销旧租约。
- 先标记后执行：录制播放／SSH 启动命令前持久化标签，失败则不执行；App 播放固定目标 UUID，审批后与每步发送前重验，长步骤每 60 秒续租。
- 未知与换代：缺失／损坏／未匹配状态为 unknown，受限 token 一律拒绝；重连继承标签并降为 unknown；普通录制、取消、未验证的 ssh／tmux 输入不能清标；仅本机 `classifyLocally`（绑定 generation／revision／authority）可清除，没有 MCP 清除入口。
- stdio：生成的 `museterm mcp` 支持 `MUSETERM_MCP_TOKEN`。设置后 `clientID` 留空、按 bearer 摘要解析 token principal，不读取或回退 Keychain；无效／过期／撤销 bearer 不会降级为旧配对。
- 管理界面：`MCPAccessSettings`＋编辑器，一次性原值、有限期限、工具权限、录制 UUID allow/deny、上下文 deny 与精确 SSH 规则编辑。

## 阶段 2：Streamable HTTP

- `MCPHTTPProtocol.swift` / `MCPStreamableHTTPServer.swift`：`POST /mcp` 单 JSON-RPC；JSON 或单事件 `text/event-stream`（最终结果）；通知 202；`GET` 405（`Allow: POST, DELETE`）；`DELETE` 结束会话；`Last-Event-ID` 明确 400，不冒充恢复。
- `initialize` 协商 `2025-11-25`；后续请求校验 `MCP-Protocol-Version`；`MCP-Session-Id` 绑定 principal，每个请求重新认证并比较策略版本／有效期限。
- 严格 Host／Origin、头体上限、连接与并发配额；只绑定 `127.0.0.1`；不记录请求头、body 或 token。
- 取消按 `principal + session + request ID` 隔离；重复 ID 拒绝且不重执行；后台 250ms 清理过期／idle 会话并取消任务；`stop` 取消清理与挂起任务；晚到成功回执再次认证后才返回。
- App 入口 `MCPHTTPManager`：默认关闭，启动时按保存选择恢复；设置页控制开关与端口（默认 8765）；Bearer 只在内存认证，转发工具桥时仅带 token UUID。策略变更／撤销会立即取消挂起 HTTP 会话。

## agy 检测

- `TerminalAgentKind` 新增 `agy`；按真实 basename 与绝对路径识别，`launchedKind` 继续排除 echo／help／version／管道／分号／ssh 嵌套。
- 使用 Antigravity 官方品牌字形（取自本机安装的 Antigravity 资源）作为 `AgentBrandAgy`；CLI `bind_agent` schema 与移动端 MCP bind 白名单同步，避免运行时 Codable 失败。
- 未添加 working／idle 屏幕规则；未知屏幕保持 unknown；观察型 CLI 离开前台即清除徽标。未运行 `agy` 交互或付费请求。

## 验证

- 最终代码联合回归：**138/138 通过，0 失败，0 跳过**。结果包 `.derivedData/Logs/Test/Test-museterm-2026.12.08_16-54-01-+0800.xcresult`。
- 其中 `MCPHTTPTests` 10 项（真实 loopback HTTP、合成 token），`TerminalExecutionSafetyTests`／`TerminalMCPPrincipalTests` 15 项，租约、密钥、录制、Agent、旧 CLI 兼容及其余既有测试。
- 真实 runtime 合成回归：**11/11 通过**（`scripts/verify_runtime_execution_context.rb`），含生产标记、重连保留、受限租约拒绝、标记后真实待写字节清空、迟到输入拒绝、安全释放与审计文件。
- 追加 stdio 环境 bearer 断言后，`TerminalMCPPrincipalTests` 单类复跑 **5/5 通过**。
- 过程记录：HTTP 组件首轮 6/7 因测试给 GET／DELETE 携带 body 失败，修正测试后 7/7；SSE／后台清理加入后 10/10。runtime 首轮因 SSH 证据缺省字段解码失败断开，修正 Codable 后 9/9，补队列撤销后 11/11。App 首次集成编译因 Combine import、局部 `respond` 作用域、读取接口名与 `workspace` 可选绑定失败，逐项修正后构建成功。保留这些首次失败，不宣称一次通过。

## 尚未完成或未验证

- 真实 SSH 登录、真机 Touch ID、签名发行 App 交互、真实 MCP 客户端互通均未验证。
- HTTP 未实现持续 SSE 心跳／进度、GET 事件流、恢复重放、OAuth、TLS、局域网绑定或浏览器 CORS。
- 无 runtime 的本地标签对 scoped token 默认拒绝；录制编辑（`save_shortcut`）与 `secret_generate` 未向 scoped token 开放。
- 阶段 3 的 `secret_use`、`secret_capture_kubernetes` 未开始；不发布、不安装、不推送。
