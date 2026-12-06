# docs/ — AGINT 产出物目录

本目录放 AGINT 生成并维护的记录。主仓 `Anmulzhao/DSH-AGINT` 与工作区 `D:/DSH/docs/`
都用同一套约定。

## 放什么

1. 发版说明。写版本、改动、提交号与远端状态。
2. 本机部署记录。写部署位、验收证据、运行态是否生效。
3. 踩坑与判据。写下一次跑安装器前必须复核的点。

## 命名

`<主题>-<yyyyMMdd>.md`。主题用中文，日期用 8 位数字。

## 不放什么

不放 preset 组合、工具行、技能正文。那些在 `presets/` 与 `cordis.patch.yml`，
是本包的功能内容。

## 与安装器的关系

本目录不进 bundle。`package.json` 的 `files` 不含 `docs/`。
`install/install.sh` 只同步 `presets/`、bundle patch 与 `package.json`。
改这里的文件不需要重启 dsh，也不需要重新部署。
