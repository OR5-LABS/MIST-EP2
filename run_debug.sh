#!/usr/bin/env bash
# Build & run the MIST-EP2 RISC-V Debug-Module testbench under Icarus Verilog.
#   bash run_debug.sh            # checker must PASS, then the negative control
#                                # must FAIL; the script exits non-zero if
#                                # either outcome is wrong
#   bash run_debug.sh negctrl    # negative control only: the testbench MUST
#                                # report "DEBUG: FAIL" and the script exits 0
#
# Builds mist_ep2_core with -DRISCV_DEBUG so the in-core Debug-Module overlay
# (haltreq -> halt+dpc+cause, abstract GPR read/write, resumereq) is present.
# The compliance / SoC build never defines RISCV_DEBUG, so it is unaffected.
set -euo pipefail
cd "$(dirname "$0")"
. tests/verdict.sh
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/three_sipp_esr/rtl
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
PYTHON="${PYTHON:-$(command -v python3 || command -v python)}"
mkdir -p sim programs/build build/logs

# (re)build the debug program the TB drives.
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/mist_ep2_debug.S -o programs/build/mist_ep2_debug.elf
"$OBJCOPY" -O binary -j .text programs/build/mist_ep2_debug.elf programs/build/mist_ep2_debug.bin
"$PYTHON" shared/sw/bin2hex.py programs/build/mist_ep2_debug.bin programs/build/mist_ep2_debug.hex

echo "Building MIST-EP2 Debug-Module testbench (-DRISCV_DEBUG)..."
build_sim build/logs/debug-iverilog.log \
  "$IVL" -g2012 -DRISCV_DEBUG -I "$G" -I rtl -o sim/tb_mist_ep2_debug \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_muldiv.sv" \
  "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
  rtl/mist_ep2_core.sv tb/tb_mist_ep2_debug.sv

HEX="$(pwd)/programs/build/mist_ep2_debug.hex"

if [ "${1:-}" = "negctrl" ]; then
  # Negative control only. The TB skips the abstract WRITE of x6, so the final
  # "DRAM[0] == debug-written x6" check MUST fail. A pass here would mean the
  # check is not load-bearing, and the script exits non-zero.
  echo "Running MIST-EP2 Debug-Module checker (+NEGCTRL=1, expecting DEBUG: FAIL)..."
  sim_expect_fail build/logs/debug-negctrl.log '^DEBUG: FAIL' \
    "$VVP" sim/tb_mist_ep2_debug "+IMEM=$HEX" +NEGCTRL=1
  exit 0
fi

echo "Running MIST-EP2 Debug-Module checker..."
sim_expect_pass build/logs/debug.log '^DEBUG: PASS$' \
  "$VVP" sim/tb_mist_ep2_debug "+IMEM=$HEX"

echo "Running MIST-EP2 Debug-Module negative control (+NEGCTRL=1, expecting DEBUG: FAIL)..."
sim_expect_fail build/logs/debug-negctrl.log '^DEBUG: FAIL' \
  "$VVP" sim/tb_mist_ep2_debug "+IMEM=$HEX" +NEGCTRL=1
