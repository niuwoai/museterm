# 密钥库容错验证

版本：1.270.0-rc4（Build 419）。日期：2026-12-08。

## 最终受影响测试

在最终源码提交 `36a991e` 上运行，使用独立 bundle ID `im.some.museterm.goaltests.vault.rc4final`、隔离临时库和合成值。

结果：124 项通过，0 失败。覆盖：

- MuseTermLocalSecretStoreTests：11 项。
- MuseTermUnifiedSecretLibraryTests：28 项。
- TerminalShortcutEditingTests：8 项。
- TerminalWorkspaceTests：44 项。
- TerminalSecretBoundaryTests：9 项。
- TerminalPluginManifestTests：8 项。
- MuseTermScriptingTests：16 项。

重点验证：缺值或缺旧加密密钥时仍能导入其他录制、旧录制 Keychain 值回收、未解析引用显式登记及撤销、未知别名拒绝、生成别名不与真实账号重名、补回旧值后同步绑定并拒删、真实文件锁争用时保留多条内存草稿、恢复后重试成功且不重复保存、同事务返回条目类型和来源。

结果包：`/tmp/museterm-vault-dd/Logs/Test/Test-museterm-2026.12.08_00-15-46-+0800.xcresult`。

## 全量回归限制

首轮全量失败：914 项中 911 通过、3 项失败，失败信息均为测试宿主提前退出（exit code 0）：

- TerminalRuntimeViewTests/testSubscriptionRecoversAutomaticallyAfterFastRetriesAreExhausted。
- TerminalRuntimeViewTests/testTruncatedTUIReplayExitsToShellWithoutResidueOnOriginalPTY。
- ZModemTransferTests/testBridgeDrainsLargeBurstWithoutStalling。

后续全量重跑出现多条 TerminalRuntimeColdStartTests 私有夹具启动超时（`timedOut`），已中止；不宣称全量通过，也未修改 Runtime/ZMODEM 实现来绕过这些失败。另有一次在新增引用标记前主动中止的重跑，不计通过。

## 构建与范围

本地 arm64 Release 构建通过，Info.plist 为 1.270.0-rc4 / 419，`codesign --verify --deep --strict` 通过。沿用 Apple Development 签名；未做对外发布、公证或 appcast 更新。

真实 Touch ID 授权与生产库失败注入未自动验收。未保存草稿仅在当前窗口内存中存活，退出前需完成重试保存。本次不包含 ZMODEM 上传实现修复。
