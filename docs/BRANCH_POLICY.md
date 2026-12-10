# 分支策略

> 最后更新：2026-12-11

- **唯一提交目标：`main`**。功能、修复、文档与发布准备都通过 feature 分支 + Pull Request 合入 `main`。
- **`develop` 停止维护**：不再向 `develop` 提交或合并任何改动，也不再从 `develop` 向 `main` 合并；它只作为 `main` 的历史镜像保留。
- 需要对齐时，将 `develop` 快进到 `main`，不要反向把 `develop` 的变更合回 `main`。
- 发布 tag 只能指向已合入 `main` 的提交；版本号、CHANGELOG 与发布检查均以 `main` 为准。
- 例外：紧急回滚、仓库迁移等管理员操作，必须在 PR 或提交说明中记录原因。
