# 移动端接入（mobile-lan 网关）关键决策

更新日期：2026-12-04。MuseTerm 版本：`1.266.0-rc1` / Build `405`。

## 范围与兼容性

- MuseTerm 负责设置界面、探测、网关子进程生命周期和协议客户端。后台会话与执行由 WillDeep Daemon 持有，不创建终端标签。
- 本次在已发布的 MuseTerm `1.265.0` / Build `404` 基础上增加移动端接入，保留录制捷径和终端重连改进。
- WillDeep CLI 与 Daemon 都需要支持 `mobile-lan` 和 `session.create_registered`，已发布的 WillDeep `0.175.0-rc1` 包含所需能力。手机也需要支持同网证书配对的 WillDeep Android，现有公开版本 `1.26.0-rc5` 尚不支持该接入方式。

## 生命周期决策

1. **默认关闭，永不自动启动。** 不持久化“已启用”状态；每次启动 MuseTerm 都从未启用开始。只有用户在设置中显式打开开关才会启动网关。
2. **探测带门禁。** 只在用户主动探测或开启时运行：
   - `willdeep --version`
   - `willdeep --help`（用于确认 CLI 是否提供 `mobile-lan` 子命令）
   - `willdeep daemon status`
   - 仅当 `daemon status` 为已运行时才读取 `daemon capabilities`

   选定 CLI 的 `--help` 必须列出 `mobile-lan`；运行中的 Daemon 必须声明 `session.create_registered`。仅升级 CLI 或仅运行新版 Daemon 都不视为兼容。
   不运行 `willdeep mobile-lan` 做探测：旧版 CLI 会把未知子命令当作模型提示词。探测不启动、停止或升级 Daemon。

   **Daemon 启动门禁（仅当 Daemon 已确认停止时）。** 用户在界面上明确点击“启动 WillDeep Daemon”后：
   - 只启动此前探测并核对过的同一个可信二进制：在拉起前重新解析用户选择路径并比对（卷号、inode、修改时间、大小）一致，才允许启动。
   - 再核对一次 `daemon status` 且仅在确认为 stopped 时启动；状态未知（解析失败/输出与预期不符）或已运行时不提供启动。
   - 用隔离环境运行 `daemon start`；不升级、不替换、不重启二进制。启动后立即重新探测一次确认状态。
   - 我方不自动替换、升级或重启任何已选可执行文件；`daemon start` 由 WillDeep 自身带锁保护。
3. **启动条件。** 探测结果为 ready 后，执行：
   ```
   willdeep mobile-lan --bind <私有IPv4:端口>
   ```
   - 地址必须由用户显式选择，且是本机 up、非 loopback 的 RFC 1918 私有 IPv4（10/8、172.16/12、192.168/16）。不自动猜测、不允许 127.0.0.1、公网地址或 IPv6。
   - 首版要求手机与所选私有 IPv4 地址的前三段相同（同一 `/24`）；仅连接同一个 Wi‑Fi 名称不一定满足条件。
   - 端口取 0–65535；0 表示网关自动分配。
   - 子进程只继承小型环境白名单（PATH、HOME、TMPDIR、WILLDEEP_* 等），不继承模型凭据；工作目录为用户主目录。
4. **停止顺序。** 先写 `action=stop`，再关闭 stdin 触发 EOF；3 秒未退出则 SIGTERM。App 退出时同步关闭 stdin 并终止子进程。
5. **配对失效。** 网关退出、用户关闭开关或 App 退出都会使全部临时配对失效；MuseTerm 同时清空内存中的二维码、配对凭据、会话与设备列表。

## 管理协议

stdout 首行必须是：

```json
{"type":"ready","base_url":"https://<ip>:<port>"}
```

之后 stdin/stdout 使用 NDJSON，一行一个对象：

- 请求：`{id, action, ...}`
- 成功：`{id, ok: true, data: {...}}`
- 失败：`{id, ok: false, error: "<稳定错误码>"}`

已实现动作：

| action | 参数 | 返回 |
|---|---|---|
| `workspaces` | — | `{workspaces:[{id,name}]}` |
| `sessions` | — | `{sessions:[{id,title}]}` |
| `devices` | — | `{devices:[...]}`（见「设备模型」） |
| `pair` | — | 配对 JSON（见下） |
| `create` | `workspace_id` | `{session_id:<新会话>}` |
| `grant` | `device_id`, `session_id`, `send` | 添加/更新单个会话授权（不替换其他会话） |
| `grant_create` | `device_id`, `workspace_id` | 给设备授予在指定工作区新建会话的权限 |
| `revoke_create` | `device_id` | 收回设备的“新建”权限（不删除其已有会话或聊天权限） |
| `unshare` | `device_id`, `session_id` | 撤掉一条会话授权；省略 `session_id` 时撤掉全部 |
| `revoke` | `device_id` | 撤销设备 |
| `stop` | — | 停止网关 |

**设备模型。** `devices` 兼容旧的 `{id,name,session_id,can_send}`，新增：
`grants:[{session_id, can_send}]`（每台设备多个会话授权，逐个设置）与 `create_workspace_id`
（该设备被允许在哪个工作区新建会话，缺省为空字符串表示不可新建）。本机路径不会下发给手机。

客户端约束：

- 每个请求生成 UUID `id`，后台响应严格按 `id` 匹配；乱序响应不会串到其他请求。未匹配的响应被忽略，未回复的请求 10 秒超时。
- 只向界面暴露稳定错误码；远程错误码原样透传，未知细节不显示。
- 网关 stderr 只排空、不记录、不展示，避免配对材料或正文进入日志。

## 配对与证书

`pair` 返回的 `data` 就是二维码内容，字段固定为：

```json
{
  "base_url": "https://<ip>:<port>",
  "pairing_token": "...",
  "protocol_version": "mobile-gateway.v1",
  "desktop_name": "MuseTerm",
  "expires_at": "<ISO8601>",
  "certificate_der": "<base64 DER>"
}
```

- QR 使用低纠错等级直接编码紧凑 JSON，手机扫码后只信任其中的 `certificate_der`。
- 不关闭 hostname 校验，不提供“忽略证书错误”选项；HTTPS 证书必须带 IP SAN。
- `pairing_token`、`certificate_der` 只存在内存和二维码中，不写偏好、不写文件、不打印；界面只显示有效期，不显示原始凭据。

## 授权模型

- 设备通过扫码配对后出现在“已配对设备”列表。
- **会话授权按“设备 + 单个会话”发放，逐台逐会话独立。** 开启“允许发送”才授予该设备向该会话发送文本的能力，且仅限该会话；其他会话不受影响，可独立授予。
- **新建权限独立授予。** 每台设备只能由 Mac 选定一个工作区后授予“新建会话”权限，之后可用同一工作区更新该权限，或整体收回；收回不影响其已有的会话或聊天权限。
- 手机 `session.create`（手机侧执行，MuseTerm 只负责授权与创建）：
  - 只能携带 UUID `id` 与 `payload={}`，不能带 `session_id`、`workspaces`、`config` 等字段。
  - 成功 ack：`{type:'session.create', status:'accepted', request_id:<原id>, session_id:<新会话>}`，随后附带新会话快照；新会话默认不可发送，需 Mac 逐条授权。
  - ACK 丢失仅查询 `request.status {id:<新UUID>, payload:{request_id:<原id>, operation:'session.create'}}`，响应为 `{request_id, operation:'session.create', status:'accepted'|'rejected'|'unknown', session_id:<若获权的新会话>}`。同一设备同一请求不会重复创建。
  - 状态快照 `state.snapshot` 携带 `can_create`（仅表示是否可新建）、`can_send`（当前选中会话的单独发送权）、`sessions`（仅获权会话）与 `active_session_id`；每个 WS 对已授权会话独立 `session.select`；未共享的空快照仍能看到 `can_create`。
- 手机 `message.send` 约束（网关与手机侧执行，MuseTerm 只负责授权）：
  - 必须带 UUID `id`、显式 `session_id`，payload 仅 `{text: 原文}`。
  - 只能发文本；不能 `queue.update`、改配置、附件、停止任务、审批或创建会话。
  - 成功 ack 为 `{type:"message.send", request_id:<原ID>, turn_id, status:"accepted"}`。
  - 结果不明时保留草稿和持久 ID，只查询 `request.status`，返回 `type=request.status` 与 `status: accepted|unknown|rejected`；自动重连绝不重送副作用。
  - 未识别的审批回到 Mac，不自动批准。
- 界面提供“停止共享”（`unshare`）和“撤销”（`revoke`）；撤销前二次确认。

## 状态快照与事件

网关负责 `state.snapshot` 的 `museterm_lan:true`、`can_create`、`can_send`（当前选中会话单独发送权）、仅包含该设备获权会话（未授权为空快照，但仍能显示 `can_create`），并在语义历史与状态快照变化时推送。本版本不承诺 token 游标流；MuseTerm 只刷新工作区、会话、设备和配对信息。

## 安全与日志

- 不记录 `pairing_token`、证书 DER、消息正文、设备 token、`workspace_id` 的机密内容或完整 HTTP/WS 请求。
- 错误信息只包含稳定码与本地化说明。
- 网关子进程不接收 GUI 环境中的模型密钥；stderr 丢弃。
- Daemon 启动仅使用持久化到内存、经探测核对过的同一二进制，绝不下发或发送本机路径；启动前再次确认其仍为已确认停止状态。不接入用户真实 Daemon/模型/设备。
- 用户可见警示：只在可信局域网使用，用完后关闭开关。

## 本地化

新增界面文案全部走 `Localizable.strings`，提供 `en` 与 `zh-Hans`。技术命令（`brew install …`、`willdeep daemon start`）作为可复制的命令展示，不当作产品文案翻译。

## 验证范围

- 隔离 DerivedData 构建通过；新增单测覆盖私有 IPv4 校验、接口过滤、启动参数校验、请求编码、ready 行、乱序 ID 匹配、稳定错误码、超时、工作区/会话/设备（含重复会话授权与新建权限）解码、配对校验、二维码生成、配对信息脱敏、探测解析与 Daemon 启动门禁、manager 启用门禁。
- 探测只读访问了本机已运行 Daemon 的 `status` 与 `capabilities`，没有启动、停止或升级 Daemon，没有触碰真实手机账号。
- 本机 `willdeep 0.170.0-rc1` 尚不含 `mobile-lan` 子命令，因此未做真实网关端到端联调，也未安装或启动正式 App。Rust 网关与手机端联调由主会话在独立仓库继续验收。
