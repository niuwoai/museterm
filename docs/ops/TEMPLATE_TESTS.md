# 巡检模板验收记录

2026-12-27 · 1.283.0-rc1（Build 464）· macOS arm64 Debug · [JSON 摘要](TEMPLATE_TESTS.json) · [真实 Linux 清单](LINUX_PILOT.md)

定向回归共 215 项通过，0 项失败，0 项跳过。另用同一构建把 23 项执行与模板测试重复两轮，共 46 次全部通过，未重复计入回归用例总数。

| Xcode 测试范围 | 通过数 |
| --- | ---: |
| OperationsRunTests | 16 |
| OpsHealthTemplateTests | 7 |
| PlaybookDraftTests | 15 |
| PlaybookEditorTests | 4 |
| SSHConfigImportTests | 21 |
| SSHConnectionProfileTests | 68 |
| TerminalRuntimeCommandTests | 7 |
| TerminalRuntimeViewTests（输入队列相关用例） | 3 |
| TerminalSafetyInputAnalyzerTests | 15 |
| TerminalShellIntegrationParserTests | 7 |
| TerminalWorkspaceTests | 52 |

## 检查结果

- Docker 样本覆盖健康、暂停、重启中、异常退出、不健康、死亡、无运行容器和不可解析输出。正常退出不增加异常数量。测试目录中的命令替身核对本地 socket 参数，拒绝环境中的 Docker 上下文。
- Nginx 样本有两个可用 worker。主进程、停止、僵尸与正在退出的进程未计入。工作进程为零和进程采集失败分别报告。
- 4 个在线 CPU 下，6.00、4.00、0.80 的负载样本得到 150%、100%、20%。原有内存百分比仍拒绝 101%。
- 真实 OpenSSL 解析本机公开证书，测试时钟覆盖过期、剩余一秒、30 天和超过 30 天。另测文件缺失、无效 PEM、路径校验和不合法回执。首轮发现 awk 解析条件表达式失败，加括号后 Bash 与 Zsh 均通过。
- 两个临时 OpenSSH 服务分别认证运行。第一台模拟 Docker 不可达，保留不完整状态并继续查 Nginx 和 SSL。第二台成功采集且标为需复核。报告未包含样本地址、配置名、证书路径、socket 或证书原文。
- SwiftUI 确认页挂载时未启动连接。模板组合覆盖五类九项。版本、项目文件及中英文资源校验通过。

## 复验与边界

在依赖就绪的 macOS 开发环境中运行核心用例。

```sh
xcodebuild test -project museterm.xcodeproj -scheme museterm -configuration Debug -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:musetermTests/OperationsRunTests -only-testing:musetermTests/OpsHealthTemplateTests
```

测试在本机回环 SSH 上使用替身模拟 Linux 进程、Docker、系统负载与 GNU date，未访问真实 Docker 服务或外部 Linux 服务器。实机上的进程标题、容器输出、日期解析、权限与 SSH 配置兼容性仍待核对。未执行完整应用回归或生产发布。
