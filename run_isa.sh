#!/usr/bin/env bash
# ============================================================================
# run_isa.sh — build & run the OFFICIAL riscv-tests ISA suites on Surya.
#
# Sources: third_party/riscv-tests (vendored unmodified, 3-clause BSD) built
# against third_party/env (Surya's own bare-metal environment, MIT). Each test
# is linked at 0x0 — surya_core resets its PC to 0 — and runs on the real
# surya_core inside tb/surya_isa_soc.sv, a unified-RAM SoC that keeps the same
# core instance and the same tohost address (0x2000_0000) as surya_soc.
#
#   ./run_isa.sh                 # run every suite Surya can run
#   ./run_isa.sh rv32ui          # run one suite
#   ./run_isa.sh -t add lw mul   # run named tests only
#
# PASS = the test stores 1 to tohost. Anything else (its own FAIL code, no
# tohost write inside the cycle budget, a build error) counts as a failure.
# Prints per-test PASS/FAIL, the skipped suites with their reasons, a total,
# and exits non-zero if anything failed.
# ============================================================================
set -uo pipefail
cd "$(dirname "$0")"

IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
TP=third_party/riscv-tests
ENV=third_party/env
BUILD=build/isa
MAXCYC=500000
# -march is chosen per suite: only the suite under test enables its extension,
# so the assembler cannot quietly compress an rv32ui test body into RVC.
march_for() {
  case "$1" in
    rv32ua) echo rv32ima_zicsr_zifencei ;;
    rv32uc) echo rv32imac_zicsr_zifencei ;;
    *)      echo rv32im_zicsr_zifencei ;;
  esac
}

mkdir -p sim "$BUILD"

# ---- suites Surya can run --------------------------------------------------
# rv32ui/rv32um cover the RV32IM base the README claims. rv32ua and rv32uc are
# run too because surya_core really does decode the A extension (LR/SC/AMO, see
# the OP_AMO block) and fetches RV32C via gandiva_rvc; a suite that exercises
# implemented hardware belongs in the run, not in the skip list.
SUITES="rv32ui rv32um rv32ua rv32uc"
ALL_SUITES="$SUITES"
ONLY=""
if [ "${1:-}" = "-t" ]; then shift; ONLY="$*"; elif [ $# -gt 0 ]; then SUITES="$*"; fi

# ---- suites / tests that are deliberately NOT run, with the reason ---------
# Nothing here is silently dropped: every line is printed in the summary.
SKIP_SUITES=(
  "rv32mi|the machine-mode suite needs CSRs (mtvec/mepc/mcause/mstatus), MRET and taken exceptions; surya_core decodes the whole SYSTEM opcode as a NOP and has no trap machinery (rtl/surya_core.sv, 'OP_SYSTEM: ;  // treat as nop')"
  "rv32si|supervisor suite: Surya implements neither S-mode nor virtual memory"
  "rv32uf rv32ud|Surya has no floating-point unit (integer SIMT lanes only)"
  "rv32uzb* rv32uzicond|Surya implements no bit-manipulation or Zicond extensions"
)

echo "Building Surya ISA-compliance simulation (surya_core + surya_isa_soc)..."
if ! "$IVL" -g2012 -I "$G" -I rtl -o sim/tb_surya_isa \
      "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_muldiv.sv" \
      "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
      rtl/surya_core.sv tb/surya_isa_soc.sv tb/tb_surya_isa.sv \
      > "$BUILD/iverilog.log" 2>&1; then
  grep -viE "sorry|warning" "$BUILD/iverilog.log" || true
  echo "iverilog failed -- see $BUILD/iverilog.log" >&2
  exit 1
fi
grep -viE "sorry|warning" "$BUILD/iverilog.log" || true

pass=0; fail=0; failed=""

run_one() {   # <suite> <src>
  local suite="$1" src="$2" t march
  t=$(basename "$src" .S)
  march=$(march_for "$suite")
  if ! "$GCC" -march=$march -mabi=ilp32 -nostdlib -nostartfiles -static -fno-pic \
       -Wl,--no-relax -I "$ENV" -I "$TP/isa/macros/scalar" -T "$ENV/link.ld" \
       "$src" -o "$BUILD/$t.elf" > "$BUILD/$t.cc.log" 2>&1; then
    printf "  %-10s %-10s BUILD-ERROR (see %s)\n" "$suite" "$t" "$BUILD/$t.cc.log"
    fail=$((fail+1)); failed="$failed $suite/$t(build)"; return
  fi
  "$OBJCOPY" -O binary "$BUILD/$t.elf" "$BUILD/$t.bin"
  python shared/sw/bin2hex.py "$BUILD/$t.bin" "$BUILD/$t.hex" > /dev/null
  "$VVP" sim/tb_surya_isa "+HEX=$BUILD/$t.hex" "+MAXCYC=$MAXCYC" \
      > "$BUILD/$t.run.log" 2>&1
  local verdict
  verdict=$(grep -aoE '^ISA: (PASS|FAIL.*)$' "$BUILD/$t.run.log" | head -1)
  if [ "$verdict" = "ISA: PASS" ]; then
    printf "  %-10s %-10s PASS\n" "$suite" "$t"; pass=$((pass+1))
  else
    printf "  %-10s %-10s %s\n" "$suite" "$t" "${verdict:-ISA: FAIL (no verdict line)}"
    fail=$((fail+1)); failed="$failed $suite/$t"
  fi
}

if [ -n "$ONLY" ]; then
  for t in $ONLY; do
    found=""
    for d in $ALL_SUITES; do
      [ -f "$TP/isa/$d/$t.S" ] && { run_one "$d" "$TP/isa/$d/$t.S"; found=1; break; }
    done
    [ -n "$found" ] || { echo "  no such test: $t" >&2; fail=$((fail+1)); failed="$failed $t(missing)"; }
  done
else
  for d in $SUITES; do
    echo "---- $d ----"
    n=0
    for src in "$TP/isa/$d"/*.S; do
      [ -f "$src" ] || continue
      run_one "$d" "$src"; n=$((n+1))
    done
    [ "$n" -gt 0 ] || { echo "  no tests found in $TP/isa/$d" >&2; fail=$((fail+1)); failed="$failed $d(empty)"; }
  done
fi

echo "---- skipped (not vendored, not run) ----"
for e in "${SKIP_SUITES[@]}"; do
  printf "  SKIP %-22s %s\n" "${e%%|*}" "${e#*|}"
done

echo "========================================================================"
echo "Surya official riscv-tests: $pass passed, $fail failed of $((pass+fail))"
if [ -n "$failed" ]; then
  echo "FAILING:$failed"
  exit 1
fi
if [ "$pass" -eq 0 ]; then
  echo "no tests ran" >&2
  exit 1
fi
exit 0
