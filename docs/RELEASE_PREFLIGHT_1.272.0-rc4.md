# 1.272.0-rc4 发布前验收清单

版本：1.272.0-rc4（Build 428）；基线提交 `d7f0cf4`；候选分支 `feature/ai-control-lease-1271`。本文只用于发布前核对，不代表已发布或已通过真机验收。

## 自动化已验证

- 联合回归 147/147（阶段一至三：principal/token、执行上下文、Streamable HTTP、租约、密钥查看/复制、受控密钥模板与捕获拒绝、agy）。
- runtime 受保护密钥通道 7/7；runtime 执行上下文 11/11。
- 所有测试使用合成密钥、假命令目标与隔离临时目录；未连接真实 Kubernetes/SSH，未读取真实凭据。

## 发布前仍需人工/真机验证

1. **签名权限**：发布 DMG 必须使用 `museterm/SecretsVault.entitlements` 并嵌入含 `ZH2S7D6PL6.im.some.museterm` 与 keychain-access-groups 的 Developer ID 描述文件。验收前用 `codesign -d --entitlements :-` 确认 `com.apple.application-identifier`，并检查 `embedded.provisionprofile`；缺失时密钥功能报 `errSecMissingEntitlement(-34018)`。已安装 1.271.0 也存在该缺口。
2. **真实 Touch ID**：密钥查看/复制 60 秒窗口、`secret_use` 审批、拒绝/取消/超时；硬件指纹不可用时的错误呈现。
2. **签名发行 App**：签名、公证、staple 后的 App 中上述流程；失活、睡眠、窗口关闭撤销；剪贴板 15 秒清理。
3. **外部 MCP 客户端**：至少一个真实 stdio 客户端与一个 Streamable HTTP 客户端完成 initialize/tools list/call、会话删除、过期/撤销、取消与错误码。
4. **真实 SSH**：按 host/port/user hook 命中 production；重连不清标；ProxyJump/嵌套保持 unknown；受限 token 被拒绝。
5. **真实 Kubernetes**：当前 `secret_capture_kubernetes` 固定 fail-closed，未实现受控 tab 集群通道；发布说明必须明确该功能不可用，不能用本机 kubeconfig 或 shell 代替验证。
6. **HTTP 边界**：未实现持续 SSE 心跳/进度、GET 事件流、恢复重放、OAuth、TLS、局域网绑定与浏览器 CORS；如首发承诺这些能力，需先补实现与测试。
7. **受控模板信任边界**：模板执行器信任本机注册的绝对程序；恶意模板可自行外传密钥。发布说明需注明只注册可信程序。
8. **升级路径**：已安装 1.271.0（Build 424）→ 1.272.0-rc4（Build 428）；确认 Sparkle `sparkle:version` 使用 Build、签名与 appcast 校验、回滚到 1.271.0 的备份可用。
9. **发布引擎**：尚未调用；不打 tag、不推送、不安装、不发布、不重启正在运行的 MuseTerm。

## 版本一致性

- `AppVersion.value`、`MARKETING_VERSION`、CHANGELOG、PRODUCT_OVERVIEW、ARCHITECTURE、密钥边界文档均为 `1.272.0-rc4` / Build `428`。
- rc2 真机验收发现「查看/复制」被系统 Touch ID 对话框打断（应用误判失活并取消授权）；rc3 真机验收发现对话框关闭后激活状态恢复有延迟，导致结果被丢弃，修复与证据见 `docs/SECRET_INTERACTION_LIFECYCLE_FIX.md`。
- 最终版本号下的关键回归 **68/68 通过，0 失败／0 跳过**：`.derivedData/Logs/Test/Test-museterm-2026.12.08_17-57-18-+0800.xcresult`（Agent 徽标/状态/CLI＋受控密钥/principal/上下文/HTTP；含 AGY 官方品牌字形）。
