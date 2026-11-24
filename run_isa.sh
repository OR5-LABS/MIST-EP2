#!/usr/bin/env bash
# ============================================================================
# run_isa.sh — build & run the OFFICIAL riscv-tests ISA suites on MIST-EP2.
# Uses cycle-accurate Verilator for rapid execution.
# ============================================================================
set -uo pipefail
cd "$(dirname "$0")"

TC="${RISCV_TC:-}"
GCC=""
OBJCOPY=""
if [[ -n "$TC" && -x "$TC/riscv-none-elf-gcc" ]]; then
  GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
elif [[ -n "$TC" && -x "$TC/riscv64-unknown-elf-gcc" ]]; then
  GCC="$TC/riscv64-unknown-elf-gcc"; OBJCOPY="$TC/riscv64-unknown-elf-objcopy"
elif command -v riscv-none-elf-gcc &>/dev/null; then
  GCC=$(command -v riscv-none-elf-gcc); OBJCOPY=$(command -v riscv-none-elf-objcopy)
elif command -v riscv64-unknown-elf-gcc &>/dev/null; then
  GCC=$(command -v riscv64-unknown-elf-gcc); OBJCOPY=$(command -v riscv64-unknown-elf-objcopy)
elif command -v riscv64-elf-gcc &>/dev/null; then
  GCC=$(command -v riscv64-elf-gcc); OBJCOPY=$(command -v riscv64-elf-objcopy)
elif command -v riscv32-unknown-elf-gcc &>/dev/null; then
  GCC=$(command -v riscv32-unknown-elf-gcc); OBJCOPY=$(command -v riscv32-unknown-elf-objcopy)
fi

if [[ -z "$GCC" ]]; then
  echo "ERROR: RISC-V GCC not found." >&2
  exit 1
fi

VERILATOR="${VERILATOR:-verilator}"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/three_sipp_esr/rtl
TP=third_party/riscv-tests
ENV=third_party/env
BUILD=build/isa
MAXCYC=500000

march_for() {
  case "$1" in
    rv32ua) echo rv32ima_zicsr_zifencei ;;
    rv32uc) echo rv32imac_zicsr_zifencei ;;
    *)      echo rv32im_zicsr_zifencei ;;
  esac
}

mkdir -p sim "$BUILD"

SUITES="rv32ui rv32um rv32ua rv32uc"
ALL_SUITES="$SUITES"
ONLY=""
if [ "${1:-}" = "-t" ]; then shift; ONLY="$*"; elif [ $# -gt 0 ]; then SUITES="$*"; fi

SKIP_SUITES=(
  "rv32mi|the machine-mode suite needs CSRs (mtvec/mepc/mcause/mstatus), MRET and taken exceptions; mist_ep2_core decodes the whole SYSTEM opcode as a NOP and has no trap machinery (rtl/mist_ep2_core.sv, 'OP_SYSTEM: ;  // treat as nop')"
  "rv32si|supervisor suite: MIST-EP2 implements neither S-mode nor virtual memory"
  "rv32uf rv32ud|MIST-EP2 has no floating-point unit (integer SIMT lanes only)"
  "rv32uzb* rv32uzicond|MIST-EP2 implements no bit-manipulation or Zicond extensions"
)

echo "Building MIST-EP2 ISA-compliance simulation (mist_ep2_core + mist_ep2_isa_soc)..."
if [ ! -x sim/Vtb_mist_ep2_isa ]; then
  $VERILATOR --binary --timing -Wno-lint -Wno-UNOPTFLAT -Wno-fatal \
    -I"$G" -Irtl \
    "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_muldiv.sv" \
    "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
    rtl/mist_ep2_core.sv tb/mist_ep2_isa_soc.sv tb/tb_mist_ep2_isa.sv \
    --top-module tb_mist_ep2_isa -o "$(pwd)/sim/Vtb_mist_ep2_isa" > "$BUILD/verilator_build.log" 2>&1 || true
fi

SIM_RUNNER=""
if [[ -x sim/Vtb_mist_ep2_isa ]]; then
  SIM_RUNNER="./sim/Vtb_mist_ep2_isa"
else
  echo "Verilator binary not found, falling back to Icarus..."
  "$IVL" -g2012 -I "$G" -I rtl -o sim/tb_mist_ep2_isa \
    "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_muldiv.sv" \
    "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
    rtl/mist_ep2_core.sv tb/mist_ep2_isa_soc.sv tb/tb_mist_ep2_isa.sv \
    > "$BUILD/iverilog.log" 2>&1
  SIM_RUNNER="$VVP sim/tb_mist_ep2_isa"
fi

pass=0; fail=0; failed=""

run_one() {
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
  python3 shared/sw/bin2hex.py "$BUILD/$t.bin" "$BUILD/$t.hex" > /dev/null
  $SIM_RUNNER "+HEX=$BUILD/$t.hex" "+MAXCYC=$MAXCYC" > "$BUILD/$t.run.log" 2>&1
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
echo "MIST-EP2 official riscv-tests: $pass passed, $fail failed of $((pass+fail))"
if [ -n "$failed" ]; then
  echo "FAILING:$failed"
  exit 1
fi
if [ "$pass" -eq 0 ]; then
  echo "no tests ran" >&2
  exit 1
fi
exit 0
