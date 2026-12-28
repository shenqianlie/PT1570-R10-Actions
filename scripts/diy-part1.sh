#!/bin/bash
# PT1570-R10-Actions DIY script part 1 (Before Update feeds)
# 参照 P3TERX/Actions-OpenWrt 的两段钩子约定：本脚本只改 feeds.conf.default，
# 由核心 workflow 在 `./scripts/feeds update -a` 之前调用。
# 用法：cd /mnt/build_wrt && bash "$GITHUB_WORKSPACE/scripts/diy-part1.sh"
set -e

echo "STEP: ensure kenzok8 feed (luci-theme-argon provider, rolling HEAD)"
# lyq1996 refactor >= 3208b1c (PR#18 hardening) removed the kenzok8 feed.
# Both PT15xx profiles select CONFIG_PACKAGE_luci-theme-argon=y; without the
# feed `make defconfig` silently drops the symbol. Re-add it WITHOUT a SHA pin
# so each build tracks the kenzok8 master HEAD (Argon 3.2.1+). Correctness is
# guaranteed by the downstream assertions: package present in feed + theme
# static dir present in the built image. If a future kenzok8 revision breaks
# the build, pin by appending ^<sha> to the src-git line below.
if grep -q '^src-git kenzok8 ' feeds.conf.default; then
  sed -i 's#\(^src-git kenzok8 [^ ]*\)\^.*$#\1#' feeds.conf.default
  echo "  OK   kenzok8 feed set to rolling HEAD"
else
  echo 'src-git kenzok8 https://github.com/kenzok8/openwrt-packages.git' >> feeds.conf.default
  echo "  OK   re-added kenzok8 feed (rolling HEAD) for luci-theme-argon"
fi
