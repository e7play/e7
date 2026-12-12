# 上游同步日志

流程与冲突处理顺序见 [decoupling.md §3](decoupling.md)；脚本：`scripts/sync-upstreams.sh --rebase`（先打 `pre-rebase-<日期>` 标签、开 rerere，再逐仓库 rebase）。

分支模型：每个仓库 `main` = 上游镜像（只 fast-forward），`e7` = 集成分成，每月 rebase 一次。

## 已知的冲突热点（rebase 时按这个顺序处理）

1. `Cargo.lock` / `pnpm-lock.yaml` → 取上游，重新生成。
2. `web/packages/client/components/i18n/catalogs/**/messages.po` → 取上游，然后 `npx lingui extract --clean && npx lingui compile --typescript`，再补 zh-Hans / zh-Hant（2026-12-08 起两套都已 0 缺失；取上游会丢掉我们补的条目，需重新合并——建议只对 **有冲突的** .po 取上游，其余保留我们的版本）。ar / ca / sq / sv 各有 1–2 条上游的坏 ICU 复数（关键词被翻译），我们已修（见 decoupling.md §7）；取上游后若 compile 再报错，照 §7 的写法修。
3. 我们删掉的上游文件（四个仓库的 `.github/workflows/*`、desktop 的 Flathub 元数据 / `.github/build` / `.mise/tasks/assets`）→ 若上游改了它们，rebase 会报 modify/delete：继续删（`git rm`）。
4. 真正的代码冲突逐个解；解完把该文件从 decoupling.md §3.1 的热点列表挪走（挪进 e7 专属目录）。

## 日志

| 日期 | stoat main | web main | desktop main | deploy main | 冲突 | 处理 / 备注 |
|---|---|---|---|---|---|---|
| 2026-12-04 | 7d6ee0f8 | 07aa37bd | 3cda890 | 0c740a7 | — | 首次 fork 基线（e7 分支自此开始） |
