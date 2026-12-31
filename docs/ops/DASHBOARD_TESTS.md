# 运维总览、告警与订阅验收

1.287.0-rc1 · Build 468 · 2026-12-28 · macOS arm64 Debug · [JSON 摘要](DASHBOARD_TESTS.json) · [操作说明](DASHBOARD.md)

依据最终一次 Xcode 测试结果，278 项定向测试通过，0 项失败，0 项跳过。没有重复计入调试时单独运行的测试。

| 测试范围 | 通过数 |
| --- | ---: |
| OperationsRunTests | 16 |
| OpsAutomationTests | 13 |
| OpsBackgroundTests | 12 |
| OpsDashboardTests | 6 |
| OpsHealthTemplateTests | 7 |
| OpsHistoryTests | 12 |
| OpsScheduledTransportTests | 5 |
| OpsSubscriptionTests | 9 |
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

## 本轮覆盖

- 运维总览校验当前连接身份、客户隔离、未知和缺失主机、日历分桶及未恢复问题。原有 SwiftUI 面板挂载测试现在默认打开运维总览。
- 验证清空收件箱及重新读取后持续去重、状态变化、24 小时提醒、重放同一批次、取消、漏检与完整恢复。模拟系统和客户渠道收到相同状态。已核对通用 Webhook 的恢复计数。
- 授权测试通过注入时钟、本机内存存储与模拟 HTTP 响应验证单次试用、到期、商店未配置、跨店和跨商品拒绝、套餐变更、设备解绑、离线使用期限、明确失效、存储失败及名额释放。按配置 ID 核验定时主机数和品牌数量限制。

## 本地复验

```sh
xcodebuild -project museterm.xcodeproj -scheme MuseTermUnitTests -configuration Debug -destination 'platform=macOS' -disableAutomaticPackageResolution -parallel-testing-enabled NO build-for-testing -jobs 4
xcodebuild -project museterm.xcodeproj -scheme MuseTermUnitTests -configuration Debug -destination 'platform=macOS' -disableAutomaticPackageResolution -parallel-testing-enabled NO test-without-building -only-testing:musetermTests/OpsDashboardTests \
  -only-testing:musetermTests/OpsSubscriptionTests \
  -only-testing:musetermTests/OpsBackgroundTests \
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

未使用真实账单或收款服务，没有开设订阅、联网激活、写入真实授权钥匙串、向客户发消息或连接外部 Linux。正式商店、真实价格和账单周期、跨设备操作、真实钥匙串与系统登录代理仍需在授权环境验收。
