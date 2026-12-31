# 巡检历史与交付验收记录

2026-12-27 · 1.284.0-rc1（Build 465）· macOS arm64 Debug · [JSON 摘要](HISTORY_TESTS.json) · [模拟报告](demo/client-report.html)

Xcode 构建成功。定向回归 227 项通过，0 项失败，0 项跳过。历史与交付新增 12 项用例。

| 测试范围 | 通过数 |
| --- | ---: |
| OperationsRunTests | 16 |
| OpsHealthTemplateTests | 7 |
| OpsHistoryTests | 12 |
| PlaybookDraftTests | 15 |
| PlaybookEditorTests | 4 |
| SSHConfigImportTests | 21 |
| SSHConnectionProfileTests | 68 |
| TerminalRuntimeCommandTests | 7 |
| TerminalRuntimeViewTests（输入队列相关用例） | 3 |
| TerminalSafetyInputAnalyzerTests | 15 |
| TerminalShellIntegrationParserTests | 7 |
| TerminalWorkspaceTests | 52 |

## 关键结果

- 在隔离目录中写入部分失败的巡检、重新打开归档、删除并复查。普通剧本未入库。连续提交 101 批后保留最新 100 批，历史文件权限为 0600。损坏文件未被覆盖。
- 按配置匹配乱序主机。重命名后仍可比较，端口变化或证书路径变化后不把两次结果视为同一读数。覆盖未测指标、失败、恢复和未验证的 Docker 检查。
- 使用 URLProtocol 模拟流式模型服务。发送内容来自所选异常，排除其他主机及连接资料。拒绝重复、虚构和缺失证据编号。取消的请求无法覆盖后续结果。
- 使用 WebKit 加载转义后的 HTML 并在内存中生成 PDF，验证文件标识与大小。未选择的客户、执行参数和未经确认的 AI 文本未出现在模拟交付件。另用实际 HTML 导出器生成两台虚构主机的示例并核对新增告警、恢复和未核实三种结果。
- 挂载历史记录页未建立 SSH 连接。中英文键名与格式参数、工程文件、版本号和文档链接另行校验。

## 复验

```sh
xcodebuild test -project museterm.xcodeproj -scheme museterm -configuration Debug -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:musetermTests/OpsHistoryTests
```

本轮不涉及外部 Linux 环境、真实模型、收费、分发或对外发送。未验证实际客户数据、不同模型对提示词的遵循程度、打印面板操作及实体打印效果。线上环境按[实机清单](LINUX_PILOT.md)另行验收。
