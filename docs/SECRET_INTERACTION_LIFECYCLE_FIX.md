# 密钥查看/复制被系统 Touch ID 对话框打断的修复

版本：1.272.0-rc4 / Build 428（rc3 的第一版修复不完整，见下文「第二轮」）；日期：2026-12-08。

## 现象

在 1.272.0-rc2 上：

- 「添加密钥」偶尔成功（Touch Bar 直接出指纹提示时），系统改用屏幕内授权对话框时无任何结果。
- 「查看」「复制密钥值」点击后没有任何可见反馈：不显示值，也不报错，状态栏保持空白。

真机为 MacBook Pro（Mac14,7，带 Touch Bar），从 `log show --predicate 'subsystem == "com.apple.LocalAuthentication"'` 可看到：

```
18:26:18.526  MechanismUI[2394] has received UI event 4 (GotFocus)
18:26:18.568  LAAuthMechanismUI ... DestructionRequested, previous state: Active -> new state: Destroying
```

即系统授权 UI 取得焦点后约 42 毫秒就被销毁，MuseTerm 侧没有任何错误文案。

## 根因

`MuseTermSecretsSettings` 在 `NSApplication.didResignActiveNotification` 上调用 `revokeReadApproval()`，其中执行 `action?.cancel()`。系统 Touch ID 对话框属于独立进程，出现时必然让 MuseTerm 失去前台激活状态，于是应用把「用户切走」和「授权对话框出现」混为一谈，取消了自己正在等待指纹的 `Task`：

- `withTaskCancellationHandler` 的 `onCancel` 调用 `context.invalidate()`，`evaluatePolicy` 抛错；
- `run` 的 `catch is CancellationError` 分支只做 `invalidateReadApproval()` 然后静默返回，所以界面既不显示值也不报错。

1.266 基线在 `didResignActive` 上只做 `conceal()`，本次重写引入的中途取消是回归点。任何使用屏幕内授权对话框的 Mac（例如没有 Touch Bar 的机型）都会 100% 触发。

## 修复

`museterm/MuseTermSecretsSettings.swift`：

- 失活时若仍有操作在等待授权，只记录 `revokeAfterAction` 并隐藏已展示的值，不取消 `Task`；
- 操作结束的 `defer` 中立即 `vault.invalidateReadApproval()`，保证 60 秒读取授权不会因失活残留；
- 操作完成后的 `guard NSApp.isActive, NSApp.keyWindow === window` 保持原样：窗口不在前台就不展示、不复制；
- 锁屏、休眠、设置页消失仍执行完整 `revokeReadApproval()`（含取消）。

密钥库层的语义没改：`MuseTermSecretVault` 在认证期间被 `invalidateReadApproval()` 时，认证完成后仍会因 revision 不符而拒绝写入授权缓存。

## 第二轮：rc3 真机验收仍然看不到值

rc3 装到真机后，指纹本身能通过（系统日志 `evaluatePolicy … returned`、对话框正常关闭），但值不显示，而且每次查看都重新要求指纹。

原因是第一版只解决了「取消」，没解决「恢复时序」：

- 系统对话框关闭后，应用重新激活、窗口重新成为 key 需要一小段时间；
- `guard NSApp.isActive, NSApp.keyWindow === window` 在恢复前就执行，条件不成立后静默返回；
- `revokeAfterAction` 无条件丢弃读取授权缓存，于是 60 秒复用永远失效，下一次点击又弹指纹。

### 第二轮修复

- 新增 `resumedActive(window)`：认证返回后最多等 1.5 秒让窗口重新激活；确实切到别的应用则返回 false，不展示、不复制。
- 操作结束时只有应用仍然不在前台才丢弃授权缓存；正常完成则保留 60 秒复用窗口。

## 验证

- `xcodebuild test -only-testing:musetermTests/MuseTermSecretInteractionTests`：13/13 通过（`.derivedData/Logs/Test/Test-museterm-2026.12.08_18-28-03-+0800.xcresult`）。
- `MuseTermSecretInteractionTests` + `TerminalSecretOperationTests`：23/23 通过（`/tmp/mt-tests.log`，`TEST SUCCEEDED`）。
- 1.272.0-rc4 真机 Touch ID 验收（已通过）：添加密钥后条目立即出现在列表；「查看」在指纹通过后显示值；「复制密钥值」提示「已复制密钥值；MuseTerm 将尝试在 15 秒后清除」，15 秒后系统剪贴板长度回到 0。
- 尚未单独计时复核：15 秒自动隐藏的实际时长、60 秒内同条目二次读取不弹指纹、选中复制后的清理；这三项由 `MuseTermSecretInteractionTests` 覆盖，未在本轮真机逐一计时。
