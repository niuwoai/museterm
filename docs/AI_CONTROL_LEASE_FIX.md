# AI 接管租约状态一致性修复

版本：1.272.0-rc1（Build 425）；日期：2026-12-08。

## 复现与归因边界

报告现象为 takeover_tab 成功后同一标签 UUID 的 send_text 提示没有有效租约。现场目标标签的归档只提取事件名与时间戳：最近接管于 04:13:21Z，backend_released 于 04:15:21Z；其他记录亦符合最后输入／接管后 120 秒到期。缺少失败 send_text 的精确请求时间，不能断言这些记录发生了异常提前释放，也不能将以下代码缺陷直接认定为该现场的唯一根因。

未接管现场远端标签，未安装、重启或替换运行中的 MuseTerm，未执行部署操作。

## 修复

1. `TerminalSession.applyRuntimeInfo` 在同一 generation 内拒绝更旧的 revision。普通 handle 订阅原已有保护，但 `TerminalToolBridge.handleRuntimeAgentRequest` 的响应还会直接投影会话。Agent IO 先投递 onState，随后才投递 completion；独立订阅可能在两次投递之间插入较新的后台释放状态。旧 completion 再直接应用原始响应时，不能恢复已释放租约。同一 handle 的命令队列串行，不能据此声称先前 Agent 查询一定可越过该队列后续的 takeover ACK。
2. `TerminalRuntimeSessionHandle.control` 在主线程处理 ACK 时，按当前已投影的 generation、controlEpoch、owner、running 和到期时间校验 acquire/renew；若较新的释放先于旧成功 ACK 到达，返回 control_changed，不再报告失效的成功。

保留 runtime 单调时钟 120 秒到期、成功 AI 输入续租、每 60 秒显式 renew 的契约，不自动重新接管，不重发输入。

## 验证

首轮未修复基线：91 项中 87 项通过，新增的三个状态倒退回归全部按预期失败：

- 已接管 revision 3 被旧无主 revision 1 覆盖。
- 已释放 revision 4 被旧有主 revision 3 恢复。
- 新续租期限被旧期限覆盖。

该轮另有一个无关的文件传输 fixture 测试因 SIGPIPE 失败：`TerminalRuntimeViewTests/testZModemDownloadThroughActualRuntimeAndTwoInteractiveSSHHops()`。未将此失败计入租约回归通过数，未扩展修改文件传输代码。

最终验证仅选择 `TerminalAIControlTests` 与以下本地 PTY 集成测试：

- `testToolBridgeWaitsForRuntimeControlAndInputResponses`
- `testBackendLeaseReclaimRejectsDelayedAIInput`
- `testEmulatorDeviceReplyContinuesDuringBackendAILease`

新增 ACK 回归覆盖：成功 ACK、较新释放覆盖旧成功、已到期 ACK、同 epoch 新续租不误拒绝、异主替换后旧续租失败、同 owner 重新接管后的旧 epoch 拒绝，以及进程退出后拒绝旧 ACK。测试通过隔离的 runtime、临时目录与本地 shell 执行，不操作用户现有终端。

最终执行结果：**17/17 通过，0 失败，0 跳过**。14 项 `TerminalAIControlTests` 与 3 项本地 PTY 集成回归全部通过。

最终结果包：`.derivedData/Logs/Test/Test-museterm-2026.12.08_12-50-54-+0800.xcresult`。

中间一轮 14 项单元测试通过，但三个集成测试均超时于 helper readiness；在空临时目录单独启动隔离 helper 确认收到 SIGKILL，磁盘签名验证仍通过。仅对该隔离构建产物执行 ad-hoc 重新签名后 ready=true，随后上述 17 项全通过。未修改构建脚本或签名策略，未操作 `/Applications/MuseTerm.app`。

版本一致性和 `git diff --check` 通过。未提交、推送、打 tag、发布或安装；原工作区已有改动保持原样。

## 剩余证据边界

此次以确定性状态输入／ACK 处理回归验证核心路径，未在用户远端标签复现，也未依赖随机 sleep 触发跨队列竞态。旧 handle／旧 generation 的 Agent 回调生命周期保护不在本次同 generation revision 修复的覆盖范围。若继续追溯现场两次失败，需原会话提供 takeover 响应与 send_text 发起的准确时间，才能与 120 秒到期记录关联。无需为本次代码与测试交付重启或接管用户标签。
