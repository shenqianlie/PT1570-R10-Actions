#!/bin/bash
# 发布后自愈：确认当前 tag 的 Release 存在、资产完整、且为非草稿状态。
# softprops/action-gh-release / gh release create 都可能在上传超时后留下
# 草稿 Release（历史上 OpenWrt H10-CU 出现过），这里自动 PATCH 转正。
#
# 两种模式：
#   1) 固件（默认）：校验单个资产 —— 需要 FW_STEM（= tag）、FW_NAME、FW_SIZE
#   2) U-Boot：校验目录内全部资产 —— 需要 RELEASE_TAG、RELEASE_ASSET_DIR
set -e
: "${GH_TOKEN:?GH_TOKEN required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY required}"
TAG="${RELEASE_TAG:-${FW_STEM:-}}"
: "${TAG:?RELEASE_TAG or FW_STEM required}"
if [ -n "${RELEASE_ASSET_DIR:-}" ]; then
  [ -d "$RELEASE_ASSET_DIR" ] || { echo "::error:: RELEASE_ASSET_DIR not found: $RELEASE_ASSET_DIR" >&2; exit 1; }
else
  : "${FW_NAME:?FW_NAME required (or set RELEASE_ASSET_DIR)}"
  : "${FW_SIZE:?FW_SIZE required (or set RELEASE_ASSET_DIR)}"
fi
python3 - "$GITHUB_REPOSITORY" "$TAG" "${FW_NAME:-}" "${FW_SIZE:-0}" <<'PY'
import json, os, sys, time, urllib.error, urllib.request

repo, tag, fname, fsize = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
asset_dir = os.environ.get('RELEASE_ASSET_DIR', '')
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


if asset_dir:
    expected = {}
    for name in sorted(os.listdir(asset_dir)):
        p = os.path.join(asset_dir, name)
        if os.path.isfile(p):
            expected[name] = os.path.getsize(p)
    if not expected:
        sys.exit('::error:: RELEASE_ASSET_DIR is empty: %s' % asset_dir)
else:
    expected = {fname: fsize}


rel = None
for _ in range(8):
    rel = call('GET', '/repos/%s/releases/tags/%s' % (repo, tag))
    if rel:
        break
    time.sleep(3)
if not rel:
    sys.exit('::error:: release %s not found after publish step' % tag)

assets = {a['name']: a for a in rel.get('assets', [])}
bad = []
for name, size in expected.items():
    a = assets.get(name)
    if not a:
        bad.append('%s missing' % name)
    elif int(a.get('size', 0)) != size:
        bad.append('%s size %s != expected %s' % (name, a.get('size'), size))
if bad:
    sys.exit('::error:: release %s asset check failed: %s (have: %s)'
             % (tag, '; '.join(bad), sorted(assets)))

if rel.get('draft'):
    print('RELEASE_SELF_HEAL: %s is draft, publishing via PATCH' % tag)
    call('PATCH', '/repos/%s/releases/%s' % (repo, rel['id']), {'draft': False})
    rel = call('GET', '/repos/%s/releases/tags/%s' % (repo, tag))
    if not rel or rel.get('draft'):
        sys.exit('::error:: failed to clear draft on %s' % tag)

print('OK release published: %s assets=%d' % (tag, len(expected)))
PY
