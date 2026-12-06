#!/usr/bin/env bash
# agint-ops 安装器 —— 把 智进·生产运维（agint-ops）这一个 preset 铺到 dsh 的
# preset 目录，并把本仓库注册成 profile 的一个 bundle。
#
# ## 为什么需要安装器（而不是 cp -r）
#
# 手工铺文件必然漏掉两件事，且每一件的失败表现都是「零报错但功能不对」：
#   1. dsh 0.1.7 起 preset 不再靠扫目录发现，必须在 composition 里声明。
#      只铺文件不注册 ⇒ preset 永远不出现在 UI 列表里。
#   2. bundle 不进 profile 的 dsh.profile.bundles ⇒ patch 在、软链在，
#      dsh 根本不加载它 ⇒ 装完像没装。
#
# ## 多 profile（web 端 / 桌面端）
#
# preset 文件只有一份（$DSH_HOME/.agent-presets/<id>/），却被**所有** profile
# 共用；而 bundle 注册是逐 profile 的。所以这里分成两件事：
#   · 工具行 —— 锚定 ../../.agint-bundle/plugins/（bundle 主挂载源），与 profile
#     名无关。以前按 --profile 改写工具行，装 web 再装 desktop 会把前一个端的
#     工具全部指空，且一行报错都没有。现在装一次，两个端同时成立。
#   · bundle 注册 —— 对**每个**要用的 profile 各注册一次。web 与桌面端用的是
#     不同 profile，所以两个都要注册，见 --profile=a,b / --all-profiles。
#
# ## 用法
#   ./install/install.sh --all-profiles            # 自动找已装 @agint/host 的 profile（推荐）
#   ./install/install.sh --profile=web,desktop     # 指定多个
#   ./install/install.sh --profile=web             # 只装一个（默认）
#   ./install/install.sh --all-profiles --dry-run
#   ./install/install.sh --help
#
# ## 前提
#   @agint/host 必须已装到每个目标 profile —— 本 preset 的工具实现全在它
#   里面。本脚本会逐个检查，缺了直接退出而不是装出一个「能注册但没工具」的空壳。
#   工具的**文件**从 $DSH_HOME/.agint-bundle/plugins/ 取（bundle 主挂载源），所以
#   还必须先跑过一次 AGINT 的 install.sh。
#
# ## 备份
#   $DSH_HOME/.agint-ops-backups/{presets,bundle}-TS.tar.gz + profile-manifest-<名>-TS.tar.gz
#   卸载/回滚见 install/uninstall.sh

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

DRY_RUN=0
ALL_PROFILES=0
PROFILES=()

usage() {
  awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "${BASH_SOURCE[0]}"
}

# --profile=a,b 与 --profile=a --profile=b 都接受
add_profiles() {
  local raw="$1" part
  IFS=',' read -ra _parts <<< "$raw"
  for part in "${_parts[@]}"; do
    part="${part#"${part%%[![:space:]]*}"}"
    part="${part%"${part##*[![:space:]]}"}"
    [ -n "$part" ] && PROFILES+=("$part")
  done
}

for arg in "$@"; do
  case "$arg" in
    --profile=*)   add_profiles "${arg#*=}" ;;
    --all-profiles) ALL_PROFILES=1 ;;
    --profile)     echo "用 --profile=<名> 形式（多个用逗号：--profile=web,desktop）" >&2; exit 2 ;;
    --dry-run)     DRY_RUN=1 ;;
    -h|--help)     usage; exit 0 ;;
    *) echo "未知参数: $arg（--help 看用法）" >&2; exit 2 ;;
  esac
done

for p in ${PROFILES[@]+"${PROFILES[@]}"}; do
  case "$p" in
    ''|*[!A-Za-z0-9._-]*) echo "profile 名不合法: $p" >&2; exit 2 ;;
  esac
done

log()  { echo "[AGINT-OPS] $*"; }
warn() { echo "[AGINT-OPS] ! $*" >&2; }
die()  { echo "[AGINT-OPS] ✗ $*" >&2; exit 1; }

# 建立 bundle 链接。Windows 下 `ln -s` 需要管理员权限或开发者模式，常见报错
# "Operation not permitted"。junction 不需要权限，Node 的模块解析认它。
# 2026-11-30 加：漏了这一步的表现是——包目录、patch 都在，dsh 启动时
# 报 `cannot resolve profile bundle`，并把它从 dsh.profile.bundles 里摘掉。
make_bundle_link() {
  local target="$1" link="$2"
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
      python3 - "$target" "$link" <<'PY'
import subprocess, sys
target, link = sys.argv[1].replace('/', '\\'), sys.argv[2].replace('/', '\\')
r = subprocess.run(['cmd', '/c', 'mklink', '/J', link, target], capture_output=True)
if r.returncode != 0:
    # cmd 的输出是 GBK，不能按 utf-8 解
    sys.stderr.write((r.stderr or r.stdout).decode('gbk', 'replace').strip() + '\n')
    sys.exit(1)
PY
      ;;
    *)
      ln -s "$target" "$link"
      ;;
  esac
}

# ── 路径解析 ────────────────────────────────────────────────────────────────
# DSH_HOME 只接受纯绝对路径（resolveDshHome 没有 file:// 分支）。这里也一样：
# 设了环境变量就认，没设就回退 ~/.dsh（它可能是指向真实数据目录的软链，
# 用 pwd -P 取真身，避免把部署写进软链两端不一致的状态）。
if [ -n "${DSH_HOME:-}" ]; then
  case "$DSH_HOME" in
    file://*) die "DSH_HOME 不能是 file:// URL，要纯绝对路径（当前：$DSH_HOME）" ;;
  esac
  DSH_HOME="$(cd "$DSH_HOME" 2>/dev/null && pwd -P)" || die "DSH_HOME 不存在: $DSH_HOME"
else
  [ -d "$HOME/.dsh" ] || die "找不到 $HOME/.dsh —— 先让 dsh 启动一次以初始化数据目录，或设置 DSH_HOME"
  DSH_HOME="$(cd "$HOME/.dsh" && pwd -P)"
fi

# ── Windows/MSYS 路径规范化（2026-11-30 加）──────────────────────────────────
# git bash 的 `pwd -P` 返回 `/d/DSH/...`，而 bundle patch 里必须写
# `file://D:/DSH/...`。dsh 不认 MSYS 路径。漏这一步的表现是：
# patch 写进去、bundle 注册了、preset 列表里却没有，且零报错。
case "$DSH_HOME" in
  /[A-Za-z]/?*)
    _drive="$(printf '%s' "$DSH_HOME" | cut -c2 | tr '[:lower:]' '[:upper:]')"
    DSH_HOME="${_drive}:$(printf '%s' "$DSH_HOME" | cut -c3-)"
    log "   · DSH_HOME 规范化 → $DSH_HOME"
    ;;
esac

PRESETS_SRC="$REPO_ROOT/presets"
PRESETS_DST="$DSH_HOME/.agent-presets"

# 工具行的锚点：bundle 主挂载源的**相对**写法。preset 目录是
# $DSH_HOME/.agent-presets/<id>/，两个 .. 正好回到 $DSH_HOME。
ANCHOR_REL="../../.agint-bundle/plugins"
ANCHOR_ABS="$DSH_HOME/.agint-bundle/plugins"

BUNDLE_NAME="@agint/ops"
BUNDLE_DST="$DSH_HOME/.agint-ops-bundle"
BUNDLE_PATCH_SRC="$REPO_ROOT/cordis.patch.yml"
BUNDLE_PATCH_DST="$BUNDLE_DST/cordis.patch.yml"
BACKUP_DIR="$DSH_HOME/.agint-ops-backups"
TS="$(date +%Y%m%d-%H%M%S)"

profile_root()     { printf '%s' "$DSH_HOME/profiles/$1"; }
profile_manifest() { printf '%s' "$DSH_HOME/profiles/$1/package.json"; }
bundle_link()      { printf '%s/node_modules/%s' "$(profile_root "$1")" "$BUNDLE_NAME"; }

[ -d "$PRESETS_SRC" ] || die "preset 源缺失: $PRESETS_SRC"

# ── 0. 目标 profile 解析与前置检查 ──────────────────────────────────────────
log "0/6 前置检查"

if [ "$ALL_PROFILES" = "1" ]; then
  for d in "$DSH_HOME"/profiles/*/; do
    [ -d "$d" ] || continue
    name="$(basename "$d")"
    [ -f "$d/package.json" ] || continue
    # 只认真的装了母体的 profile —— 空 profile 注册 bundle 会装出空壳
    [ -d "$d/plugins/agint-memory" ] || continue
    PROFILES+=("$name")
  done
fi

if [ ${#PROFILES[@]} -eq 0 ]; then
  warn "没给 --profile，也没找到已装 @agint/host 的 profile —— 回退 web"
  PROFILES=("web")
fi

# 去重：--all-profiles 与 --profile 同时给时会有交集
UNIQ_PROFILES=()
for p in "${PROFILES[@]}"; do
  case " ${UNIQ_PROFILES[*]-} " in
    *" $p "*) ;;
    *) UNIQ_PROFILES+=("$p") ;;
  esac
done
PROFILES=("${UNIQ_PROFILES[@]}")

missing_profile=""
missing_mother=""
for p in "${PROFILES[@]}"; do
  root="$(profile_root "$p")"
  [ -f "$root/package.json" ] || { missing_profile="$missing_profile $p"; continue; }
  for plug in agint-memory agint-wiki agint-cron; do
    [ -d "$root/plugins/$plug" ] || missing_mother="$missing_mother $p:$plug"
  done
done

if [ -n "$missing_profile" ]; then
  echo "[AGINT-OPS] ✗ 目标 profile 不存在或未初始化：$missing_profile" >&2
  echo "[AGINT-OPS]   现有 profile：" >&2
  for d in "$DSH_HOME"/profiles/*/; do
    [ -f "$d/package.json" ] && basename "$d" | sed 's/^/[AGINT-OPS]     /' >&2
  done
  echo "[AGINT-OPS]   桌面端若还没建过 profile，先启动一次桌面端让 dsh 初始化它" >&2
  exit 1
fi

if [ -n "$missing_mother" ]; then
  echo "[AGINT-OPS] ✗ 母体未就位（缺$missing_mother）" >&2
  echo "[AGINT-OPS]   先装 @agint/host：AGINT 仓库的 install/install.sh --profile=<名>" >&2
  echo "[AGINT-OPS]   每个要用的 profile 都要装一次 —— 子 preset 的工具实现全在母体里" >&2
  exit 1
fi
log "   ✓ 母体 @agint/host 已就位（${PROFILES[*]}）"

# 工具行锚点必须存在：它是 bundle 主挂载源，由 AGINT 安装器铺出来
[ -d "$ANCHOR_ABS" ] || {
  echo "[AGINT-OPS] ✗ 找不到工具锚点：$ANCHOR_ABS" >&2
  echo "[AGINT-OPS]   它由 AGINT 的 install.sh 铺出（步骤 2.5 镜像到部署位）。" >&2
  echo "[AGINT-OPS]   先装 @agint/host 再来。当前 $DSH_HOME/.agint-bundle 内容：" >&2
  ls -1 "$DSH_HOME/.agint-bundle" 2>/dev/null | sed 's/^/[AGINT-OPS]     /' >&2
  exit 1
}
log "   ✓ 工具锚点存在（.agint-bundle/plugins）"

if [ "$DRY_RUN" = "1" ]; then
  log "   [DRY] DSH_HOME=$DSH_HOME  profiles=${PROFILES[*]}  bundle=$BUNDLE_NAME"
fi

# ── 备份 ────────────────────────────────────────────────────────────────────
backup_path() {
  local tag="$1" src="$2"
  [ -e "$src" ] || return 0
  if [ "$DRY_RUN" = "1" ]; then
    log "   [DRY] 备份 $src → $BACKUP_DIR/$tag-$TS.tar.gz"
    return 0
  fi
  mkdir -p "$BACKUP_DIR"
  # Windows/MSYS 下 tar 把 `D:/...` 解析成 `host:path`，报
  # "Cannot connect to D:" 并静默失败（stderr 被丢弃）。--force-local 强制按本地路径。
  _TAR_FLAGS="-czf"
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) _TAR_FLAGS="--force-local -czf" ;;
  esac
  tar $_TAR_FLAGS "$BACKUP_DIR/$tag-$TS.tar.gz" -C "$(dirname "$src")" "$(basename "$src")" 2>/dev/null \
    || warn "备份失败（继续）：$src"
  log "   ✓ 备份 $tag → $BACKUP_DIR/$tag-$TS.tar.gz"
}

# ── 1. 同步 presets ─────────────────────────────────────────────────────────
log "1/6 同步 presets → $PRESETS_DST"
mkdir -p "$PRESETS_DST"
for src in "$PRESETS_SRC"/*/; do
  [ -d "$src" ] || continue
  name="$(basename "$src")"
  dst="$PRESETS_DST/$name"
  backup_path "preset-$name" "$dst"
  if [ "$DRY_RUN" = "1" ]; then
    log "   [DRY] sync $src → $dst"
    continue
  fi
  if command -v rsync >/dev/null 2>&1; then
    mkdir -p "$dst"
    # --delete 让 dst 完全镜像 src：仓库里删掉的旧技能不会在部署位残留
    rsync -a --no-links --delete \
      --exclude='.git/' --exclude='node_modules/' --exclude='*.bak-*' \
      "$src" "$dst" || die "rsync 失败: $src → $dst"
  else
    rm -rf "$dst"
    cp -a "$src" "$dst"
  fi
  log "   ✓ $name"
done

# ── 2. 工具行锚定并逐条核验 ─────────────────────────────────────────────────
# 必须在步骤 1 之后：步骤 1 的 --delete 会把部署位整份镜像回模板，先改会被覆盖。
#
# 旧版本按 --profile 把工具行改成 profiles/<名>/plugins/，多端场景下后装的端会
# 把先装的端指空。这里统一锚到 bundle 主挂载源，并顺带把历史部署里的旧写法
# 迁移过来（幂等：已经是新写法的文件不会被改动）。
log "2/6 工具行锚定 $ANCHOR_REL（profile 无关）"
if [ "$DRY_RUN" = "1" ]; then
  log "   [DRY] 把 profiles/*/plugins 统一改为 $ANCHOR_REL，并逐条核验目标存在"
else
  python3 - "$PRESETS_DST" "$DSH_HOME" <<'PY' || die "工具行锚定/核验未通过"
import glob, os, re, sys

presets_dst, dsh_home = sys.argv[1], sys.argv[2]
ids = ('agint-ops',)
legacy = re.compile(r'\.\./\.\./profiles/[A-Za-z0-9._-]+/plugins/')
anchor = '../../.agint-bundle/plugins/'
row = re.compile(r'^\s*name:\s*(\.\./\.\./\.agint-bundle/plugins/\S+)\s*$', re.M)

rewritten = checked = 0
missing = []
for pid in ids:
    path = os.path.join(presets_dst, pid, 'agent.cordis.yml')
    if not os.path.isfile(path):
        print(f'   ✗ 缺 {path}', file=sys.stderr)
        sys.exit(1)
    text = open(path, encoding='utf-8').read()
    new_text, n = legacy.subn(anchor, text)
    if n:
        open(path, 'w', encoding='utf-8', newline='').write(new_text)
        text = new_text
    rewritten += n

    # 逐条核验：工具行的相对路径以 preset 目录为基准
    base = os.path.join(dsh_home, '.agent-presets', pid)
    hit = 0
    for rel in row.findall(text):
        target = os.path.normpath(os.path.join(base, rel))
        hit += 1
        checked += 1
        if not os.path.isfile(target):
            missing.append((pid, rel, target))
    note = f'（迁移 {n} 行旧写法）' if n else ''
    print(f'   ✓ {pid}: {hit} 行工具指向 bundle 主挂载源{note}')

if missing:
    print(f'   ✗ {len(missing)} 个工具目标不存在：', file=sys.stderr)
    for pid, rel, target in missing:
        print(f'      {pid}: {rel}\n        → {target}', file=sys.stderr)
    print('   AGINT 侧插件没铺全，重跑 AGINT 的 install.sh 再来。', file=sys.stderr)
    sys.exit(1)

print(f'   ✓ 共 {checked} 行全部命中（迁移旧写法 {rewritten} 行）')
PY
fi

# ── 3. 裸包名解析入口 ───────────────────────────────────────────────────────
# include 会把子条目 baseUrl 设成 .agent-presets/<id>/，preset 里的裸包名
# （@deepseek-ai/dsh-persona 等）从那里向上找 node_modules。入口不在 ⇒ 官方
# 插件行全部 never started ⇒ UI 只显示「加载失败」，真实原因不落日志。
# AGINT 的安装器会建它；这里只补建，不覆盖。
log "3/6 裸包名解析入口"
RESOLVE_ENTRY="$PRESETS_DST/node_modules"
DSH_NODE_MODULES=""
for cand in \
  "$(dirname "$(dirname "$(command -v dsh 2>/dev/null || echo /nonexistent)")")/lib/node_modules/@deepseek-ai/dsh/node_modules" \
  "$HOME/.nvm/versions/node/"*/lib/node_modules/@deepseek-ai/dsh/node_modules; do
  [ -d "$cand" ] && { DSH_NODE_MODULES="$cand"; break; }
done

if [ -e "$RESOLVE_ENTRY" ] || [ -L "$RESOLVE_ENTRY" ]; then
  log "   ↻ 已存在：$RESOLVE_ENTRY"
elif [ -z "$DSH_NODE_MODULES" ]; then
  warn "找不到 dsh 的 node_modules，跳过（若 preset 显示「加载失败」需手工补："
  warn "  ln -s <dsh>/node_modules $RESOLVE_ENTRY ）"
elif [ "$DRY_RUN" = "1" ]; then
  log "   [DRY] ln -s $DSH_NODE_MODULES $RESOLVE_ENTRY"
else
  ln -s "$DSH_NODE_MODULES" "$RESOLVE_ENTRY"
  log "   ✓ $RESOLVE_ENTRY → $DSH_NODE_MODULES"
fi

# ── 4. bundle patch ─────────────────────────────────────────────────────────
log "4/6 部署 bundle patch → $BUNDLE_DST"
if [ "$DRY_RUN" = "1" ]; then
  log "   [DRY] cp $BUNDLE_PATCH_SRC → $BUNDLE_PATCH_DST 并展开 __DSH_HOME__"
else
  mkdir -p "$BUNDLE_DST"
  cp -f "$BUNDLE_PATCH_SRC" "$BUNDLE_PATCH_DST" || die "bundle patch 复制失败"
  cp -f "$REPO_ROOT/package.json" "$BUNDLE_DST/package.json" || die "package.json 复制失败"
  python3 - "$BUNDLE_PATCH_DST" "$DSH_HOME" <<'PY'
import re, sys
path, home = sys.argv[1], sys.argv[2].rstrip('/')
text = open(path, encoding='utf-8').read()
# 只替换 `path:` 键上的占位符 —— 注释里也出现 __DSH_HOME__（举例说明旧写法），
# 那些是文档，替换掉会让注释指向与自身描述不符的路径。
pattern = re.compile(r'(^\s*path:\s*)__DSH_HOME__', re.M)
new_text, n = pattern.subn(lambda m: m.group(1) + 'file://' + home, text)
if n == 0:
    print('   ! 没有 path: 行含 __DSH_HOME__，未改动')
    sys.exit(0)
open(path, 'w', encoding='utf-8', newline='').write(new_text)
print(f'   ✓ 展开 __DSH_HOME__ → file://{home}（{n} 处 preset include 路径）')
PY
fi

# ── 5. 注册 bundle 到每个 profile 的清单 ────────────────────────────────────
# ⛔ 少这一步：bundle 目录在、patch 在，dsh 根本不加载 —— 现象是「装完像没装」
#    且没有任何报错。dependencies 那一项也不是冗余：dsh 的 plugin_manager 每次
#    装/卸 bundle 都在 profile 目录跑 pnpm，pnpm 会剪掉没声明的包。
#
# preset 文件是全局一份，但「哪些 profile 会用这套 preset」由这里决定：
# 只注册到 web 的话，桌面端启动时压根不加载本 bundle，preset 列表里也看不到。
log "5/6 注册 bundle 到 profile 清单（${PROFILES[*]}）"
for p in "${PROFILES[@]}"; do
  manifest="$(profile_manifest "$p")"
  if [ "$DRY_RUN" = "1" ]; then
    log "   [DRY] $p: $BUNDLE_NAME → dsh.profile.bundles + dependencies"
    continue
  fi
  backup_path "profile-manifest-$p" "$manifest"
  python3 - "$manifest" "$BUNDLE_NAME" "link:$BUNDLE_DST" "$p" <<'PY' || die "profile 清单注册失败（$p）"
import io, json, sys

path, name, spec, tag = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
data = json.loads(io.open(path, encoding='utf-8').read())
profile = data.setdefault('dsh', {}).setdefault('profile', {})
changed = []

bundles = profile.get('bundles')
if bundles is None:
    profile['bundles'] = [name]
    changed.append('bundles+')
elif not isinstance(bundles, list):
    print(f'   ✗ [{tag}] dsh.profile.bundles 不是数组（{type(bundles).__name__}），拒绝改写', file=sys.stderr)
    sys.exit(1)
elif name not in bundles:
    # 追加末尾 = 优先级最低；官方 bundle 与 @agint/host 都在前面
    bundles.append(name)
    changed.append('bundles+')

deps = data.setdefault('dependencies', {})
if not isinstance(deps, dict):
    print(f'   ✗ [{tag}] dependencies 不是对象（{type(deps).__name__}），拒绝改写', file=sys.stderr)
    sys.exit(1)
if deps.get(name) != spec:
    deps[name] = spec
    changed.append('deps=')

if changed:
    io.open(path, 'w', encoding='utf-8', newline='\n').write(
        json.dumps(data, ensure_ascii=False, indent=2) + '\n')
    print(f'   ✓ [{tag}] {name}: {" ".join(changed)}')
else:
    print(f'   ↻ [{tag}] {name}: 已注册，跳过')
PY
done

# ── 6. 软链 ────────────────────────────────────────────────────────────────
# dsh 解析 bundle 只认 profile 下的 node_modules/<name>；实体放别处时这必须是软链。
log "6/6 建立 bundle 软链"
for p in "${PROFILES[@]}"; do
  link="$(bundle_link "$p")"
  if [ "$DRY_RUN" = "1" ]; then
    log "   [DRY] ln -s $BUNDLE_DST $link"
    continue
  fi
  mkdir -p "$(dirname "$link")"
  if [ -L "$link" ]; then
    rm -rf "$link"
  elif [ -e "$link" ]; then
    warn "[$p] $link 是实体目录（不是软链），保留不动；若要改建软链请先自行移走"
    continue
  fi
  if make_bundle_link "$BUNDLE_DST" "$link"; then
    log "   ✓ [$p] $link → $BUNDLE_DST"
  else
    warn "[$p] 建链接失败：$link"
    warn "   preset 注册了但 dsh 解析不到，启动时会被从 bundles 摘掉。"
    warn "   手工补：mklink /J \"$link\" \"$BUNDLE_DST\""
  fi
done

# ── 装后静态校验 ────────────────────────────────────────────────────────────
if [ "$DRY_RUN" = "1" ]; then
  log ""
  log "dry-run 结束，未写入任何文件。"
  exit 0
fi

log ""
log "静态校验"
fail=0
for id in agint-ops; do
  f="$PRESETS_DST/$id/agent.cordis.yml"
  [ -f "$f" ] || { warn "缺 $f"; fail=1; }
done
python3 - "$BUNDLE_PATCH_DST" "$DSH_NODE_MODULES" <<'PY' || fail=1
import os, subprocess, sys
try:
    import yaml
except ImportError:
    yaml = None
if yaml is not None:
    try:
        yaml.safe_load(open(sys.argv[1], encoding='utf-8'))
        print('   ✓ bundle patch YAML 可解析（pyyaml）')
    except Exception as e:
        print(f'   ✗ bundle patch YAML 解析失败: {e}', file=sys.stderr)
        sys.exit(1)
    sys.exit(0)

# 系统 python 没 pyyaml 是常态（Debian/Ubuntu 默认不带）。别静默跳过 ——
# 退回 dsh 自带的 yaml 包，用它解析同一份文件。
node_modules = sys.argv[2]
if not node_modules:
    print('   ! 既无 pyyaml 也定位不到 dsh 的 node_modules，跳过 YAML 校验')
    sys.exit(0)
code = ("const fs=require('fs');const YAML=require('yaml');"
        "YAML.parse(fs.readFileSync(process.argv[1],'utf8'));")
env = dict(os.environ)
env['NODE_PATH'] = node_modules
r = subprocess.run(['node', '-e', code, sys.argv[1]],
                   env=env, capture_output=True, text=True)
if r.returncode == 0:
    print('   ✓ bundle patch YAML 可解析（dsh 自带 yaml）')
else:
    print(f'   ✗ bundle patch YAML 解析失败: {(r.stderr or "").strip()}', file=sys.stderr)
    sys.exit(1)
PY
for p in "${PROFILES[@]}"; do
  python3 - "$(profile_manifest "$p")" "$BUNDLE_NAME" "$p" <<'PY' || fail=1
import io, json, sys
data = json.loads(io.open(sys.argv[1], encoding='utf-8').read())
bundles = (data.get('dsh', {}).get('profile', {}) or {}).get('bundles') or []
name, tag = sys.argv[2], sys.argv[3]
print(f'   {"✓" if name in bundles else "✗"} [{tag}] dsh.profile.bundles 含 {name}')
sys.exit(0 if name in bundles else 1)
PY
done
# 工具行最终指向必须真的存在 —— 这是「装完能注册但没工具」的最后一道闸
python3 - "$PRESETS_DST" "$DSH_HOME" <<'PY' || fail=1
import os, re, sys
presets_dst, dsh_home = sys.argv[1], sys.argv[2]
row = re.compile(r'^\s*name:\s*(\.\./\.\./\.agint-bundle/plugins/\S+)\s*$', re.M)
bad = 0
for pid in ('agint-ops',):
    base = os.path.join(dsh_home, '.agent-presets', pid)
    text = open(os.path.join(base, 'agent.cordis.yml'), encoding='utf-8').read()
    rows = row.findall(text)
    miss = [r for r in rows if not os.path.isfile(os.path.normpath(os.path.join(base, r)))]
    if miss:
        bad += len(miss)
        print(f'   ✗ {pid}: {len(miss)} 个工具目标缺失', file=sys.stderr)
print(f'   {"✗" if bad else "✓"} 工具行目标全部存在')
sys.exit(1 if bad else 0)
PY
[ "$fail" = "0" ] || die "装后校验未通过"

log ""
log "完成。以下 profile 已注册：${PROFILES[*]}"
log "启动任一端的 dsh 都应能在 preset 列表看到："
log "  智进·生产运维（agint-ops）"
log "工具行与 profile 名无关（锚 .agint-bundle/plugins），两端共用同一份 preset 文件。"
join_comma() { local IFS=','; printf '%s' "$*"; }
log "卸载：$(dirname "${BASH_SOURCE[0]}")/uninstall.sh --profile=$(join_comma "${PROFILES[@]}")"
