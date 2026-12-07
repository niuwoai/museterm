# MuseTerm 架构

> 当前版本：v1.270.0-rc5

MuseTerm 是 macOS SwiftUI/AppKit 应用。SwiftTerm 负责终端渲染；独立 Runtime 可以持有 PTY、会话和回放，让关闭界面不必终止终端进程。Runtime 的升级与兼容边界见 [运行时升级](docs/UPGRADING_QTERM_RUNTIME.md) 和 [事件与等待契约](docs/RUNTIME_EVENTS_WAIT.md)。产品功能及 CLI 分发见 [产品概览](PRODUCT_OVERVIEW.md)。

## 文件传输

主 App 在当前终端连接上桥接本机和远端的 rz/sz。上传使用 `sz -b -e --` 转义控制字节，避免交互式 SSH 转义解释载荷。每次手动传输生成独立 READY/MISSING/MOSH/DONE 标记；命令以分段 printf 输出它们，探针只匹配完整结果行。失败恢复发送取消序列并等候 DONE，随后立即释放同批到达的 shell 输出；恢复等待有上限且会明确报告未获确认。旧传输令牌不能继续写入新传输。原生表示层与控制器分文件存放，以保持单文件不超过 3000 行。

## 模型工具与密钥管理

CLI/MCP 走现有本机工具桥。App 发布脱敏的工具快照，并接收结构化请求；会话后台和普通 PTY 不承载受管密钥的投递。「密钥」和快捷录制的受保护输入共用 MuseTerm 私有 AES-GCM 库，`vault.json` 在同一原子快照中保存录制引用与密文；完整录制引用在文件锁内校验，仍被引用的密钥不能删除。WillDeep 旧数据只读导入，原文件不修改。Touch ID 验证 App 内的敏感操作，不保护磁盘上的解密密钥；插件沙箱禁止访问该目录。模型可以请求生成；请求只含名称等元数据，响应只含状态和不可兑换明文的引用。固定接收端代用和专用输入通道不属于当前共同层。完整数据边界、升级行为和验收见 [密钥读写边界](docs/MUSETERM_SECRET_BOUNDARY.md)。
