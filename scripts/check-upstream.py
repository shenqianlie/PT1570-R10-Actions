#!/usr/bin/env python3
"""核对 PT15xx 的源码策略：固件基座/组件滚动最新、U-Boot 固定 ref。

用法（仓库根目录）：
    python3 scripts/check-upstream.py            # 若设置了 GITHUB_TOKEN 则带上（限额更高）
    GITHUB_TOKEN=... python3 scripts/check-upstream.py

返回 0 表示策略配置正确且 U-Boot 固定 ref 跟上上游；返回 1 表示偏离。
公开 API 未认证限额 60 次/小时，本脚本共请求 5 次（openwrt / immortalwrt /
xxmesh / kenzok8 / uboot 各 1 次）；超过限额或网络异常时返回 2 并给出提示。

被检查的单一事实源：
    scripts/build-variants.sh    变体默认 ref / 仓库（lyq1996/rtl9617c-openwrt、
                                 crysister/rtl9617c-immortalwrt）
    scripts/ci-resolve-params.sh xxmesh 默认 ref（main）
    scripts/diy-part1.sh         kenzok8/openwrt-packages 是否滚动 HEAD
    scripts/uboot-pin.sh         U-Boot 仓库 / 分支 / 固定 SHA（UBOOT_REF_DEFAULT）
    .github/workflows/build-uboot-youhua.yml  不得再内联 40 位 SHA
"""
import json
import os
import pathlib
import re
import sys
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[1]
SHA_RE = re.compile(r"^[0-9a-f]{40}$")


def norm_repo(url):
    """https://github.com/owner/name.git -> owner/name"""
    u = url.strip()
    m = re.search(r"github\.com[/:]([^/]+/[^/]+?)(?:\.git)?$", u)
    return m.group(1) if m else u


def branch_head(repo, branch, token=None):
    url = f"https://api.github.com/repos/{repo}/branches/{branch}"
    headers = {"User-Agent": "pt15xx-upstream-check"}
    if token:
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=20) as r:
        data = json.load(r)
    return data["commit"]["sha"]


def parse_variants(text):
    """返回 [{name, ref, repo}]，每个 VARIANT_NAME 分支取其后第一个默认 ref / 仓库。"""
    out = []
    names = list(re.finditer(r"VARIANT_NAME='([^']+)'", text))
    for i, m in enumerate(names):
        chunk = text[m.end():names[i + 1].start() if i + 1 < len(names) else len(text)]
        ref = re.search(r"VARIANT_DEFAULT_REF='([^']+)'", chunk)
        repo = re.search(r"VARIANT_CLONE_REPO='([^']+)'", chunk)
        out.append({
            "name": m.group(1),
            "ref": ref.group(1) if ref else "",
            "repo": norm_repo(repo.group(1)) if repo else "",
        })
    return out


def local_policy():
    variants_txt = (ROOT / "scripts/build-variants.sh").read_text(encoding="utf-8")
    core_txt = (ROOT / ".github/workflows/build-ont-core.yml").read_text(encoding="utf-8")
    resolve_txt = (ROOT / "scripts/ci-resolve-params.sh").read_text(encoding="utf-8")
    diy1_txt = (ROOT / "scripts/diy-part1.sh").read_text(encoding="utf-8")
    pin_txt = (ROOT / "scripts/uboot-pin.sh").read_text(encoding="utf-8")
    uboot_wf = (ROOT / ".github/workflows/build-uboot-youhua.yml").read_text(encoding="utf-8")

    variants = parse_variants(variants_txt)
    rolling_ok = "inputs.source_ref" in core_txt and all(
        v["ref"] and not SHA_RE.match(v["ref"]) for v in variants)

    m = re.search(r"XXMESH_REF_INPUT:-\s*([A-Za-z0-9._/-]+)", resolve_txt)
    xxmesh_ref = m.group(1) if m else ""
    xxmesh_rolling = bool(xxmesh_ref) and not SHA_RE.match(xxmesh_ref)

    km = re.search(r"src-git kenzok8\s+(https?://[^\s']+)", diy1_txt)
    kenzok_repo = norm_repo(km.group(1)) if km else ""
    kenzok_pinned = bool(re.search(r"src-git kenzok8\s+\S*\^[0-9a-f]{40}", diy1_txt))

    def pin(name):
        pm = re.search(rf"^{name}='([^']*)'", pin_txt, re.M)
        return pm.group(1) if pm else ""

    uboot = {
        "repo": pin("UBOOT_REPO_SLUG"),
        "branch": pin("UBOOT_BRANCH"),
        "ref": pin("UBOOT_REF_DEFAULT"),
    }
    # 固定点必须只在 uboot-pin.sh 维护：workflow 里不得再出现 40 位 SHA，
    # 且必须经由 uboot-clone.sh 拉取。
    inline_shas = re.findall(r"\b[0-9a-f]{40}\b", uboot_wf)
    uboot_wf_ok = ("scripts/uboot-clone.sh" in uboot_wf) and not inline_shas

    return {
        "variants": variants,
        "rolling_ok": rolling_ok,
        "xxmesh_ref": xxmesh_ref,
        "xxmesh_rolling": xxmesh_rolling,
        "kenzok_repo": kenzok_repo,
        "kenzok_pinned": kenzok_pinned,
        "uboot": uboot,
        "uboot_wf_ok": uboot_wf_ok,
        "inline_shas": inline_shas,
    }


def main():
    pol = local_policy()
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")

    checks = []  # (label, repo, ref)
    for v in pol["variants"]:
        checks.append((v["name"], v["repo"], v["ref"]))
    checks.append(("xxmesh", "xxxpush/xxmesh", pol["xxmesh_ref"]))
    checks.append(("kenzok8", pol["kenzok_repo"], "master"))
    ub = pol["uboot"]
    checks.append(("uboot", ub["repo"], ub["branch"]))

    ok = True
    print("Policy sources:")
    if not pol["variants"]:
        print("  ERROR: 未从 scripts/build-variants.sh 解析出任何变体")
        ok = False
    for v in pol["variants"]:
        mode = "rolling" if v["ref"] and not SHA_RE.match(v["ref"]) else "PINNED"
        print(f"  variant {v['name']}: {v['repo']} @ {v['ref']} ({mode})")
    print(f"  xxmesh: xxxpush/xxmesh @ {pol['xxmesh_ref']} "
          f"({'rolling' if pol['xxmesh_rolling'] else 'PINNED'})")
    print(f"  kenzok8: {pol['kenzok_repo']} "
          f"({'PINNED' if pol['kenzok_pinned'] else 'rolling HEAD'})")
    print(f"  uboot pin: {ub['repo']} @ {ub['ref']} (branch {ub['branch']})")
    if not pol["rolling_ok"]:
        print("  ERROR: OpenWrt/ImmortalWrt 变体未处于滚动模式，或 core workflow 缺 source_ref 输入")
        ok = False
    if not pol["xxmesh_rolling"]:
        print("  ERROR: xxmesh 默认 ref 未处于滚动模式")
        ok = False
    if not pol["kenzok_repo"] or pol["kenzok_pinned"]:
        print("  ERROR: kenzok8 feed 未找到或仍为固定 SHA")
        ok = False
    if not pol["uboot_wf_ok"]:
        print("  ERROR: build-uboot-youhua.yml 必须调用 scripts/uboot-clone.sh 且不得内联 40 位 SHA"
              + (f"（发现 {pol['inline_shas']}）" if pol["inline_shas"] else ""))
        ok = False
    if not SHA_RE.match(ub["ref"] or ""):
        print("  ERROR: scripts/uboot-pin.sh 的 UBOOT_REF_DEFAULT 不是 40 位 SHA")
        ok = False

    print("\nUpstream HEADs:")
    heads = {}
    for label, repo, ref in checks:
        if not repo:
            print(f"  {label}: （未配置仓库，跳过）")
            continue
        if not ref:
            print(f"  {label}: （未配置 ref，跳过）")
            continue
        try:
            sha = branch_head(repo, ref, token)
        except urllib.error.HTTPError as e:
            print(f"  {label}: {repo}@{ref} -> HTTP {e.code}（分支不存在或限额受限）")
            print("  提示：设置 GITHUB_TOKEN 可提高限额（60 -> 5000 次/小时）")
            return 2
        except Exception as e:  # noqa: BLE001
            print(f"ERROR: 访问 GitHub API 失败：{e}")
            print("  提示：设置 GITHUB_TOKEN 可提高限额（60 -> 5000 次/小时）")
            return 2
        heads[label] = sha
        print(f"  {label}: {repo}@{ref} HEAD {sha}")

    print("\nResult:")
    if "uboot" in heads:
        if heads["uboot"] != ub["ref"]:
            print(f"BEHIND: U-Boot 固定 ref 落后上游 HEAD；确认后更新 scripts/uboot-pin.sh "
                  f"的 UBOOT_REF_DEFAULT（{ub['ref']} -> {heads['uboot']}）")
            ok = False
        else:
            print("OK: U-Boot 固定 ref 等于上游 HEAD。")
    if ok:
        print("OK: 固件基座/组件处于滚动模式，U-Boot pin 与上游一致。")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
