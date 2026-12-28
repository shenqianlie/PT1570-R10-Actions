#!/bin/bash
# PT1570 两机型共用 CI helper：缓存键/恢复准备/编译并行度/错误诊断/包闭包检查。
# 合并原 wb-build-common.sh 的 check-packages，消除两份重复的 emit/jobs/diagnose。
# Usage:
#   BOARD=pt1570-r10 bash scripts/wb-cache.sh key ROOT
#   BOARD=pt1570-r10 bash scripts/wb-cache.sh prepare ROOT
#   BOARD=pt1570-r10 bash scripts/wb-cache.sh jobs ROOT
#   BOARD=pt1570-r10 bash scripts/wb-cache.sh check-packages ROOT PROFILE
#   BOARD=pt1570-r10 bash scripts/wb-cache.sh diagnose LOG
#   BOARD=pt1570-r10 bash scripts/wb-cache.sh stats ROOT
set -e

CMD="${1:-}"; shift || true
ROOT="${1:-.}"; shift || true

emit() {
  printf '%s=%s\n' "$1" "$2"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s=%s\n' "$1" "$2" >> "$GITHUB_OUTPUT"
  fi
}

case "$CMD" in
  key)
    BOARD="${BOARD:-board}"
    B=$(printf '%s' "$BOARD" | tr -c 'A-Za-z0-9._-' '-' | sed 's/-*$//')
    SRC_HASH="${SOURCE_HASH:-unknown}"
    ASSET_HASH="${ASSET_HASH:-unknown}"
    S="${SRC_HASH:0:12}"
    A="${ASSET_HASH:0:12}"
    emit KEY "wb-${B}-build-${S}-${A}"
    emit PREFIX "wb-${B}-build-${S}-"
    emit CCACHE_KEY "wb-${B}-ccache-${S}-${A}"
    emit CCACHE_PREFIX "wb-${B}-ccache-${S}-"
    WEEK=$(date -u +%Y%W)
    emit DL_KEY "wb-${B}-dl-${WEEK}"
    emit DL_PREFIX "wb-${B}-dl-"
    ;;

  prepare)
    # actions/cache restores files only. Freshly checked-out source has "now"
    # mtimes while cached OpenWrt stamps are older, so make rebuilds the
    # toolchain even on a cache hit. Age source mtimes, then refresh stamps.
    OLD="2020-01-01 00:00:00 UTC"
    find "$ROOT" \
         -path "$ROOT/.git" -prune -o \
         -path "$ROOT/build_dir" -prune -o \
         -path "$ROOT/staging_dir" -prune -o \
         -path "$ROOT/.ccache" -prune -o \
         -path "$ROOT/dl" -prune -o \
         -path "$ROOT/bin" -prune -o \
         -path "$ROOT/tmp" -prune -o \
         -type f -exec touch -d "$OLD" {} + 2>/dev/null || true

    find "$ROOT/build_dir" "$ROOT/staging_dir" \
         -type f \( -name '.*' -o -name '*stamp*' -o -name '.built' \
                    -o -name '.prepared' -o -name '.configured' \
                    -o -name '.compiled' -o -name '.installed' \) \
         -exec touch {} + 2>/dev/null || true

    # FIX 2026-12-03 run#64: a cache saved by a failed run can carry toolchain
    # stamps but no musl headers, so make skips header install and libgcc dies
    # with "stdio.h: No such file or directory". Drop toolchain stamps when
    # headers are missing so make rebuilds that component from scratch.
    HDR_OK=0
    for d in "$ROOT"/staging_dir/toolchain-*/aarch64-openwrt-linux-musl/include \
             "$ROOT"/staging_dir/toolchain-*/aarch64-openwrt-linux-musl/sys-include; do
      [ -f "$d/stdio.h" ] && HDR_OK=1
    done
    if [ "$HDR_OK" -eq 0 ]; then
      echo "  WARNING: cached toolchain has no musl headers; rebuilding toolchain"
      # Removing only stamps is not enough: the cached gcc source tree is
      # already patched, so re-running patch would fail. Drop the whole
      # toolchain build/staging dirs and let make rebuild from pristine dl/.
      rm -rf "$ROOT"/build_dir/toolchain-* "$ROOT"/staging_dir/toolchain-*
    fi

    # FIX 2026-11-26: a restored toolchain cache carries the pristine
    # toolchain/info.mk template with "GCC_VERSION=unknown". Normally
    # Host/SetToolchainInfo rewrites it during a real toolchain build, but
    # when the cache hit + stamp refresh makes make skip that build, the
    # literal "unknown" survives. package/libs/toolchain then emits
    # libgcc1-unknown-r5.apk and apk mkpkg rejects the invalid version:
    #   ERROR: info field 'version' has invalid value: package version is invalid
    # Re-materialize the real version from .config on every build (idempotent).
    GCCV=""
    if [ -f "$ROOT/.config" ]; then
      GCCV=$(sed -n 's/^CONFIG_GCC_VERSION="\([^"]*\)".*/\1/p' "$ROOT/.config" | head -n1)
    fi
    if [ -n "$GCCV" ]; then
      for imk in "$ROOT"/staging_dir/toolchain-*/info.mk; do
        [ -f "$imk" ] || continue
        sed -i "s|^GCC_VERSION=.*|GCC_VERSION=$GCCV|" "$imk"
        echo "  fixed toolchain info.mk GCC_VERSION=$GCCV ($imk)"
      done
    else
      echo "  WARNING: CONFIG_GCC_VERSION not found in .config; info.mk left as-is"
    fi

    mkdir -p "$ROOT/tmp" "$ROOT/.ccache"
    echo 1 > "$ROOT/tmp/.build"
    echo "cache prepared: source mtimes aged, cached stamps refreshed, toolchain info.mk synced"
    ;;

  jobs)
    awk -v p="$(nproc)" '/^MemAvailable:/{m=int($2/2097152)+1}
      END{n=(m<p?m:p); if(n<1)n=1; print n}' /proc/meminfo
    ;;

  diagnose)
    LOG="${1:-}"
    if [ ! -f "$LOG" ]; then
      echo "::warning::build log $LOG missing"
      exit 0
    fi
    FAILED_SUB=$(grep -oE 'ERROR: [^ ]+ failed to build' "$LOG" \
      | tail -1 | sed 's/^ERROR: //; s/ failed to build$//' || true)
    if [ -n "$FAILED_SUB" ]; then
      emit FAILED_SUB "$FAILED_SUB"
      echo "::error::build failed in $FAILED_SUB (rerunning that target with V=s)"
    fi
    echo "::group::candidate error lines"
    grep -nE '(^|[[:space:]])(ERROR:|error:|\*\*\* .*Error [0-9]+|make(\[[0-9]+\])?: \*\*\*)|unable to select packages|no such package|Image too big|not found' \
      "$LOG" | tail -40 || echo '(no ERROR/Error line matched)'
    echo "::endgroup::"
    ;;

  check-packages)
    PROFILE="${1:-youhua_pt1570_h10_cu_2p5g}"
    TI="$ROOT/tmp/.targetinfo"
    if [ ! -f "$TI" ]; then
      echo "::error::missing $TI -- defconfig did not run successfully"
      exit 1
    fi
    DEVPKGS=$(awk -v p="DEVICE_${PROFILE}" '
      $0 == "Target-Profile: " p { f = 1; next }
      f && /^Target-Profile:/ { f = 0 }
      f && /^Target-Profile-Packages:/ { sub(/^Target-Profile-Packages:[ \t]*/, ""); print; exit }
    ' "$TI")
    if [ -z "$DEVPKGS" ]; then
      echo "::warning::$TI has no Target-Profile-Packages for DEVICE_${PROFILE}"
      grep '^Target-Profile: ' "$TI" | sed 's/^/    /' | head -20 || true
      exit 0
    fi

    MISS_DEV=""
    MOD_ONLY=""
    CHK=0
    for p in $DEVPKGS; do
      case "$p" in -*) continue ;; esac
      p=${p%%:*}
      CHK=$((CHK + 1))
      if grep -qx "CONFIG_PACKAGE_${p}=y" "$ROOT/.config"; then
        continue
      elif grep -qx "CONFIG_PACKAGE_${p}=m" "$ROOT/.config"; then
        MOD_ONLY="$MOD_ONLY $p"
      else
        MISS_DEV="$MISS_DEV $p"
      fi
    done

    if [ -n "$MOD_ONLY" ]; then
      echo "::warning::DEVICE_PACKAGES built as =m (not installed by default):$MOD_ONLY"
    fi
    if [ -n "$MISS_DEV" ]; then
      echo "::error::DEVICE_PACKAGES of ${PROFILE} were not selected:$MISS_DEV"
      echo "::error::image assembly will fail at target/linux/install; failing early."
      for p in $MISS_DEV; do
        echo "  - $p: packageinfo=$(grep -c "^Package: ${p}\$" "$ROOT/tmp/.packageinfo" 2>/dev/null || echo 0)"
        echo "    kconfig=$(grep -c "config PACKAGE_${p}\$" "$ROOT/tmp/.config-package.in" 2>/dev/null || echo 0)"
      done
      exit 1
    fi
    echo "device package closure OK: ${CHK} DEVICE_PACKAGES entries selected"
    ;;

  stats)
    echo "=== ccache stats ==="
    if command -v ccache >/dev/null 2>&1; then
      CCACHE_DIR="$ROOT/.ccache" ccache -s 2>/dev/null || true
    fi
    echo "=== cache dirs ==="
    du -sh "$ROOT/.ccache" "$ROOT/dl" "$ROOT/build_dir" "$ROOT/staging_dir" 2>/dev/null || true
    ;;

  *)
    echo "unknown command: $CMD" >&2
    exit 2
    ;;
esac
