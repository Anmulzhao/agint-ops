#!/usr/bin/env bash
# 智进子 preset 卸载器 —— install.sh 的逆操作。只管 agint-ops 这一个 preset。
#
# ## 用法
#   ./install/uninstall.sh --all-profiles            # 摘掉所有注册过它的 profile
#   ./install/uninstall.sh --profile=web,desktop     # 指定多个
#   ./install/uninstall.sh --profile=web             # 只摘一个
#   ./install/uninstall.sh --all-profiles --keep-files # 只摘注册，保留 .agent-presets/ 里的文件
#   ./install/uninstall.sh --all-profiles --dry-run
#
# ## 顺序很重要
#   先摘 bundle 注册 → 再删软链 → 再删 bundle 实体 → 最后删 preset 文件。
#   反过来做的话，在 dsh 运行中删 bundle 实体，下一次热加载会读到一个
#   半截的 bundle 目录（patch 在、presets 没了），报错信息会指向完全无关的地方。
#
# ## 多 profile
#   preset 文件与 bundle 实体是**全局一份**，注册才是逐 profile 的。所以删文件
#   只需一次，而摘注册要对每个 profile 各做一遍。--all-profiles 会扫出所有
#   dsh.profile.bundles 里含本 bundle 的 profile。
#
# 不动母体 @agint/host 的任何东西。

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

DRY_RUN=0
KEEP_FILES=0
ALL_PROFILES=0
PROFILES=()

usage() {
  awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "${BASH_SOURCE[0]}"
}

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
    --profile=*)    add_profiles "${arg#*=}" ;;
    --all-profiles) ALL_PROFILES=1 ;;
    --profile)      echo "用 --profile=<名> 形式（多个用逗号）" >&2; exit 2 ;;
    --dry-run)      DRY_RUN=1 ;;
    --keep-files)   KEEP_FILES=1 ;;
    -h|--help)      usage; exit 0 ;;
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

if [ -n "${DSH_HOME:-}" ]; then
  case "$DSH_HOME" in
    file://*) die "DSH_HOME 不能是 file:// URL" ;;
  esac
  DSH_HOME="$(cd "$DSH_HOME" 2>/dev/null && pwd -P)" || die "DSH_HOME 不存在: $DSH_HOME"
else
  [ -d "$HOME/.dsh" ] || die "找不到 $HOME/.dsh"
  DSH_HOME="$(cd "$HOME/.dsh" && pwd -P)"
fi

PRESETS_DST="$DSH_HOME/.agent-presets"
BUNDLE_NAME="@agint/ops"
BUNDLE_DST="$DSH_HOME/.agint-ops-bundle"

profile_root()     { printf '%s' "$DSH_HOME/profiles/$1"; }
profile_manifest() { printf '%s' "$DSH_HOME/profiles/$1/package.json"; }
bundle_link()      { printf '%s/node_modules/%s' "$(profile_root "$1")" "$BUNDLE_NAME"; }

PRESET_IDS=(agint-ops)

# ── 目标 profile 解析 ───────────────────────────────────────────────────────
manifest_has_bundle() {
  python3 - "$1" "$BUNDLE_NAME" <<'PY' 2>/dev/null
import io, json, sys
try:
    data = json.loads(io.open(sys.argv[1], encoding='utf-8').read())
except Exception:
    sys.exit(1)
bundles = (data.get('dsh') or {}).get('profile', {}).get('bundles') or []
sys.exit(0 if sys.argv[2] in bundles else 1)
PY
}

if [ "$ALL_PROFILES" = "1" ]; then
  for d in "$DSH_HOME"/profiles/*/; do
    [ -d "$d" ] || continue
    m="$d/package.json"
    [ -f "$m" ] || continue
    if manifest_has_bundle "$m"; then
      PROFILES+=("$(basename "$d")")
    fi
  done
  if [ ${#PROFILES[@]} -eq 0 ]; then
    log "0/4 没有 profile 注册过 $BUNDLE_NAME，跳过摘注册"
  fi
fi

if [ ${#PROFILES[@]} -eq 0 ] && [ "$ALL_PROFILES" = "0" ]; then
  PROFILES=("web")
fi

# 去重
UNIQ_PROFILES=()
for p in ${PROFILES[@]+"${PROFILES[@]}"}; do
  case " ${UNIQ_PROFILES[*]-} " in
    *" $p "*) ;;
    *) UNIQ_PROFILES+=("$p") ;;
  esac
done
PROFILES=()
for p in ${UNIQ_PROFILES[@]+"${UNIQ_PROFILES[@]}"}; do
  PROFILES+=("$p")
done

# ── 1. 摘除 bundle 注册 ─────────────────────────────────────────────────────
log "1/4 摘除 bundle 注册（${PROFILES[*]:-无}）"
for p in ${PROFILES[@]+"${PROFILES[@]}"}; do
  manifest="$(profile_manifest "$p")"
  if [ ! -f "$manifest" ]; then
    warn "   [$p] profile 清单不存在，跳过：$manifest"
    continue
  fi
  if [ "$DRY_RUN" = "1" ]; then
    log "   [DRY] [$p] 从 dsh.profile.bundles 与 dependencies 移除 $BUNDLE_NAME"
    continue
  fi
  python3 - "$manifest" "$BUNDLE_NAME" "$p" <<'PY' || warn "摘除失败，请手工编辑 $manifest"
import io, json, sys

path, name, tag = sys.argv[1], sys.argv[2], sys.argv[3]
data = json.loads(io.open(path, encoding='utf-8').read())
profile = (data.get('dsh') or {}).get('profile') or {}
changed = []

bundles = profile.get('bundles')
if isinstance(bundles, list) and name in bundles:
    profile['bundles'] = [b for b in bundles if b != name]
    changed.append('bundles-')

deps = data.get('dependencies')
if isinstance(deps, dict) and name in deps:
    del deps[name]
    changed.append('deps-')

if changed:
    io.open(path, 'w', encoding='utf-8', newline='\n').write(
        json.dumps(data, ensure_ascii=False, indent=2) + '\n')
    print(f'   ✓ [{tag}] {name}: {" ".join(changed)}')
else:
    print(f'   ↻ [{tag}] {name}: 未注册，跳过')
PY
done

# ── 2. 删除 bundle 软链 ─────────────────────────────────────────────────────
log "2/4 删除 bundle 软链"
for p in ${PROFILES[@]+"${PROFILES[@]}"}; do
  link="$(bundle_link "$p")"
  if [ -L "$link" ]; then
    if [ "$DRY_RUN" = "1" ]; then
      log "   [DRY] [$p] rm $link"
    else
      rm -f "$link"
      log "   ✓ [$p] 删除 $link"
    fi
  else
    log "   ↻ [$p] 软链不存在，跳过"
  fi
done

log "3/4 删除 bundle 实体"
if [ -d "$BUNDLE_DST" ]; then
  if [ "$DRY_RUN" = "1" ]; then
    log "   [DRY] rm -rf $BUNDLE_DST"
  else
    rm -rf "$BUNDLE_DST"
    log "   ✓ 删除 $BUNDLE_DST"
  fi
else
  log "   ↻ 不存在，跳过"
fi

log "4/4 删除 preset 文件"
if [ "$KEEP_FILES" = "1" ]; then
  log "   ↻ --keep-files：保留 $PRESETS_DST/{${PRESET_IDS[*]// /,}}"
else
  for id in "${PRESET_IDS[@]}"; do
    dst="$PRESETS_DST/$id"
    if [ -d "$dst" ]; then
      if [ "$DRY_RUN" = "1" ]; then
        log "   [DRY] rm -rf $dst"
      else
        rm -rf "$dst"
        log "   ✓ 删除 $dst"
      fi
    else
      log "   ↻ $dst 不存在，跳过"
    fi
  done
fi

log ""
if [ "$DRY_RUN" = "1" ]; then
  log "dry-run 结束，未改动任何文件。"
else
  log "完成。重启 dsh 后这个 preset 会从列表里消失。"
  log "母体 @agint/host 未受影响（智进 主线 preset 照常可用）。"
fi
