# 客户分组与定时巡检验收记录

2026-12-28 · 1.285.0-rc1（Build 466）· macOS arm64 Debug · [JSON 摘要](AUTOMATION_TESTS.json) · [功能说明](AUTOMATION.md)

Xcode 构建成功。定向回归 250 项通过，0 项失败，0 项跳过。新增的 17 项调度和 SSH 用例另外连续运行两轮，34 次重复执行全部通过，不计入回归总数。

| Xcode 测试范围 | 通过数 |
| --- | ---: |
| OperationsRunTests | 16 |
| OpsAutomationTests | 13 |
| OpsHealthTemplateTests | 7 |
| OpsHistoryTests | 12 |
| OpsScheduledTransportTests | 4 |
| PlaybookDraftTests | 15 |
| PlaybookEditorTests | 4 |
| SSHConfigImportTests | 21 |
| SSHConnectionProfileTests | 68 |
| TerminalAttentionHookTests | 6 |
| TerminalRuntimeCommandTests | 7 |
| TerminalRuntimeViewTests（输入队列相关用例） | 3 |
| TerminalSafetyInputAnalyzerTests | 15 |
| TerminalShellIntegrationParserTests | 7 |
| TerminalWorkspaceTests | 52 |

## 已验证

- 固定时钟验证每小时、每天、每周、春季跳时、宽限期、休眠后多时段合并漏检，以及运行标记恢复后不重放。重复触发、正常结束、主动暂停、计划禁用和生产确认有独立断言。
- 临时文件验证配置读写、损坏保护、删改客户、成员排他性、更换身份文件后暂停、跨客户历史不能比较。管理界面和计划编辑器可挂载，未打开 SSH 标签。
- 本机临时 OpenSSH 进程完成无交互认证。同一连接接收两个已批准探针，拒绝普通命令、伪造文本、未选模板、过期批准和错误主机指纹。
- 将实际调度器的时间推进到计划时刻并重复触发，用本机 SSH 读取磁盘。macOS 的 inode 格式无法按 Linux 解释，该批次保留一条不完整记录，后续内存检查跳过，应用产生一条关联客户及批次的提醒。
- 本地接收器验证授权拒绝时不发系统通知、授权后只传数量和状态。正常完成不提醒，手动异常默认只写入应用内收件箱。测试覆盖未读、清空、重复提醒和 50 条保留上限。

## 复验

```sh
xcodebuild test -project museterm.xcodeproj -scheme museterm -configuration Debug -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:musetermTests/OpsAutomationTests -only-testing:musetermTests/OpsScheduledTransportTests
```

非交互 SSH 测试只使用本机隔离服务。未触及外部 Linux、真实客户配置、系统通知横幅、模型或付费服务。未对实机睡眠唤醒、长时间跨日调度、跳板机或 macOS 节能限速做现场测试。详见[实机清单](LINUX_PILOT.md)。
