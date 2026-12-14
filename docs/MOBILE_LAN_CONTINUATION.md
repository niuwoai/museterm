# 移动端接入（mobile-lan 网关）关键决策

更新日期：2026-12-05。MuseTerm 版本：`1.268.0-rc4` / Build `412`。

## 范围与兼容性

- MuseTerm 负责设置界面、探测、网关子进程生命周期和协议客户端。后台会话与执行由 WillDeep Daemon 持有，不创建终端标签。
- 本次在已发布的 MuseTerm `1.265.0` / Build `404` 基础上增加移动端接入，保留录制捷径和终端重连改进。
- WillDeep CLI 与 Daemon 都需要支持所选网关模式；局域网需要 `mobile-lan`，公网需要 `mobile-control`。公网模式使用独立私有运行时，不连接普通 Daemon；局域网仍要求 Daemon 声明 `session.create_registered`。手机也需要支持对应配对码的 WillDeep Android：局域网同网证书配对与公网 `MTR1:` 的具体版本由手机端并行工作确认。
- 公网扫码进入这台 Mac 的 MuseTerm 专属空间：首次认领由宿主幂等准备一条空白对话，可继续新建；该空间不出现在普通 WillDeep 项目或会话列表，也不复用普通 Daemon 的会话、项目或工具。专属空间只暴露 `list_tabs`、`get_agent_state`、`bind_agent` 三个本机工具，本版不开放终端输入，也不会更改普通本机工具的输入授权。

## 生命周期决策

1. **默认关闭；开启后恢复用户意愿。** 用户首次在设置中开启后，意愿持久化为 `mobileLAN.accessRequested`；之后 App 启动会先探测再恢复网关，不依赖打开设置页，从未开启的用户不会自动启动。默认连接方式为“通过互联网”。关闭开关会停止网关、清除授权代次并撤销本次本机工具身份，重新开启不会恢复旧设备授权。选择连接方式只改变下一次启动的模式，不会自行启动网关；局域网接口、端口和 WillDeep 路径覆盖位于「高级设置」，自动探测会跳过不支持当前网关的旧 WillDeep。
2. **探测带门禁。** 只在用户主动探测或开启时运行：
   - `willdeep --version`
   - `willdeep --help`（用于确认 CLI 是否提供当前模式所需的子命令）
   - `willdeep daemon status`
   - 仅当 `daemon status` 为已运行时才读取 `daemon capabilities`

   选定 CLI 的 `--help` 必须列出当前模式对应的子命令（`mobile-lan` 或 `mobile-control`）。局域网模式还要求运行中的 Daemon 声明 `session.create_registered`；公网模式使用隔离的私有运行时，不读取普通 Daemon 状态。不运行网关子命令做探测：旧版 CLI 会把未知子命令当作模型提示词。探测不启动、停止或升级普通 Daemon。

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
4. **停止顺序。** 先写 `action=stop`，再关闭 stdin 触发 EOF。3 秒未退出则发 SIGTERM，再等 3 秒仍未退出则向同一个子进程发 SIGKILL。启动失败时关闭通道并立即发 SIGTERM，必要时同样升级到 SIGKILL。回收该子进程后可重新启动。App 退出时同步关闭 stdin 并终止子进程。
5. **配对失效。** 网关退出、用户关闭开关或 App 退出都会使全部临时配对失效；MuseTerm 同时清空内存中的二维码、配对凭据、会话与设备列表。
6. **连接方式切换。** 网关未运行时才允许在“局域网直连”和“通过互联网”之间切换；运行中先关闭移动端接入。切换只影响下一次启动，不替换正在运行的网关。

## 公网专属空间（mobile-control）

共享合同见 `docs/decisions/2026-12-04-mobile-internet-access.md` 的「首版互操作协议」，本仓库只负责桌面端接线，不修改合同。

- 启动命令为 `willdeep mobile-control --state-dir <私有运行目录> --mcp-helper <专用可执行文件>`，不传 `--bind`；桌面使用固定公网入口，不要求用户填写地址。`--relay-origin` 仅留给 CLI 的回环测试。启用时创建独立的本机工具身份，停用或子进程退出时撤销。
- 管理协议与局域网相同，仍走原 NDJSON `ready` 和 `action`。公网网关的 `ready.base_url` 必须严格是 `https://127.0.0.1:<port>`（仅允许可省略的尾部 `/`）；其他主机、路径、用户信息、非 HTTPS 或无效端口一律视为协议错误并停止子进程。
- 公网 `pair` 在原有字段上增加 `relay_room`（`mtr-` 加 32 位小写十六进制）和 `relay_token`（32 字节无填充 Base64url）；`base_url` 仍是内层回环 HTTPS 网关。MuseTerm 不把这两个值写入偏好、文件、日志或错误信息。
- 公网配对只生成 `MTR1:` + Base45 的 116 字节载荷：16 字节房间 ID、32 字节路由凭据、32 字节网关认领码、32 字节证书 DER 的 SHA-256、4 字节 Unix 秒到期时间（大端）。字段缺失、格式不符或编码失败时显示“无法生成配对码”，**不会**退回局域网 `MTL2:`/JSON 兼容码。
- 外层 `museterm.pilot-tls.v1`、房间路由、证书指纹校验和重连语义由 CLI/中继实施；MuseTerm 不接触外层帧，也不开启 WillDeep 的全 Runtime 中继。
- 公网模式同样默认关闭；Mac 需保持在线且网关运行。局域网模式的绑定地址、探测与配对路径保持不变。

## 管理协议

stdout 首行必须是：

```json
{"type":"ready","base_url":"https://<ip>:<port>"}
```

局域网模式要求 `<ip>` 等于用户选择的私有 IPv4；公网模式要求 `https://127.0.0.1:<port>`。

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

`pair` 返回的 `data` 是网关与 MuseTerm 之间使用的完整配对原始数据：

```json
{
  "base_url": "https://<ip>:<port>",
  "pairing_token": "...",
  "protocol_version": "mobile-gateway.v1",
  "desktop_name": "MuseTerm",
  "expires_at": "<ISO8601>",
  "certificate_der": "<base64 DER>",
  "relay_room": "mtr-<32 lowercase hex>",
  "relay_token": "<32-byte Base64url>"
}
```

`relay_room` 与 `relay_token` 仅公网模式返回；局域网模式没有这两个字段。

- QR 默认编码 `MTL2:` + Base45：4 字节 IPv4、2 字节端口、4 字节 Unix 秒到期时间（大端）、32 字节原始认领码，以及证书 DER 的 32 字节 SHA-256（共 74 字节，实测 35×35 模块）。手机只接受 TLS 握手中摘要与二维码一致的服务端证书，不发送任何 HTTP 请求或配对凭据，再以该证书为唯一锚点发起健康检查和认领，同时保留主机名校验。无需短链服务或新增 HTTP 接口。字段不符时退回旧版紧凑 JSON，设置中也可手动切换「使用旧版兼容码」。紧凑码需要 WillDeep Android `1.27.0-rc3` 或更新版本。
- 公网 `pair` 只生成 `MTR1:`（见「公网接入」），不生成 `MTL2:`/JSON 码；公网界面不显示“使用旧版兼容码”开关。局域网配对数据若带 `relay_room`/`relay_token`，桌面端拒绝显示，避免把公网载荷当成本地码展示。
- WillDeep CLI `0.176.0-rc2` 签发的配对码有效 5 分钟；旧 CLI 仍按其返回的实际时限倒计时。成功认领或重新签发使旧码失效，到期后 MuseTerm 隐藏二维码。手机对带证书的局域网配对以网关的健康检查和认领结果为准，不使用手机本地时钟提前拒绝。
- 不关闭 hostname 校验，不提供“忽略证书错误”选项；HTTPS 证书必须带 IP SAN。
- `pairing_token`、`certificate_der` 只存在内存和二维码中，不写偏好、不写文件、不打印；界面只显示剩余时间，不显示原始凭据。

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

- 不记录 `pairing_token`、`certificate_der`、`relay_room`、`relay_token`、消息正文、设备 token、`workspace_id` 的机密内容或完整 HTTP/WS 请求。
- 错误信息只包含稳定码与本地化说明。
- 网关子进程不接收 GUI 环境中的模型密钥；stderr 丢弃。
- Daemon 启动仅使用持久化到内存、经探测核对过的同一二进制，绝不下发或发送本机路径；启动前再次确认其仍为已确认停止状态。不接入用户真实 Daemon/模型/设备。
- 用户可见警示：只在可信网络使用局域网模式；公网模式仍需保持 Mac 在线，用完后关闭开关。公网入口为固定 WSS，不新增或修改公网部署。

## 本地化

新增界面文案全部走 `Localizable.strings`，提供 `en` 与 `zh-Hans`。技术命令（`brew install …`、`willdeep daemon start`）作为可复制的命令展示，不当作产品文案翻译。

## 验证范围

- 隔离 DerivedData 构建通过；`MobileLANGatewayTests` 34 个用例全部通过。新增/更新覆盖：连接方式与 `mobile-public` 能力探测、公网 `ready` 仅接受回环 HTTPS、`MTR1:` 固定互操作向量（room 16 字节全 0、route 32 字节全 1、claim 32 字节全 2、DER 单字节 `0x30`、到期 `2030-01-01T00:00:00Z`）、公网配对不回退局域网码、连接方式运行中锁定，以及既有局域网探测、请求编码、配对、二维码、进程生命周期与 manager 门禁用例。
- MTR1 固定向量：`MTR1:000000000000000000000000W50W50W50W50W50W50W50W50W50W50W50W50W50W50W50W50JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0V5C7YT5FWW2EELR3AFJ$D4WDNSO-OO:/R+II*1DI9RK2555B1CETGR`。
- 探测只读访问了本机已运行 Daemon 的 `status` 与 `capabilities`，没有启动、停止或升级 Daemon，没有触碰真实手机账号。
- 未覆盖：本机未安装支持 `mobile-public` 的 WillDeep，因此未启动真实公网网关、未连接现网 WSS/中继，也未做 Android 真机扫码、蜂窝网络和撤销复连联调。公网传输与手机端由并行工作继续验收。
