#!/bin/bash
# 板型参数表（单一事实源）：新增机型只需在此追加一项，并在 boards/<board>/ 放资产。
#
# 用法：source scripts/board-variants.sh && board_load <board>
# 输出变量：BOARD / BOARD_PROFILE / BOARD_DTS / BOARD_COMPAT
BOARD_ALL='pt1570-r10 pt1570-h10-cu'

board_load() {
  case "${1:-}" in
    pt1570-r10)
      BOARD='pt1570-r10'
      BOARD_PROFILE='youhua_pt1570_r10_4ge'
      BOARD_DTS='rtl9617c-pt1570-r10-4ge'
      BOARD_COMPAT='youhua,pt1570-r10-4ge'
      ;;
    pt1570-h10-cu)
      BOARD='pt1570-h10-cu'
      BOARD_PROFILE='youhua_pt1570_h10_cu_2p5g'
      BOARD_DTS='rtl9617c-pt1570-h10-cu'
      BOARD_COMPAT='youhua,pt1570-h10-cu-2p5g'
      ;;
    *)
      echo "::error::unknown board: $1 (valid: $BOARD_ALL)" >&2
      return 1
      ;;
  esac
}
