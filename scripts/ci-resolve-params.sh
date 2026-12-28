#!/bin/bash
# 解析单次构建的板型 + 变体参数，统一写入 GITHUB_ENV。
# 板型表：scripts/board-variants.sh；变体表：scripts/build-variants.sh
# 用法：BOARD=... VARIANT=... [SOURCE_REF_INPUT=...] [XXMESH_REF_INPUT=...] \
#       bash scripts/ci-resolve-params.sh
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=board-variants.sh
source "$ROOT/scripts/board-variants.sh"
# shellcheck source=build-variants.sh
source "$ROOT/scripts/build-variants.sh"

board_load "${BOARD:-}"
variant_load "${VARIANT:-standard}"

ASSET_DIR="$GITHUB_WORKSPACE/boards/$BOARD"
[ -d "$ASSET_DIR" ] \
  || { echo "::error::missing unified board directory boards/$BOARD" >&2; exit 1; }
CONFIG_FILE="$ASSET_DIR/Config.txt"
APPLY_SCRIPT="$ASSET_DIR/scripts/apply.sh"
VERIFY_SCRIPT="$ASSET_DIR/scripts/verify.py"
for f in "$CONFIG_FILE" "$APPLY_SCRIPT"; do
  [ -f "$f" ] || { echo "::error::missing asset $f" >&2; exit 1; }
done
[ -f "$VERIFY_SCRIPT" ] || VERIFY_SCRIPT=''
ASSET_HASH=$(find "$ASSET_DIR" -type f -not -path '*/.git/*' \
  -exec sha256sum {} + | sort | sha256sum | cut -d' ' -f1)

REF="${SOURCE_REF_INPUT:-}"
[ -n "$REF" ] || REF="$VARIANT_DEFAULT_REF"

{
  echo "BOARD=$BOARD"
  echo "VARIANT_NAME=$VARIANT_NAME"
  echo "VARIANT_DESC=$VARIANT_DESC"
  echo "PROFILE=$BOARD_PROFILE"
  echo "DTS=$BOARD_DTS"
  echo "COMPAT=$BOARD_COMPAT"
  echo "ASSET_DIR=$ASSET_DIR"
  echo "CONFIG_FILE=$CONFIG_FILE"
  echo "APPLY_SCRIPT=$APPLY_SCRIPT"
  echo "VERIFY_SCRIPT=$VERIFY_SCRIPT"
  echo "SOURCE_REF_INPUT=$REF"
  echo "XXMESH_REF_INPUT=${XXMESH_REF_INPUT:-}"
  echo "ASSET_HASH=$ASSET_HASH"
  echo "VARIANT_CLONE_SH=$VARIANT_CLONE_SH"
  echo "VARIANT_CLONE_REPO=$VARIANT_CLONE_REPO"
  echo "VARIANT_CONFIG_EXTRA=$VARIANT_CONFIG_EXTRA"
  echo "VARIANT_CONFIG_ASSERT=$VARIANT_CONFIG_ASSERT"
  echo "VARIANT_PACKAGES_FILE=$VARIANT_PACKAGES_FILE"
  echo "VARIANT_ADD_XXMESH=$VARIANT_ADD_XXMESH"
  echo "VARIANT_VERIFY_IMAGE_EXTRA=$VARIANT_VERIFY_IMAGE_EXTRA"
} >> "$GITHUB_ENV"

echo "board=$BOARD variant=$VARIANT_NAME profile=$BOARD_PROFILE dts=$BOARD_DTS ref=$REF"
echo "asset_hash=$ASSET_HASH"
