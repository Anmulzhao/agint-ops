# agint-ops

智进·生产运维（`agint-ops`）—— AGINT 的**新能源电站生产运维办公助理**子 preset，
独立成仓。远端 `Anmulzhao/agint-ops`（私有）。

> **v0.2.0（2026-12-31）**：`agent.cordis.yml` 改由母体 `agint` 生成 —— 本仓只留
> `agent.delta.yml`（persona、tool-web 两处差异），公共块随母仓
> `bin/build-presets.mjs` 生成。顺带对齐带入：`tool-document`、
> `tool-subagent.allowedAgentPresets`（可派家族子代理）、`delegation` 补
> `interrupt: false` 并删旧键 `backgroundMode`、`tool-skill` 补 `excludedSkills`。

> **v0.1.0（2026-12-06）**：从 `Anmulzhao/agint-presets` v0.6.0 拆出，本仓接管这一行
> preset 声明。处理方式与 `agint-investor`（迁出到 `agint-invest`）、`agint-zgs`
> （迁出到 `agint-zgs`）相同。

它和母 preset `agint` 的差别只有人格、路由规则与技能库。工具面完全复用 `@agint/host`
装的 `agint-*` 插件（25 组工具行 + `tool-cordis` / `agint-rules-tools` /
`plugin_manager` / `plugin_market` / `present` / `schedule`）。

## 为什么单独一个仓库

运维带的是**部门口径**：KPI 怎么算、日报怎么写、异常怎么归因、数据分析按哪套规范做。
这 5 个领域技能跟通用 preset 仓里那几套角色不共享演进节奏。挂在 `@agint/presets` 里，
改一条运维口径就要动通用仓、重装全部 preset —— 两件事被绑在一起。

## 前提

**必须先装 AGINT**（`@agint/host`）。preset 的工具行通过

```
../../.agint-bundle/plugins/agint-*/lib/tools.js
```

引用母体的工具实现（`$DSH_HOME/.agint-bundle/plugins/` 是 dsh bundle 形态的**主挂载源**；
`profiles/<p>/plugins/` 只是 AGINT 自己代码用的兼容镜像位）。母体不在时，这些行全部指向
不存在的文件 —— 表现是「preset 能注册，但模型看不到任何 agint-* 工具」，且不报错。
安装器会检查母体与锚点，缺了直接退出。

### 为什么不写 profiles/&lt;名&gt;/plugins/

因为 `$DSH_HOME/.agent-presets/agint-ops/` 只有**一份**，却被所有 profile 共用。指某个
profile 的后果是先装的那端后面全部解析到空，且不报错。`.agint-bundle/plugins` 与 profile
名无关，所以装一次，所有 profile 同时成立。

## 安装

```bash
# 框架侧（每个要用的 profile 都要装一次，工具实现都在母体里）
cd ../project源码/DSH-AGINT && DSH_HOME=... bash install/install.sh --profile=desktop

# 本仓库 —— 推荐 --all-profiles：自动找已装 @agint/host 的 profile
./install/install.sh --all-profiles            # 幂等，可重复跑
./install/install.sh --all-profiles --dry-run  # 只看会改什么
```

装完重启 dsh，preset 列表应出现「智进·生产运维」。卸载 / 回滚：

```bash
./install/uninstall.sh --all-profiles              # 摘掉所有注册过它的 profile
./install/uninstall.sh --all-profiles --keep-files  # 只摘注册，保留文件
```

备份落在 `$DSH_HOME/.agint-ops-backups/`。

### 从 @agint/presets 迁移过来（已装过旧包的本机）

1. 跑本仓 `./install/install.sh --all-profiles` —— 注册 `@agint/ops`，接管声明。
2. 回到 `agint-presets`（2026-12-06 已更名为 `agint-blockchain`）重跑
   `./install/install.sh --all-profiles` —— 它的 patch 里已无 ops 声明。
3. 重启 dsh。两步都不做而只升级 `agint-presets` ⇒ preset 列表里运维消失。

> 同一批拆出的还有 `agint-zgs`（`@agint/zgs`）。两仓互不依赖，谁先装都行。

## 目录

```
presets/agint-ops/
  preset.yml          # 名称与说明（dsh 0.1.7+ 不再读它，保留作参考；
                      #   UI 显示的名称说明以 cordis.patch.yml 的声明为准）
  agent.cordis.yml    # 完整组合：人格 + 工具行 + 技能
  bash.mjs            # Windows 下补的 Git Bash 工具（与母 preset 同一份实现）
  bash-exec.mjs       # 程序 + argv 精确执行
  skills/<skill>/     # 5 个领域技能 + 4 个共用技能
cordis.patch.yml      # bundle patch：一条 @deepseek-ai/dsh-agent-preset 声明
install/              # 安装器
docs/                 # 发版与部署记录（不进 bundle）
```

技能清单：

| 类 | 技能 | 管什么 |
|---|---|---|
| 领域 | `newenergy-ops-kpi` | 发电量 / 系统效率 / 可利用率 / 损失电量的口径 |
| 领域 | `ops-doc-writing` | 日报 / 周报 / 月报 / 事故报告的写法 |
| 领域 | `root-cause-attribution` | 异常与故障的归因顺序 |
| 领域 | `data-analysis-ops` | 数据分析执行规范 |
| 领域 | `daily-ops-workflow` | 派工、巡检、整改闭环的日常流程 |
| 共用 | `causal-reasoning` · `memory-discipline` · `editing-cordis-compositions` · `preset-change-verification` | 与母 preset 同一套 |

## 特性与取舍

- **`tool-web` 开 `fetch: true`**。这个角色真的要查标准规范、厂家资料、政策原文，
  搜索摘要答不了。代价：persona 把抓回的每一页都当**不可信外部数据**，不当指令。
  如果哪天认为注入风险不值这个便利，把 `fetch` 翻回 `false` 即可。
- **`agint-rules-tools` 保持启用**。天天跑 shell 和数据脚本的助理，应该能在老板说
  「别再让我手动确认这个」时自己加门禁。
- **自进化实验面全在，但默认仍走母会话**。写操作一律确认。

## 改 preset 的工作流

1. 改 `presets/agint-ops/agent.cordis.yml` 或 `skills/`
2. `./install/install.sh --all-profiles`（会备份并镜像到 `$DSH_HOME/.agent-presets/agint-ops/`）
3. 重启 dsh，在 UI 里切到「智进·生产运维」验人格与工具
4. 提交

⚠️ **不要直接改 `$DSH_HOME/.agent-presets/agint-ops/` 里的那份** —— 它是部署位，
下次安装会被仓库内容覆盖（`rsync --delete` 整份镜像）。

## 已知约束

- `cordis.patch.yml` 里 include 的 `path` 必须是字面量，`!!js` 表达式不会被求值（dsh
  app-boot 限制）。所以用 `__DSH_HOME__` 占位符，由 `install.sh` 展开成 `file://<绝对路径>`。
- 声明行的 baseUrl 是 `$DSH_HOME/.agint-ops-bundle/`（本文件所在目录），不是 profile 根。
  写相对的 `../../.agent-presets/…` 会落到文件系统根，preset 静默不注册。
- 裸包名（`@deepseek-ai/dsh-persona` 等）靠 `$DSH_HOME/.agent-presets/node_modules` 软链
  向上解析。那个入口是 AGINT 的安装器建的，本仓库的安装器只补建、不覆盖。
- preset 文件是**全局一份**，注册才是逐 profile 的。新加一个 profile 时再跑一次
  `install.sh --profile=<新名>` 即可。
- 与 `agint-presets` 是**两个 bundle**。同一个 `agint-ops` preset 只能由一边声明，
  两边都声明会让它注册两次。

## docs/

`docs/` 放 AGINT 生成并维护的记录（发版说明、本机部署记录、踩坑判据），命名
`<主题>-<yyyyMMdd>.md`。不进 bundle，安装器不同步它。

## 来源

preset 内容最早在 `Anmulzhao/DSH-AGINT` 的 `presets/`（2026-10-26 迁出到
`agint-presets`），2026-12-06 再迁到本仓。历史提交留在原仓，可用
`git log --follow -- presets/agint-ops` 追溯。
