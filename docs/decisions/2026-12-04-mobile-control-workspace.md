# MuseTerm 手机专属空间

日期：2026-12-04。状态：候选版已实现并通过隔离验收，尚未安装或用真机配对。本文取代原公网默认分享普通 WillDeep 会话的产品设想，不改变现有 WSS 或五分钟配对协议的安全边界。

## 用户流程

- Mac 的「移动端接入」默认通过互联网。正常流程只有开启、扫码和设备管理；不选网卡、端口或 WillDeep 路径。自动寻找兼容 WillDeep，不静默安装、升级、重启普通 Daemon。局域网、路径覆盖、诊断保留在「高级设置」。
- WillDeep Android 扫到 MuseTerm 码，经已验证的 WebSocket 中继与内层 TLS 认领。进入这台 Mac 的 MuseTerm 专属空间；第一次准备空间时幂等打开一个尚未发送消息的对话。手机可发消息和新建其他对话，不用授予已有会话。重新连接不会重复建空间或首个对话。
- 该空间与普通 WillDeep 项目/会话完全隔离。普通 WillDeep TUI、Web/Desktop、已有 WillDeep 公网房间均不列出专属对话；手机通过普通 WillDeep 连接也不能访问它们。不得靠隐藏名称前缀、仅前端过滤或收起分组代替隔离。
- 手机连接列表将 MuseTerm 扫码识别为 **MuseTerm**，用独立图标和身份标记，不把它显示成普通 Mac/Linux 电脑；其他 WillDeep 电脑类型不变。MuseTerm 每台宿主只显示一个控制空间，不提供项目选择器。
- 手机界面区分正在准备空间、已就绪但无消息、无权限、断线和需要重新配对。不得在专属空间准备完成前显示普通 WillDeep 的“还没有会话”提示或普通工作区列表。

## 本机进程合同

- 可执行文件调用：`willdeep mobile-control --state-dir <absolute-private-runtime-dir> --mcp-helper <absolute-executable> [--relay-origin <loopback-test>]`。公网运行时不可回退到普通 `mobile-public` 或普通 Daemon。
- Mac 生成的专用 MCP helper 不需要参数。只需真实 macOS 用户的 `HOME` 和固定 `PATH=/usr/bin:/bin:/usr/sbin:/sbin`；`HOME` 不可替换成私有 `WILLDEEP_HOME`。helper 不继承 Provider 凭据、普通 MCP 配置或工具注入环境。
- 专属 `state.snapshot` 增加 `museterm_control:true`，仍保留受限标记 `museterm_lan:true`，使用现有 `sessions`、`active_session_id`、`can_create`、`can_send`。其他快照不含专属标记。

## 工具授权

- 专属空间的会话在 Mac 执行；它们只获得 MuseTerm 本机 MCP 的明确允许列表，不继承普通 WillDeep 的项目工具集或任意外部 MCP。默认至少支持列出所有 MuseTerm 标签、查看状态和关联。用稳定标签标识和当前进程代次绑定；记录关联不应接管输入、不替换 PTY，也不向手机暴露本机绑定凭据。
- 自 MuseTerm `1.268.0-rc2` / Build `410` 起，手机 `bind_agent` 使用独立的本机及 Runtime 动作，实际持有标签 Agent 状态的一端在同一次操作中检查、绑定。仅无 Agent 快照时允许绑定。已有状态时可通过 `get_agent_state` 查询。旧 Runtime 缺少该能力时拒绝绑定。普通本机 CLI/MCP 的显式绑定继续支持替换旧身份。
- 手机状态工具返回 `lastResult`（有执行结果时）。上报凭据及绑定文件路径留在 Mac。
- 发送终端文本、按键、鼠标、抢占输入或自动批准，不随扫码授予。凡是未来开放的输入动作，须另行从 Mac 授权并复用现有工具桥的标签租约和撤销机制。不允许绕过此限制通过代理调用 Shell、文件工具或注册新的 MCP 来写入终端。
- 关闭移动端接入或撤销设备后，终止该设备的连接和工具访问。业务消息保持端到端 TLS；同一 WSS 入口仅路由密文，不复用普通 WillDeep 房间。

## 验收

1. 首次公网扫码自动出现专属空间和一个空白对话；同一手机重连不增加对话；新建第二条对话可用。
2. 普通 WillDeep 项目与会话清单不包含专属空间或专属对话，手机端也不收到普通工作区或历史。
3. 从专属对话列出测试 Mac 标签，并将其中一个现有标签与测试 Agent 会话关联。目标 PTY PID 身份不变；不授予终端输入时，发送文本和按键均被拒绝。
4. Android 蜂窝链路、旧局域网、逐设备撤销及现有 Daemon/终端均不回归。

### 已验证

- Mac `1.268.0-rc1`：移动网关和 MCP 专项 42 项通过。测试只用临时本地工具状态与合成授权。
- WillDeep CLI `0.178.0-rc1`：专属工具、网关单测及本地真实协议联调通过。通过回环的实际 cdnproxy 广播处理器验证一次性认领、首条空白对话、创建重放无副作用、普通 Daemon 看不到专属记录、合成模型只可绑定测试标签、终端输入没下发到工具助手、撤销断线。旧局域网和旧公网授权各自回归通过。
- Android `1.29.0-rc1`：175 项单测无失败（3 项既有跳过），已构建 Debug APK，验证首次自动打开及独立 MuseTerm 连接标识。
- 未安装候选版，未使用真实标签、实际模型提供方或手机蜂窝网络验收本次专属空间。
