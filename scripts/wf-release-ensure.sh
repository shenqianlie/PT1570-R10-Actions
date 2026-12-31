#!/bin/bash
# 发布后自愈：确认当前 tag 的 Release 存在、资产完整、且为非草稿状态。
# softprops/action-gh-release 先建草稿、上传完成后才转正；上传超时会留下
# 草稿 Release（历史上 OpenWrt H10-CU 出现过），这里自动 PATCH 转正。
# 环境变量：GH_TOKEN、GITHUB_REPOSITORY、FW_STEM、FW_NAME、FW_SIZE
set -e
: "${GH_TOKEN:?GH_TOKEN required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY required}"
: "${FW_STEM:?FW_STEM required}"
: "${FW_NAME:?FW_NAME required}"
: "${FW_SIZE:?FW_SIZE required}"
python3 - "$GITHUB_REPOSITORY" "$FW_STEM" "$FW_NAME" "$FW_SIZE" <<'PY'
import json, os, sys, time, urllib.error, urllib.request

repo, tag, fname, fsize = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
tok = os.environ['GH_TOKEN']
api = 'https://api.github.com'
headers = {
    'Authorization': 'Bearer ' + tok,
    'Accept': 'application/vnd.github+json',
    'User-Agent': 'workbuddy-release-ensure',
    'Content-Type': 'application/json',
}


def call(method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    last = None
    for i in range(6):
        req = urllib.request.Request(api + path, data=data, method=method, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                raw = r.read()
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as e:
            last = e
            if e.code == 404:
                return None
            time.sleep(2 + i * 2)
        except Exception as e:
            last = e
            time.sleep(2 + i * 2)
    raise last


rel = None
for _ in range(8):
    rel = call('GET', '/repos/%s/releases/tags/%s' % (repo, tag))
    if rel:
        break
    time.sleep(3)
if not rel:
    sys.exit('::error:: release %s not found after publish step' % tag)

assets = {a['name']: a for a in rel.get('assets', [])}
asset = assets.get(fname)
if not asset:
    sys.exit('::error:: release %s missing asset %s (have: %s)' % (tag, fname, sorted(assets)))
if int(asset.get('size', 0)) != fsize:
    sys.exit('::error:: asset %s size %s != expected %s' % (fname, asset.get('size'), fsize))

if rel.get('draft'):
    print('RELEASE_SELF_HEAL: %s is draft, publishing via PATCH' % tag)
    call('PATCH', '/repos/%s/releases/%s' % (repo, rel['id']), {'draft': False})
    rel = call('GET', '/repos/%s/releases/tags/%s' % (repo, tag))
    if not rel or rel.get('draft'):
        sys.exit('::error:: failed to clear draft on %s' % tag)

print('OK release published: %s asset=%s size=%d' % (tag, fname, fsize))
PY
