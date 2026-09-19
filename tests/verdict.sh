#!/usr/bin/env bash
# ============================================================================
# tests/verdict.sh — shared verdict checking for the Surya test scripts.
#
# Every Surya testbench ends with $finish, so vvp exits 0 no matter what the
# testbench printed. Without these helpers a script can report a green exit
# status while its testbench printed FAIL, TIMEOUT or nothing at all. Source
# this file and run simulations through it instead of calling vvp directly.
#
#   sim_expect_pass <log> <pass-regex> <cmd...>
#       Run <cmd>, copy its output to <log> and to stdout, and require:
#         * the command itself exits 0,
#         * at least one line matching <pass-regex>,
#         * no line matching the failure regex below (FAIL / TIMEOUT /
#           MISMATCH / ERROR / FATAL / UNSUPPORTED).
#       Anything else -> the calling script exits 1.
#
#   sim_expect_fail <log> <fail-regex> <cmd...>
#       Negative control. Require a line matching <fail-regex> and NO pass
#       verdict, i.e. the deliberately broken check really did trip. A control
#       that "passes" is itself a failure and exits 1.
#
#   build_sim <log> <iverilog-args...>
#       Build and propagate iverilog's exit status (the old scripts piped it
#       through grep, which threw that status away).
# ============================================================================

# Lines that mean "this run is bad" wherever they appear in the output.
SURYA_BAD_RE='\bFAIL(ED|URE)?\b|\bTIMEOUT\b|\bMISMATCH\b|\bERROR\b|\bFATAL\b|\bUNSUPPORTED\b'
# Lines that mean "this run reached a good verdict".
SURYA_GOOD_RE='\bPASS(ED)?\b'

_surya_run() {   # <log> <cmd...>  -> exit status left in SURYA_RC
  local log="$1"; shift
  mkdir -p "$(dirname "$log")"
  SURYA_RC=0
  "$@" > "$log" 2>&1 || SURYA_RC=$?
  cat "$log"
}

sim_expect_pass() {   # <log> <pass-regex> <cmd...>
  local log="$1" good="$2"; shift 2
  _surya_run "$log" "$@"
  if [ "$SURYA_RC" -ne 0 ]; then
    echo "VERDICT: simulator exited $SURYA_RC (expected 0) -- see $log" >&2
    exit 1
  fi
  if grep -aqE "$SURYA_BAD_RE" "$log"; then
    echo "VERDICT: testbench reported a failure -- see $log" >&2
    exit 1
  fi
  if ! grep -aqE "$good" "$log"; then
    echo "VERDICT: no verdict line matching '$good' in the output -- see $log" >&2
    exit 1
  fi
}

sim_expect_fail() {   # <log> <fail-regex> <cmd...>
  local log="$1" bad="$2"; shift 2
  _surya_run "$log" "$@"
  if [ "$SURYA_RC" -ne 0 ]; then
    echo "VERDICT: negative control: simulator exited $SURYA_RC (expected 0) -- see $log" >&2
    exit 1
  fi
  if ! grep -aqE "$bad" "$log"; then
    echo "VERDICT: negative control did not trip -- the check is not load-bearing -- see $log" >&2
    exit 1
  fi
  if grep -aqE "$SURYA_GOOD_RE" "$log"; then
    echo "VERDICT: negative control still reported a pass verdict -- see $log" >&2
    exit 1
  fi
  echo "[negctrl] control tripped as designed (this is the expected outcome)"
}

build_sim() {   # <log> <iverilog-args...>
  local log="$1"; shift
  mkdir -p "$(dirname "$log")"
  local rc=0
  "$@" > "$log" 2>&1 || rc=$?
  grep -viE "sorry|warning" "$log" || true
  if [ "$rc" -ne 0 ]; then
    echo "VERDICT: iverilog failed (exit $rc) -- see $log" >&2
    exit 1
  fi
}
