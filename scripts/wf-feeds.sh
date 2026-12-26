#!/bin/bash
# 两机型共用：feeds update/install + rpcd exec 插件权限/CRLF 归一化。
set -e
LOG="$GITHUB_WORKSPACE/step-feeds.log"
: > "$LOG"
exec > >(tee -a "$LOG") 2>&1
trap '
  rc=$?
  if [ "$rc" -ne 0 ]; then
    sleep 1
    echo "::group::FEEDS STEP FAILED (exit $rc) - last 80 lines"
    tail -n 80 "$LOG"
    echo "::endgroup::"
    last_step=$(grep "^STEP:" "$LOG" | tail -n 1)
    echo "::error::失败前最后进度: ${last_step:-未知}"
    grep -E "fatal:|error:|Error [0-9]|ERROR|No such file|not found|Failed|failed|denied|timed out|refusing" "$LOG" \
      | grep -v "::error::" | tail -n 6 | tr -d "\r" | while IFS= read -r l; do
          echo "::error::${l//%/%25}"
        done
    echo "::error::Update and install feeds 失败 (exit $rc)"
  fi
' EXIT

echo "STEP: ensure kenzok8 feed (luci-theme-argon provider, rolling HEAD)"
# lyq1996 refactor >= 3208b1c (PR#18 hardening) removed the kenzok8 feed.
# Both PT15xx profiles select CONFIG_PACKAGE_luci-theme-argon=y; without the
# feed `make defconfig` silently drops the symbol. Re-add it WITHOUT a SHA pin
# so each build tracks the kenzok8 master HEAD (Argon 3.2.1+). Correctness is
# guaranteed by the downstream assertions: package present in feed + theme
# static dir present in the built image. If a future kenzok8 revision breaks
# the build, pin by appending ^<sha> to the src-git line below.
if grep -q '^src-git kenzok8 ' feeds.conf.default; then
  # strip any leftover ^<sha> pin -> rolling
  sed -i 's#\(^src-git kenzok8 [^ ]*\)\^.*$#\1#' feeds.conf.default
  echo "  OK   kenzok8 feed set to rolling HEAD"
else
  echo 'src-git kenzok8 https://github.com/kenzok8/openwrt-packages.git' >> feeds.conf.default
  echo "  OK   re-added kenzok8 feed (rolling HEAD) for luci-theme-argon"
fi

echo "STEP: feeds update -a"
./scripts/feeds update -a
echo "STEP: verify luci-theme-argon feed package present"
[ -d feeds/kenzok8/luci-theme-argon ] \
  || { echo "::error::kenzok8 feed 缺 luci-theme-argon，固件将无 Argon 主题"; exit 1; }
echo "  OK   luci-theme-argon package found in feeds/kenzok8"
echo "STEP: drop unused video feed"
# PT15xx profiles never use the video feed. Keeping it made `make defconfig`
# emit qt5/qt6 recursive-dependency errors on every build (run#60).
sed -i 's|^src-git video |#src-git video |' feeds.conf.default
rm -rf feeds/video
echo "STEP: break openwrt-fttr Kconfig recursion"
# feeds/rtl9617c/openwrt-fttr declares config symbols that depend on
# PACKAGE_openwrt-fttr while the package DEPENDS on those same symbols.
# Drop the two conditional kmod/ip-full terms so defconfig stops reporting
# recursive dependencies; the FTTR package itself is not selected by PT15xx.
FTTR_MK="feeds/rtl9617c/openwrt-fttr/fttr/Makefile"
if [ -f "$FTTR_MK" ]; then
  sed -i \
    -e 's|+FTTR_PLATFORM_FIBERHOME_AN4475_G2:kmod-fiberhome-fsl ||g' \
    -e 's|+FTTR_PLATFORM_FIBERHOME_AN4475_G2:ip-full ||g' \
    "$FTTR_MK"
else
  echo "::warning::openwrt-fttr Makefile not found; skip recursion fixup"
fi
echo "STEP: feeds install -a"
./scripts/feeds install -a

echo "STEP: reconcile IPTV v2 msd_lite dep (vendored since crysister 34d9e77)"
# crysister/rtl9617c-packages 34d9e77 (2026-12-18) vendors msd_lite + rtp2httpd
# recipes and bumps IPTV v2 to >= 2.2.0-r5, where msd_lite/rtp2httpd/udpxy are
# CONDITIONAL deps (+PACKAGE_..._WITH_MSD_LITE:msd_lite), not hard +msd_lite.
# So: if msd_lite is vendored in the feed, the conditional dep is legitimate —
# leave it alone (only assert the built-in msd hub survives). If NOT vendored
# (older baseline), fall back to stripping the old ghost hard-dep token.
# Idempotent, forward+backward compatible.
IPTV_MK="feeds/rtl9617c/luci-app-rtl9617c-iptv-v2/Makefile"
MSD_OK=0
[ -f "feeds/rtl9617c/net/msd_lite/Makefile" ] && MSD_OK=1
if [ -f "$IPTV_MK" ]; then
  if [ "$MSD_OK" -eq 1 ]; then
    echo "  OK   msd_lite vendored in rtl9617c feed; conditional dep is valid"
  else
    if grep -q ' +msd_lite' "$IPTV_MK"; then
      sed -i 's/ +msd_lite//g' "$IPTV_MK"
      echo "  stripped ghost msd_lite from IPTV v2 DEPENDS (not vendored)"
    fi
    ! grep -q 'msd_lite' "$IPTV_MK" \
      || { echo "::error::msd_lite 幽灵依赖未清除，apk 选包会失败"; exit 1; }
  fi
  grep -q 'rtl9617c-iptv-msd' "$IPTV_MK" \
    || { echo "::error::IPTV v2 丢了内置 msd 依赖"; exit 1; }
  echo "  OK   IPTV v2 依赖校验通过（保留 rtl9617c-iptv-msd）"
else
  echo "::warning::IPTV v2 Makefile not found; skip msd_lite dep fixup"
fi

echo "STEP: pin pon-control cargo to rustup (avoid cached staging rustc E0463)"
# pon-control r23 RTL9617C_CARGO?= prefers staging_dir/host/bin/cargo; when the
# toolchain cache restores an old rust/host cargo, its sibling rustc has no
# aarch64-unknown-linux-musl std, while CI rustup does (wf-install-deps.sh).
# Pin to rustup with := so upstream recursive ?= cannot override it.
PON_MK="feeds/rtl9617c/rtl9617c-pon-control/Makefile"
if [ -f "$PON_MK" ]; then
  sed -i '/^RTL9617C_USE_HOST_RUST:=/d; /^RTL9617C_CARGO:=/d; /^RTL9617C_CARGO_HOME:=/d' "$PON_MK"
  sed -i '1i RTL9617C_USE_HOST_RUST:=0' "$PON_MK"
  sed -i '1i RTL9617C_CARGO:=$(HOME)/.cargo/bin/cargo' "$PON_MK"
  grep -q '^RTL9617C_CARGO:=$(HOME)/.cargo/bin/cargo' "$PON_MK" \
    && grep -q '^RTL9617C_USE_HOST_RUST:=0' "$PON_MK" \
    || { echo "::error::pon-control rustup toolchain pin failed"; exit 1; }
  [ -x "$HOME/.cargo/bin/cargo" ] && [ -x "$HOME/.cargo/bin/rustc" ] \
    || { echo "::error::rustup cargo/rustc not found at ~/.cargo/bin"; exit 1; }
  rustup target list --installed | grep -qx 'aarch64-unknown-linux-musl' \
    || { echo "::error::rustup missing aarch64-unknown-linux-musl target"; exit 1; }
  echo "  OK   pon-control: pinned CARGO/RUSTC to rustup (musl std present)"
else
  echo "::warning::pon-control Makefile not found; skip rust fixup"
fi

echo "STEP: fix feed file permissions"
chmod -R go-w feeds/luci feeds/packages 2>/dev/null || true
find feeds/luci -path '*/root/usr/share/rpcd/ucode/*' -type f -exec chmod 0755 {} + 2>/dev/null || true
find feeds/luci -path '*/root/usr/share/rpcd/acl.d/*.json' -type f -exec chmod 0644 {} + 2>/dev/null || true
find feeds -path '*/root/usr/libexec/rpcd/*' -type f -print 2>/dev/null | while IFS= read -r f; do
  [ "$(head -c 2 "$f" 2>/dev/null)" = '#!' ] || continue
  tr -d '\r' < "$f" > "$f.lf" && cat "$f.lf" > "$f" && rm -f "$f.lf"
  chmod 0755 "$f"
done || true
echo "  OK   feeds 安装完成 + rpcd exec 插件 CRLF 归一化（两机型共用）"
