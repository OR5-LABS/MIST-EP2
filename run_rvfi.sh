#!/usr/bin/env bash
# Build & run the MIST-EP2 RVFI retirement-interface testbench under Icarus Verilog.
#   bash run_rvfi.sh            # checker must PASS, then BOTH negative controls
#                               # must FAIL; the script exits non-zero if any
#                               # outcome is wrong
#   bash run_rvfi.sh negctrl    # order-check control only:      expect "RVFI: FAIL"
#   bash run_rvfi.sh negstore   # store-check control only:      expect "RVFI: FAIL"
#   bash run_rvfi.sh negload    # load-rmask-check control only: expect "RVFI: FAIL"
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

# (re)build the smoke program the TB drives.
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/mist_ep2_smoke.S -o programs/build/mist_ep2_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/mist_ep2_smoke.elf programs/build/mist_ep2_smoke.bin
"$PYTHON" shared/sw/bin2hex.py programs/build/mist_ep2_smoke.bin programs/build/mist_ep2_smoke.hex

echo "Building MIST-EP2 RVFI testbench..."
# three_sipp_esr_rvc.sv IS required (mist_ep2_core instantiates three_sipp_esr_rvc for RV32C fetch).
build_sim build/logs/rvfi-iverilog.log \
  "$IVL" -g2012 -I "$G" -I rtl -o sim/tb_mist_ep2_rvfi \
  "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_muldiv.sv" \
  "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
  rtl/mist_ep2_core.sv rtl/mist_ep2_soc.sv tb/tb_mist_ep2_rvfi.sv

HEX="$(pwd)/programs/build/mist_ep2_smoke.hex"

case "${1:-}" in
  negctrl)   # corrupt order check (a)
    echo "Running MIST-EP2 RVFI checker (+NEGCTRL=1, expecting RVFI: FAIL)..."
    sim_expect_fail build/logs/rvfi-negctrl.log '^RVFI: FAIL' \
      "$VVP" sim/tb_mist_ep2_rvfi "+IMEM=$HEX" +NEGCTRL=1
    exit 0 ;;
  negstore)  # corrupt store check (e)
    echo "Running MIST-EP2 RVFI checker (+NEGCTRL=2, expecting RVFI: FAIL)..."
    sim_expect_fail build/logs/rvfi-negstore.log '^RVFI: FAIL' \
      "$VVP" sim/tb_mist_ep2_rvfi "+IMEM=$HEX" +NEGCTRL=2
    exit 0 ;;
  negload)   # corrupt load-rmask check (f)
    echo "Running MIST-EP2 RVFI checker (+NEGCTRL=3, expecting RVFI: FAIL)..."
    sim_expect_fail build/logs/rvfi-negload.log '^RVFI: FAIL' \
      "$VVP" sim/tb_mist_ep2_rvfi "+IMEM=$HEX" +NEGCTRL=3
    exit 0 ;;
esac

echo "Running MIST-EP2 RVFI checker..."
sim_expect_pass build/logs/rvfi.log '^RVFI: PASS$' \
  "$VVP" sim/tb_mist_ep2_rvfi "+IMEM=$HEX"

echo "Running MIST-EP2 RVFI order-check negative control (+NEGCTRL=1, expecting RVFI: FAIL)..."
sim_expect_fail build/logs/rvfi-negctrl.log '^RVFI: FAIL' \
  "$VVP" sim/tb_mist_ep2_rvfi "+IMEM=$HEX" +NEGCTRL=1

echo "Running MIST-EP2 RVFI store-check negative control (+NEGCTRL=2, expecting RVFI: FAIL)..."
sim_expect_fail build/logs/rvfi-negstore.log '^RVFI: FAIL' \
  "$VVP" sim/tb_mist_ep2_rvfi "+IMEM=$HEX" +NEGCTRL=2

echo "Running MIST-EP2 RVFI load-rmask negative control (+NEGCTRL=3, expecting RVFI: FAIL)..."
sim_expect_fail build/logs/rvfi-negload.log '^RVFI: FAIL' \
  "$VVP" sim/tb_mist_ep2_rvfi "+IMEM=$HEX" +NEGCTRL=3
