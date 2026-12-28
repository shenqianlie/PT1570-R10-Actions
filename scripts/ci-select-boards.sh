#!/bin/bash
# 展开 workflow 的 board 选择为去重后的 matrix JSON。
# 合法板型清单唯一来源：scripts/board-variants.sh
# 用法：SELECTION='all' bash scripts/ci-select-boards.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=board-variants.sh
source "$ROOT/scripts/board-variants.sh"

SEL="${SELECTION:-${1:-all}}"
BOARDS=""
for b in $(printf '%s' "$SEL" | tr '+,' '  '); do
  if [ "$b" = 'all' ]; then
    BOARDS="$BOARDS $BOARD_ALL"
    continue
  fi
  valid=0
  for known in $BOARD_ALL; do
    [ "$b" = "$known" ] && valid=1 && break
  done
  [ "$valid" -eq 1 ] \
    || { echo "::error::unknown board $b (valid: all, $BOARD_ALL)" >&2; exit 1; }
  BOARDS="$BOARDS $b"
done
BOARD_JSON=$(python3 -c 'import sys,json; print(json.dumps(list(dict.fromkeys(sys.argv[1:]))))' $BOARDS)
[ "$BOARD_JSON" != '[]' ] || { echo "::error::no valid board selected" >&2; exit 1; }
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  echo "boards=$BOARD_JSON" >> "$GITHUB_OUTPUT"
fi
echo "selection=$SEL boards=$BOARD_JSON"
