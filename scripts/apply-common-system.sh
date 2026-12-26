#!/bin/bash
# PT15xx 三机型共用基线注入（在任何机型 apply.sh / configure.sh 之后调用）。
#
# 统一以下六项，三块板完全一致：
#   1. 时区 Asia/Shanghai（config_generate + 首启配置）
#   2. NTP：cn.ntp.org.cn + ntp.fudan.edu.cn
#   3. 三公钥：openwrt-snapshots.pem + immortalwrt-25.12.pem + openwrt-25.12.pem
#   4. 国内双镜像源：北大 ImmortalWrt 25.12-SNAPSHOT + 清华 OpenWrt 25.12.0
#   5. LuCI 首页：CPU / PON 温度、型号统一化(网口类别/CPU频率/占用并入型号括号)
#   6. 三机型默认 LAN 统一 192.168.1.1/24（2026-12-04 用户指定改回默认）
#   7. 首启显式启用 dnsmasq DHCPv4 + 迁移历史 LAN 地址（sysupgrade 防回退）
#   8. 编译架构：aarch64_cortex-a53（与上游 CPU_TYPE=cortex-a53 一致）
#
# 用法：bash scripts/apply-common-system.sh <源码根目录>
set -euo pipefail

ROOT="${1:-$(pwd)}"
HERE="$(cd "$(dirname "$0")" && pwd)"
CFG="$ROOT/package/base-files/files/bin/config_generate"
ARCH="aarch64_cortex-a53"
FEEDS="base luci packages routing telephony"
NTP1="cn.ntp.org.cn"
NTP2="ntp.fudan.edu.cn"

[ -f "$CFG" ] || { echo "ERROR: 找不到 $CFG（请在源码根目录执行）" >&2; exit 1; }

echo "=== apply-common-system.sh: root=$ROOT ==="

# ---- 1/2. 时区与 NTP（直接改 config_generate，首启生成 /etc/config/system）----
sed -i "s|timezone='[^']*'|timezone='<+08>-8'|" "$CFG"
sed -i "s|zonename='[^']*'|zonename='Asia/Shanghai'|" "$CFG"
# 上游默认 4 条 *.openwrt.pool.ntp.org；H10 旧 sed 里的时间.apple.com 等并不存在，
# 这里先删掉全部默认 server 行，再插入我们指定的两条，保证幂等。
sed -i "/^[[:space:]]*add_list system\.ntp\.server=/d" "$CFG"
python3 - "$CFG" "$NTP1" "$NTP2" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
s = p.read_text(encoding='utf-8')
marker = "set system.ntp.enable_server='0'"
if marker not in s:
    raise SystemExit('ERROR: config_generate 缺 system.ntp.enable_server 标记')
if sys.argv[2] not in s:
    block = marker + "\n\t\tadd_list system.ntp.server='%s'\n\t\tadd_list system.ntp.server='%s'" % (sys.argv[2], sys.argv[3])
    s = s.replace(marker, block, 1)
    p.write_text(s, encoding='utf-8', newline='\n')
PY
grep -q "timezone='<+08>-8'" "$CFG"
grep -q "zonename='Asia/Shanghai'" "$CFG"
grep -q "add_list system.ntp.server='$NTP1'" "$CFG"
grep -q "add_list system.ntp.server='$NTP2'" "$CFG"
echo "  OK   timezone=Asia/Shanghai  NTP=$NTP1 + $NTP2"

# ---- 2b. 三机型默认 LAN 统一 192.168.1.1/24（2026-12-04 用户指定）----
# config_generate 决定首次启动生成的 /etc/config/network 默认 LAN IP。
# 用户要求改回默认 192.168.1.1；历史 192.168.2.1 / 192.168.18.1 由首启
# uci-defaults（98-pt15xx-lan-dhcp）迁移，这里显式钉住 192.168.1.1 保证幂等。
sed -i 's/192\.168\.[0-9]*\.[0-9]*/192.168.1.1/g' "$CFG"
grep -qF 'lan) ipad=${ipaddr:-"192.168.1.1"} ;;' "$CFG" \
  || { echo "ERROR: config_generate 默认 LAN IP 不是 192.168.1.1" >&2; exit 1; }
echo "  OK   config_generate 默认 LAN IP=192.168.1.1（三机型统一）"

# ---- 3. 双公钥（集中资产，覆盖三板各自副本，避免漂移）----
mkdir -p "$ROOT/files/etc/apk/keys"
for k in openwrt-snapshots.pem immortalwrt-25.12.pem openwrt-25.12.pem; do
  cp -f "$HERE/apk-keys/$k" "$ROOT/files/etc/apk/keys/$k"
  [ -s "$ROOT/files/etc/apk/keys/$k" ] || { echo "ERROR: 公钥 $k 缺失" >&2; exit 1; }
  head -1 "$ROOT/files/etc/apk/keys/$k" | grep -q 'BEGIN PUBLIC KEY' \
    || { echo "ERROR: 公钥 $k 非 PEM 格式" >&2; exit 1; }
done
echo "  OK   三公钥已注入（openwrt-snapshots + immortalwrt-25.12 + openwrt-25.12）"

# ---- 4. 国内双镜像源（a53；kmod-* 仍需同批 packages）----
# 2026-12-05 晚修订：原「北大 + 南大」两个都是 ImmortalWrt，缺 OpenWrt 官方源。
# USTC 的 OpenWrt snapshots packages.adb 返回 301 跳官方，apk 不跟随会失败；
# 国内主流镜像均不镜像 OpenWrt snapshots 的 apk。改用清华镜像的
# OpenWrt 25.12.0 正式版 releases（base/luci/packages/routing/telephony 五个
# feed 直连 200、无跳转、真 packages.adb），签名由新注入的
# openwrt-25.12.pem（OpenWrt keyring 官方 EC 公钥）信任。设备实测：
# apk update OK 937 packages，无 UNTRUSTED 警告。保留北大 ImmortalWrt 作源 A。
mkdir -p "$ROOT/files/etc/apk/repositories.d"
{
  echo '# 由 scripts/apply-common-system.sh 生成：三机型统一国内双镜像源'
  echo "# 源 A 公钥 /etc/apk/keys/immortalwrt-25.12.pem"
  echo "# 源 B 公钥 /etc/apk/keys/openwrt-25.12.pem（openwrt-snapshots.pem 备用）"
  echo "# kmod-* 请勿从镜像安装（内核 ABI 不同），使用同批 packages"
  echo "# 镜像 A：北大 ImmortalWrt 25.12-SNAPSHOT"
  for f in $FEEDS; do
    echo "https://mirrors.pku.edu.cn/immortalwrt/releases/25.12-SNAPSHOT/packages/$ARCH/$f/packages.adb"
  done
  echo "# 镜像 B：清华 OpenWrt 25.12.0 正式版（直连无跳转）"
  for f in $FEEDS; do
    echo "https://mirrors.tuna.tsinghua.edu.cn/openwrt/releases/25.12.0/packages/$ARCH/$f/packages.adb"
  done
} > "$ROOT/files/etc/apk/repositories.d/distfeeds.list"
grep -q 'mirrors.pku.edu.cn/immortalwrt' "$ROOT/files/etc/apk/repositories.d/distfeeds.list"
grep -q 'mirrors.tuna.tsinghua.edu.cn/openwrt/releases/25.12.0' "$ROOT/files/etc/apk/repositories.d/distfeeds.list"
echo "  OK   distfeeds：北大 ImmortalWrt ×5 + 清华 OpenWrt 25.12.0 ×5（$ARCH）"

# ---- 5. LuCI 首页：温度 / 型号统一化(网口类别+频率+占用) ----
mkdir -p "$ROOT/files/www/luci-static/resources/view/status/include" \
         "$ROOT/files/usr/share/rpcd/ucode"
cp -f "$HERE/files-common/www/luci-static/resources/view/status/include/10_system.js" \
      "$ROOT/files/www/luci-static/resources/view/status/include/10_system.js"
cp -f "$HERE/files-common/usr/share/rpcd/ucode/luci.rtl9617c-system" \
      "$ROOT/files/usr/share/rpcd/ucode/luci.rtl9617c-system"
chmod 0644 "$ROOT/files/www/luci-static/resources/view/status/include/10_system.js"
chmod 0755 "$ROOT/files/usr/share/rpcd/ucode/luci.rtl9617c-system"
grep -q "_('温度')" "$ROOT/files/www/luci-static/resources/view/status/include/10_system.js"
grep -q "dispModel+' ('+portClass+' , '+mhzText+' , '+cpuUse+')'" \
  "$ROOT/files/www/luci-static/resources/view/status/include/10_system.js" \
  || { echo "ERROR: 首页型号括号格式缺失" >&2; exit 1; }
! grep -q "_('CPU 使用率')" \
  "$ROOT/files/www/luci-static/resources/view/status/include/10_system.js" \
  || { echo "ERROR: 首页不应再有独立 CPU 使用率行" >&2; exit 1; }
echo "  OK   LuCI 首页：温度(CPU+PON) + 型号(网口类别/频率/占用)"

# ---- 7. LAN 默认地址 + DHCPv4 server（首启 uci-defaults，三板一致）----
mkdir -p "$ROOT/files/etc/uci-defaults"
cp -f "$HERE/files-common/etc/uci-defaults/98-pt15xx-lan-dhcp" \
      "$ROOT/files/etc/uci-defaults/98-pt15xx-lan-dhcp"
chmod 0755 "$ROOT/files/etc/uci-defaults/98-pt15xx-lan-dhcp"
grep -q "dhcp.lan.dhcpv4='server'" "$ROOT/files/etc/uci-defaults/98-pt15xx-lan-dhcp"
grep -q "network.lan.ipaddr='192.168.1.1/24'" "$ROOT/files/etc/uci-defaults/98-pt15xx-lan-dhcp"
echo "  OK   LAN 192.168.1.1/24 + DHCPv4 server 首启启用（三机型统一）"

# ---- 8. USB 存储自动挂载（首启 uci-defaults，两机型统一）----
cp -f "$HERE/files-common/etc/uci-defaults/99-pt15xx-usb-automount" \
      "$ROOT/files/etc/uci-defaults/99-pt15xx-usb-automount"
chmod 0755 "$ROOT/files/etc/uci-defaults/99-pt15xx-usb-automount"
grep -q "anon_mount='1'" "$ROOT/files/etc/uci-defaults/99-pt15xx-usb-automount" \
  || { echo "ERROR: USB automount uci-defaults 缺 anon_mount=1" >&2; exit 1; }
grep -q "init.d/blockd enable" "$ROOT/files/etc/uci-defaults/99-pt15xx-usb-automount" \
  || { echo "ERROR: USB automount uci-defaults 缺 blockd enable" >&2; exit 1; }
echo "  OK   USB 存储热插拔自动挂载首启启用（anon_mount=1 + blockd）"

# ---- 9. IPTV v2 界面中文化（覆盖 luci-app 包安装的英文原版）----
# luci-app-rtl9617c-iptv-v2 上游界面为英文，且无 zh-cn .lmo 包。LuCI 的 _()
# 未命中翻译时回退显示 key 本身，故直接把 4 个 JS 的 key 与 menu.json 的
# title 换成中文随 files/ 覆盖进镜像，实现全中文界面（无需生成 lmo 二进制）。
XM_VIEW="$ROOT/files/www/luci-static/resources/view/rtl9617c-iptv-v2"
XM_RES="$ROOT/files/www/luci-static/resources/rtl9617c-iptv-v2"
mkdir -p "$XM_VIEW" "$XM_RES" "$ROOT/files/usr/share/luci/menu.d"
cp -f "$HERE/files-common/www/luci-static/resources/view/rtl9617c-iptv-v2/overview.js" "$XM_VIEW/overview.js"
cp -f "$HERE/files-common/www/luci-static/resources/view/rtl9617c-iptv-v2/proxy.js"    "$XM_VIEW/proxy.js"
cp -f "$HERE/files-common/www/luci-static/resources/view/rtl9617c-iptv-v2/m2u.js"      "$XM_VIEW/m2u.js"
cp -f "$HERE/files-common/www/luci-static/resources/rtl9617c-iptv-v2/common.js"   "$XM_RES/common.js"
cp -f "$HERE/files-common/usr/share/luci/menu.d/luci-app-rtl9617c-iptv-v2.json" \
      "$ROOT/files/usr/share/luci/menu.d/luci-app-rtl9617c-iptv-v2.json"
chmod 0644 "$XM_VIEW/overview.js" "$XM_VIEW/proxy.js" "$XM_VIEW/m2u.js" \
           "$XM_RES/common.js" \
           "$ROOT/files/usr/share/luci/menu.d/luci-app-rtl9617c-iptv-v2.json"
# 断言：中文界面已覆盖（含中文字符），且关键英文标题已消失
grep -q "选择光猫处理运营商" "$XM_VIEW/overview.js" \
  || { echo "ERROR: IPTV v2 overview.js 中文覆盖缺失" >&2; exit 1; }
grep -q "概览与拓扑" "$ROOT/files/usr/share/luci/menu.d/luci-app-rtl9617c-iptv-v2.json" \
  || { echo "ERROR: IPTV v2 menu.json 中文标题缺失" >&2; exit 1; }
! grep -q '"title": "Overview & Topology"' \
  "$ROOT/files/usr/share/luci/menu.d/luci-app-rtl9617c-iptv-v2.json" \
  || { echo "ERROR: IPTV v2 menu.json 仍为英文标题" >&2; exit 1; }
echo "  OK   IPTV v2 界面中文化（4 JS + menu.json 覆盖，_() key 全中文）"


echo "COMMON_BASELINE_OK=True"
