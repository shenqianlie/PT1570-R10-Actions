#!/usr/bin/env python3
"""核对 PT15xx 的源码策略：OpenWrt 滚动最新、U-Boot 固定 ref。

用法（仓库根目录）：
    python3 scripts/check-upstream.py

返回 0 表示策略配置正确且 U-Boot 固定 ref 跟上上游；返回 1 表示偏离。
公开 API 有频率限制（未认证 60 次/小时），本脚本每次只请求 2 次。

2026-11-29 起 OpenWrt 不再锁 SHA：两板 workflow 默认拉取
lyq1996/rtl9617c-openwrt@refactor 的最新 HEAD。本脚本只检查工作流确实
处于滚动模式，并打印当前上游 HEAD 供 release 记录；不再要求本地 ref 等于 HEAD。
"""
import json
import pathlib
import re
import sys
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[1]
OPENWRT_REPO = "lyq1996/rtl9617c-openwrt"
OPENWRT_BRANCH = "refactor"
UBOOT_REPO = "lyq1996/rtl9617c-uboot"
UBOOT_BRANCH = "main"


def branch_head(repo, branch):
    url = f"https://api.github.com/repos/{repo}/branches/{branch}"
    req = urllib.request.Request(url, headers={"User-Agent": "pt15xx-upstream-check"})
    with urllib.request.urlopen(req, timeout=20) as r:
        data = json.load(r)
    return data["commit"]["sha"]


def local_policy():
    # 变体默认 ref 的唯一事实源是 scripts/build-variants.sh；
    # 入口 workflow 只声明 inputs.source_ref，构建实现统一在 build-ont-core.yml。
    variants = (ROOT / "scripts/build-variants.sh").read_text(encoding="utf-8")
    core = (ROOT / ".github/workflows/build-ont-core.yml").read_text(encoding="utf-8")
    standard = variants.split("openwrt-xxmesh)", 1)[1].split("immortalwrt-xxmesh)", 1)[0]
    rolling = ("inputs.source_ref" in core and "VARIANT_DEFAULT_REF='refactor'" in standard)
    pinned = re.findall(r"VARIANT_DEFAULT_REF='([0-9a-f]{40})'", variants)
    ub = (ROOT / ".github/workflows/build-uboot-youhua.yml").read_text(encoding="utf-8")
    uboot = re.search(r"inputs\.uboot_ref \|\| '([0-9a-f]{40})'", ub)
    if not uboot:
        raise SystemExit("ERROR: 未能从 workflow 解析出 U-Boot 固定 ref")
    return rolling, pinned, uboot.group(1)


def main():
    openwrt_head = branch_head(OPENWRT_REPO, OPENWRT_BRANCH)
    uboot_head = branch_head(UBOOT_REPO, UBOOT_BRANCH)
    rolling, pinned, uboot_ref = local_policy()

    print(f"OpenWrt upstream {OPENWRT_REPO}@{OPENWRT_BRANCH} HEAD: {openwrt_head}")
    print("  policy: 滚动拉取最新 HEAD（不锁 SHA）" if rolling else "  policy: 未检测到滚动拉取配置")
    for ref in pinned:
        print(f"  WARNING: 仍存在固定 ref {ref}")
    print(f"U-Boot upstream {UBOOT_REPO}@{UBOOT_BRANCH} HEAD: {uboot_head}")
    print(f"  U-Boot default ref: {uboot_ref}")

    ok = True
    if not rolling or pinned:
        print("BEHIND: OpenWrt workflow 未处于滚动模式，或仍残留固定 ref。")
        ok = False
    else:
        print("OK: OpenWrt 两板默认拉取 refactor 最新 HEAD。")

    if uboot_ref != uboot_head:
        print("BEHIND: U-Boot 固定 ref 落后上游 HEAD；确认后更新 build-uboot-youhua.yml。")
        ok = False
    else:
        print("OK: U-Boot 固定 ref 等于上游 HEAD。")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
