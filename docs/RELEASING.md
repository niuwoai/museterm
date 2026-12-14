# 发布质量检查与正式发布

## 入口分工

- `.github/workflows/release.yml` 是只读的 **Release Checks**，覆盖 PR、main、`v*` 标签与手动历史标签检查。
- 正式 archive、Developer ID 签名、公证、staple、DMG、OSS、Sparkle appcast 和 GitHub Release 由 `release-macos-app` 技能驱动 new83d 唯一发布引擎完成。
- CI 不创建或修改 GitHub Release，不构建安装包，不使用签名／公证／上传／npm 发布凭据。`npm.yml` 的独立手动 npm 发布不在本 workflow 范围内。

## 版本链

`scripts/check_release_versions.rb` 校验：

1. `AppVersion.swift` 恰有一个合法版本，采用稳定版或 `-rcN`（N 从 1 开始）。
2. pbxproj 中全部 `MARKETING_VERSION` 与 AppVersion 全等，不限定 target 数量。
3. 全部 `CURRENT_PROJECT_VERSION` 是相同的正整数。
4. CHANGELOG 第一个发布标题及该节 Build、PRODUCT_OVERVIEW 顶部版本和 Build、ARCHITECTURE 顶部版本均一致。正文历史版本不能冒充当前版本。
5. 必需元数据是检出目录中的普通 UTF-8 文件；不跟随指向目录外的元数据链接。

本地运行：

```bash
ruby scripts/test/release_versions_test.rb
```

```bash
ruby scripts/check_release_versions.rb --root . --report-dir reports/release-ci
```

输出 `report.json` 与 `report.md`。CI 同时写入 step summary 并上传报告 artifact，失败时返回非零状态。

## PR 与标签

- PR 的校验器和源代码均使用 PR head SHA，避免只校验合成合并树。
- 标签输入严格限制为 `v` 加项目版本；所有 Git 操作通过参数数组执行，标签不能注入 shell 命令。
- 标签须存在，HEAD 须等于其 peel 后的完整提交，源检出不得有修改或未跟踪文件。
- 使用事件提供的仓库默认分支和完整 Git 历史，确认标签提交已经合入默认分支；不依赖可能过时的 `origin/HEAD`。
- 轻量标签、带注释标签和 merge commit 均支持，校验的是标签提交本身的树。

## 手动验证已发布标签

新 workflow 先合入默认分支，再执行：

```bash
gh workflow run release.yml --ref main --field tag=v1.271.0
```

手动检查时，校验器与测试来自默认分支，目标源码单独检出到精确标签；不会执行旧标签中的脚本。因此即使旧标签尚不含校验脚本，也能检查其版本链和分支归属。

不指定 tag 时检查默认分支。不存在的标签、分支名、任意 SHA 或不匹配的版本均不能作为有效发布标签通过检查。

## 只读边界

Workflow 顶层权限仅为 `contents: read`，checkout 不保留凭据。Ruby 测试对发布命令、secret 引用、提升 job 权限与保留 checkout 凭据设置回归守卫。报告使用独立目录，不修改目标检出树；校验脚本不涉及用户数据、应用安装或正式产物替换。

已发布标签保持不可变。CI 改动进入新的候选提交，不覆盖现有正式安装包、appcast 或标签。
