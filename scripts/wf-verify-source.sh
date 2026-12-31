#!/bin/bash
# 源码树基线断言（在 clone 之后、feeds 更新之前执行）。
# 从原两条 workflow 的 Clone 步骤抽出，保持全部硬断言等价。
# 用法：cd /mnt/build_wrt && bash "$GITHUB_WORKSPACE/scripts/wf-verify-source.sh"
set -e

# 老基线 feeds.conf.default 曾把 crysister 拼成 cryster；无匹配时为 no-op。
sed -i 's#github.com/cryster/rtl9617c-packages.git#github.com/crysister/rtl9617c-packages.git#' feeds.conf.default

echo "STEP: rtw89 5G 基线补丁断言"
# 上游 2026-12-03 重排补丁名并新增 WFO RX 路径修复：
#   100->104 ap-firmware-variant, 103->121 add-8192xbe,
#   105->131 ap-ra-and-txpwr, 106->132 rtl9617c-wfo。
# 新旧命名都接受，滚动 HEAD 与 pin 旧 SHA 均可构建；缺任一会让 5G 功率或 RX 异常。
# 注意：57c1733 起 106 已改成 clear-hisr0，WFO 判定改用内容（见下方）。
RTL_PATCHES="package/kernel/mac80211/patches/rtl"
for pair in \
  "104-wifi-rtw89-ap-firmware-variant.patch:100-wifi-rtw89-ap-firmware-variant.patch" \
  "121-wifi-rtw89-add-8192xbe.patch:103-wifi-rtw89-add-8192xbe.patch" \
  "131-wifi-rtw89-ap-ra-and-txpwr.patch:105-wifi-rtw89-ap-ra-and-txpwr.patch" \
  "132-wifi-rtw89-rtl9617c-wfo.patch:106-wifi-rtw89-rtl9617c-wfo.patch"; do
  new_f="${pair%%:*}"; old_f="${pair#*:}"
  [ -f "$RTL_PATCHES/$new_f" ] || [ -f "$RTL_PATCHES/$old_f" ] \
    || { echo "::error::源码缺 rtw89 5G 关键补丁 $new_f/$old_f（基线需 >= 2026-12-03 refactor）"; exit 1; }
done
TXPWR_PATCH="$RTL_PATCHES/131-wifi-rtw89-ap-ra-and-txpwr.patch"
[ -f "$TXPWR_PATCH" ] || TXPWR_PATCH="$RTL_PATCHES/105-wifi-rtw89-ap-ra-and-txpwr.patch"
grep -q 'rtw89_phy_cap_wiphy_txpwr' "$TXPWR_PATCH" \
  || { echo "::error::rfe/功率补丁缺 rtw89_phy_cap_wiphy_txpwr 修复"; exit 1; }
WFO_FOUND=''
for f in "$RTL_PATCHES/132-wifi-rtw89-rtl9617c-wfo.patch" \
         "$RTL_PATCHES/106-wifi-rtw89-rtl9617c-wfo.patch"; do
  [ -f "$f" ] || continue
  if grep -q 'rtl9617c-wfo.h' "$f"; then WFO_FOUND="$f"; break; fi
done
[ -n "$WFO_FOUND" ] \
  || { echo "::error::源码缺 rtw89 WFO RX 修复补丁（需含 rtl9617c-wfo.h）"; exit 1; }
echo "  OK   rtw89 WFO RX 补丁按内容确认：$WFO_FOUND"
echo "  OK   rtw89 5G 基线补丁齐全（新 104/121/131/132 或旧 100/103/105/106）"

echo "STEP: 两板预置 WiFi 模板渲染断言"
WF_TPL="$GITHUB_WORKSPACE/scripts/wireless.tpl"
[ -s "$WF_TPL" ] || { echo "::error::缺 WiFi 模板 $WF_TPL"; exit 1; }
grep -q '@WIFI_TAG@' "$WF_TPL" \
  || { echo "::error::$WF_TPL 缺 @WIFI_TAG@ 占位符"; exit 1; }
WF_RENDER=$(mktemp)
trap 'rm -f "$WF_RENDER"' EXIT
for tag in R10 H10-CU; do
  sed "s|@WIFI_TAG@|$tag|g" "$WF_TPL" > "$WF_RENDER"
  grep -qE "^[[:space:]]*option ssid 'PT1570-[A-Za-z0-9-]+-(5G|2\\.4G)'$" "$WF_RENDER" \
    || { echo "::error::$WF_TPL ($tag) SSID 未按 型号+频段 命名"; exit 1; }
  enc_n=$(grep -c "option encryption 'none'" "$WF_RENDER" || true)
  [ "$enc_n" -ge 2 ] || { echo "::error::$WF_TPL ($tag) 默认 WiFi 不是不加密"; exit 1; }
  ! grep -q "option key" "$WF_RENDER" || { echo "::error::$WF_TPL ($tag) 不应残留 option key"; exit 1; }
done
echo "  OK   R10/H10-CU WiFi 模板：SSID=型号+频段，默认不加密"
