# MuseTerm 架构

> 当前版本：v1.269.0-rc2

MuseTerm 是 macOS SwiftUI/AppKit 应用。SwiftTerm 负责终端渲染；独立 Runtime 可以持有 PTY、会话和回放，让关闭界面不必终止终端进程。Runtime 的升级与兼容边界见 [运行时升级](docs/UPGRADING_QTERM_RUNTIME.md) 和 [事件与等待契约](docs/RUNTIME_EVENTS_WAIT.md)。产品功能及 CLI 分发见 [产品概览](PRODUCT_OVERVIEW.md)。

## 模型工具与密钥管理

CLI/MCP 走现有本机工具桥。App 发布脱敏的工具快照，并接收结构化请求；会话后台和普通 PTY 不承载受管密钥的投递。密钥值留在主 App 的 Data Protection Keychain 服务及逐次 Touch ID 授权的原生管理流程中。模型可以请求生成；请求只含名称等元数据，响应只含状态和不可兑换明文的引用。固定接收端代用和专用输入通道不属于当前共同层。完整数据边界、签名配置和验收见 [密钥读写边界](docs/MUSETERM_SECRET_BOUNDARY.md)。
