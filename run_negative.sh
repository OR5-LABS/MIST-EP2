#!/usr/bin/env bash
# run_negative.sh — exercise the repository's deliberate negative controls.
#
# Each control is a run that is *designed* to fail: it breaks one checked value
# and the testbench must notice. This script passes only when every control is
# caught, so it is the guard that keeps the self-checks honest — if a checker
# silently stopped checking, the control would start "passing" and this script
# would exit non-zero.
#
#   ./run_negative.sh
set -uo pipefail
cd "$(dirname "$0")"

status=0
run_control() {  # $1 = label, $2... = command
  local label="$1"; shift
  echo "== negative control: $label =="
  if "$@"; then
    echo "  control caught as designed: $label"
  else
    echo "  ERROR: control NOT caught (the broken check was not detected): $label"
    status=1
  fi
}

# Debug-Module control: the DM's write to x9 is skipped, so the value the
# program stores no longer matches -> tb_mist_ep2_debug must print DEBUG: FAIL,
# and run_debug.sh neg exits 0 only when it does.
run_control "debug module (run_debug.sh neg)" bash run_debug.sh neg

# RVFI control: one rvfi_order tick is skipped -> tb_mist_ep2_rvfi must print
# RVFI: FAIL, and build.sh rvfi neg exits 0 only when it does.
run_control "RVFI channel (build.sh rvfi neg)" bash build.sh rvfi neg

# SIMT control: one bit of one expected value is wrong -> run_simt.sh neg exits 0 only when exactly that program differs.
SEEDS=3 run_control "SIMT model (run_simt.sh neg)" bash run_simt.sh neg

if [ "$status" = 0 ]; then
  echo "NEGATIVE CONTROLS: all caught"
else
  echo "NEGATIVE CONTROLS: at least one control was not caught"
fi
exit $status
