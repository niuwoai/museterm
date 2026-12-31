# 后台巡检、外部提醒和品牌报告验收记录

2026-12-28 · 1.286.0-rc1（Build 467）· macOS arm64 Debug · [JSON 摘要](BACKGROUND_TESTS.json) · [操作指南](AUTOMATION.md)

独立单元测试方案构建成功。Xcode 定向回归 263 项通过，0 失败，0 跳过。统计取自最终一轮 xcresult，不累计重复执行。

| 测试范围 | 通过数 |
| --- | ---: |
| OperationsRunTests | 16 |
| OpsAutomationTests | 13 |
| OpsBackgroundTests | 12 |
| OpsHealthTemplateTests | 7 |
| OpsHistoryTests | 12 |
| OpsScheduledTransportTests | 5 |
| PlaybookDraftTests | 15 |
| PlaybookEditorTests | 4 |
| SSHConfigImportTests | 21 |
| SSHConnectionProfileTests | 68 |
| TerminalAttentionHookTests | 6 |
| TerminalRuntimeCommandTests | 7 |
| TerminalRuntimeViewTests | 3 |
| TerminalSafetyInputAnalyzerTests | 15 |
| TerminalShellIntegrationParserTests | 7 |
| TerminalWorkspaceTests | 52 |

## 验证范围

- 构建产物内的登录代理指向应用实际可执行文件，并携带专用参数和 60 秒检查间隔。两个独立文件描述符验证调度锁排他和释放。旧配置保持关闭。后台设置和品牌编辑组件可挂载。
- 在隔离目录中模拟后台唤起并再次打开相同的历史和状态。重复触发一次时点，只产生一份记录和一条外部摘要。另以临时本机 OpenSSH 服务执行实际探针，验证后台批次在退出前等待通知接收器完成。
- 四种通知请求通过本机数据断言。用 URLProtocol 模拟 200、204、302、429 和无效响应。验证凭据不进调度文件、路由按客户隔离、撤销和替换后旧引用失效、历史事件不会发往新渠道。
- 报告测试覆盖标志重编码、丢弃图片附加数据、中文和英文、HTML 转义、客户名称隔离、文件权限和本机 HTML 归档。已有的 WebKit 用例继续验证 PDF 输出与人工审核后附加 AI 建议。

## 复验

默认应用方案的 UI 测试运行器在本机旧缓存中无法写入 Info.plist。独立方案复用 Xcode 默认 DerivedData 与 SwiftPM 缓存，仅构建应用和宿主单测，不改变发布方案。改动源码后先重新构建，重复运行测试时可只执行第二条命令。

```sh
xcodebuild -project museterm.xcodeproj -scheme MuseTermUnitTests -configuration Debug -destination 'platform=macOS' -disableAutomaticPackageResolution -parallel-testing-enabled NO build-for-testing -jobs 4
xcodebuild -project museterm.xcodeproj -scheme MuseTermUnitTests -configuration Debug -destination 'platform=macOS' -disableAutomaticPackageResolution -parallel-testing-enabled NO test-without-building -only-testing:musetermTests/OpsBackgroundTests \
  -only-testing:musetermTests/OpsScheduledTransportTests \
  -only-testing:musetermTests/OpsAutomationTests \
  -only-testing:musetermTests/OpsHistoryTests \
  -only-testing:musetermTests/OpsHealthTemplateTests \
  -only-testing:musetermTests/OperationsRunTests \
  -only-testing:musetermTests/PlaybookDraftTests \
  -only-testing:musetermTests/PlaybookEditorTests \
  -only-testing:musetermTests/SSHConfigImportTests \
  -only-testing:musetermTests/SSHConnectionProfileTests \
  -only-testing:musetermTests/TerminalAttentionHookTests \
  -only-testing:musetermTests/TerminalRuntimeCommandTests \
  -only-testing:musetermTests/TerminalSafetyInputAnalyzerTests \
  -only-testing:musetermTests/TerminalShellIntegrationParserTests \
  -only-testing:musetermTests/TerminalWorkspaceTests \
  -only-testing:musetermTests/TerminalRuntimeViewTests/testInputQueueUsesRealPreflightAndWaitsForApprovalAndWriteACK \
  -only-testing:musetermTests/TerminalRuntimeViewTests/testInputQueuePreservesBuiltInTrackingOriginWithoutTrustingMatchingUserInput \
  -only-testing:musetermTests/TerminalRuntimeViewTests/testCancelledInputQueueCannotWritePendingBytes
```

未注册系统登录项，未写入真实钥匙串，未执行真实外发或 Linux 远端巡检，未做 UI 自动化。正式签名安装包的登录启动、睡眠恢复、系统授权和真实服务到达情况仍需按[实机验收清单](LINUX_PILOT.md)验证。
