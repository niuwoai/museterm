# 原生执行与巡检验证记录

2026-12-27 · 1.282.0-rc1（Build 463）· macOS arm64 Debug · [使用与限制](NATIVE.md) · [JSON 摘要](NATIVE_TESTS.json)

Xcode 构建成功。定向回归 207 项通过，0 项失败，0 项跳过。另用同一构建连续重复 15 项 OperationsRunTests 两轮，Xcode 记录 30 次重复执行全部通过。重复运行不计入用例总数。

| 测试范围 | 通过数 |
| --- | ---: |
| OperationsRunTests | 15 |
| PlaybookDraftTests | 15 |
| PlaybookEditorTests | 4 |
| SSHConfigImportTests | 21 |
| SSHConnectionProfileTests | 68 |
| TerminalRuntimeCommandTests | 7 |
| TerminalRuntimeViewTests（仅输入队列相关用例） | 3 |
| TerminalSafetyInputAnalyzerTests | 15 |
| TerminalShellIntegrationParserTests | 7 |
| TerminalWorkspaceTests | 52 |

## 已检查的行为

- 本机两个临时 OpenSSH 服务分别认证，同一连接内先切换目录并验证，随后命令返回 13，两台都跳过最后一步。在另一用例中主动断开第一条 SSH 连接，第二台继续运行。
- 临时 SSH 连接使用独立生成配置，原配置的启动命令未执行。真实 macOS 磁盘探针取得百分比，BSD inode 字段布局被拒绝，后续内存检查跳过。
- 使用相同的双 SSH 链路并替换测试目录里的 df 和内存数据源，保留 Shell、awk 计算、事件解析、结果汇总和报告。第一台返回 94%、21%、75%，标为需复核。第二台返回 32%、21%、75%，标为通过。缺失或非数字的内存值不能通过。
- 应用自带 Runtime 使用隔离目录，启动 Bash 并执行耗时步骤，1 秒超时后跳过下一步，迟到的结束事件未触发补发。Bash 与 Zsh 命令转义、退出码和逐字节事件解析另有用例。
- 模拟事件和传输验证旧回执、缺失回执、身份变化、写入确认乱序、分批取消以及报告中的主机标识排除。普通剧本编辑器和输入审批队列有回归覆盖。

## 复验

在 Xcode 的 museterm scheme 中选择 macOS 和上表用例。核心用例可在仓库根目录运行，需有项目依赖缓存和可用的本机 OpenSSH 测试环境。

```sh
xcodebuild test -project museterm.xcodeproj -scheme museterm -configuration Debug -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:musetermTests/OperationsRunTests
```

没有连接外部 Linux、跳板或生产服务器。双 SSH 和后台 Runtime 的测试分开运行。没有做完整应用回归、真实客户任务或生产发布验收。
