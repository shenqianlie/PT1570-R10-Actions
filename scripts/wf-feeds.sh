#!/bin/bash
# 两机型共用：feeds update 之后的修复、校验与安装（含 rpcd exec 权限/CRLF 归一化）。
# `feeds.conf.default` 的调整见 diy-part1.sh；本脚本在 `./scripts/feeds update -a`
# 之后、`diy-part2.sh` 之前运行。
# 用法：cd /mnt/build_wrt && bash "$GITHUB_WORKSPACE/scripts/wf-feeds.sh"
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

echo "STEP: verify IPTV v2 feed deps and zh_Hans i18n"
# Upstream vendors msd_lite and provides po/zh_Hans (luci-i18n-*-zh-cn),
# so no local dep strip or JS/menu.json Chinese override is needed.
IPTV_MK="feeds/rtl9617c/luci-app-rtl9617c-iptv-v2/Makefile"
if [ -f "$IPTV_MK" ]; then
  grep -q "rtl9617c-iptv-msd" "$IPTV_MK" \
    || { echo "::error::IPTV v2 丢了内置 msd 依赖"; exit 1; }
  grep -q "luci-i18n-rtl9617c-iptv-v2-zh-cn" "$IPTV_MK" \
    || { echo "::error::IPTV v2 缺上游 zh-cn 语言包定义"; exit 1; }
  [ -s "feeds/rtl9617c/luci-app-rtl9617c-iptv-v2/po/zh_Hans/rtl9617c-iptv-v2.po" ] \
    || { echo "::error::IPTV v2 缺 po/zh_Hans/rtl9617c-iptv-v2.po"; exit 1; }
  echo "  OK   IPTV v2 依赖与上游 zh_Hans PO 翻译齐备"
else
  echo "::warning::IPTV v2 Makefile not found; skip check"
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
