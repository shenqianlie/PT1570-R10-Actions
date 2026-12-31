#!/bin/bash
# 发布后自动清理：按「同 tag 家族」只保留当前 Release，删除被替代的旧 Release
# 与孤儿 tag（不触碰另一条基线或另一块板）。
# 家族判定：tag 形如 <base>-<YYYYMMDD-HHMM>，同家族 = 同 <base> + 任意时间后缀。
#   固件：<variant>-…-squashfs-sysupgrade-20261231-0904
#   U-Boot：PT1570-R10-4GE-CU-uboot-20261231-0904
# 环境变量：GH_TOKEN、GITHUB_REPOSITORY、RELEASE_TAG（或 FW_STEM）
set -e
: "${GH_TOKEN:?GH_TOKEN required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY required}"
CUR="${RELEASE_TAG:-${FW_STEM:-}}"
: "${CUR:?RELEASE_TAG or FW_STEM required}"
python3 - "$GITHUB_REPOSITORY" "$CUR" <<'PY'
import json, os, re, sys, time, urllib.error, urllib.request

repo, cur = sys.argv[1], sys.argv[2]
tok = os.environ['GH_TOKEN']
api = 'https://api.github.com'
headers = {
    'Authorization': 'Bearer ' + tok,
    'Accept': 'application/vnd.github+json',
    'User-Agent': 'workbuddy-release-cleanup',
}


def call(method, path):
    for i in range(6):
        req = urllib.request.Request(api + path, method=method, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                raw = r.read()
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return None
            if i == 5:
                raise
            time.sleep(2 + i * 2)
        except Exception:
            if i == 5:
                raise
            time.sleep(2 + i * 2)


def paged(path):
    out, page = [], 1
    while True:
        sep = '&' if '?' in path else '?'
        batch = call('GET', '%s%sper_page=100&page=%d' % (path, sep, page)) or []
        out.extend(batch)
        if len(batch) < 100:
            return out
        page += 1


m = re.match(r'^(.*)-\d{8}-\d{4}$', cur)
if not m:
    sys.exit('::error:: unexpected release tag format (need <base>-YYYYMMDD-HHMM): ' + cur)
family = re.compile(re.escape(m.group(1)) + r'-\d{8}-\d{4}$')

deleted_rels, kept_rels = [], []
for rel in paged('/repos/%s/releases' % repo):
    tag = rel.get('tag_name', '')
    if tag == cur or not family.match(tag):
        if family.match(tag):
            kept_rels.append(tag)
        continue
    call('DELETE', '/repos/%s/releases/%s' % (repo, rel['id']))
    deleted_rels.append(tag)
    print('deleted release %s' % tag)

deleted_tags = []
for t in paged('/repos/%s/tags' % repo):
    name = t.get('name', '')
    if name == cur or not family.match(name):
        continue
    call('DELETE', '/repos/%s/git/refs/tags/%s' % (repo, name))
    deleted_tags.append(name)
    print('deleted tag %s' % name)

print('cleanup done: kept=%s deleted_releases=%d deleted_tags=%d'
      % (kept_rels or [cur], len(deleted_rels), len(deleted_tags)))
PY
