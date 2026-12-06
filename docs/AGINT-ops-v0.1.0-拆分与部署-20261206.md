# AGINT-ops v0.1.0 拆分与本机部署 — 20261206

## 结论

`agint-ops`（智进·生产运维）从 `agint-presets` v0.6.0 拆出为独立仓
`D:/DSH/agint-ops`（远端 `Anmulzhao/agint-ops`），bundle 身份 `@agint/ops`。
本机 desktop profile 已注册。**运行态未生效**：操作时 dsh 未运行，preset 与
bundle patch 在启动时加载，需启动一次才能看到「智进·生产运维」。

## 1. 拆分边界

| 项 | 迁出值 |
|---|---|
| 源仓 | `D:/DSH/agint-presets` v0.6.0 → v0.7.0（只剩 blockchain） |
| 新仓 | `D:/DSH/agint-ops`，VERSION v0.1.0 |
| npm 名 | `@agint/ops`（私有） |
| bundle 落地 | `$DSH_HOME/.agint-ops-bundle` |
| 备份目录 | `$DSH_HOME/.agint-ops-backups` |
| preset 目录 | `$DSH_HOME/.agent-presets/agint-ops`（路径不变，两端共用） |

## 2. 取哪份内容

取源仓快照。依据：拆分前 `diff -r` 源仓与部署位 14 个文件全等，
`agent.cordis.yml` 两边都是 601 行。与 v0.5.0 移出 investor 时「部署位比源仓新 51 行」
的情况不同，本次不存在取舍。

## 3. 部署证据

1. 新仓 `install/install.sh --all-profiles`：bundles 加 `@agint/ops`，
   dependencies 写 `link:D:/DSH/AGINT-date/.agint-ops-bundle`，junction 建成。
2. 旧仓 `install/install.sh --all-profiles`：`.agint-presets-bundle/cordis.patch.yml`
   只剩 blockchain 一条声明。
3. 单文件 patch 校验（两份都做）：`check-patch-yaml.mjs --file` PASS。
   ⚠️ 全量门禁读数仍是 14/14 —— 它不覆盖 `.agint-*-bundle`，见 K246。
4. `node bin/check-wiring.mjs`：PASS（0 硬缺口）。
5. 工具行 25 条全部命中 `../../.agint-bundle/plugins/`。
6. 部署位 `.agent-presets/agint-ops` 与新仓 `presets/agint-ops` 逐文件一致。

## 4. 待完成（需要人做）

启动一次 dsh，在 preset 列表确认「智进·生产运维」在，且没有重复条目。

## 5. 远端

GitHub 建仓时生成了 Initial commit（MIT LICENSE + 一行 README）。本地历史通过 rebase
骑在其上，README 取本地完整版，LICENSE 保留，`package.json` 的 license 改为 MIT 对齐。
