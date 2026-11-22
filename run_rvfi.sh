#!/usr/bin/env bash
# Build & run the Surya RVFI retirement-interface testbench under Icarus Verilog.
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
G=shared/gandiva/rtl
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
  -T shared/sw/link.ld programs/surya_smoke.S -o programs/build/surya_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/surya_smoke.elf programs/build/surya_smoke.bin
"$PYTHON" shared/sw/bin2hex.py programs/build/surya_smoke.bin programs/build/surya_smoke.hex

echo "Building Surya RVFI testbench..."
# gandiva_rvc.sv IS required (surya_core instantiates gandiva_rvc for RV32C fetch).
build_sim build/logs/rvfi-iverilog.log \
  "$IVL" -g2012 -I "$G" -I rtl -o sim/tb_surya_rvfi \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_muldiv.sv" \
  "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/surya_core.sv rtl/surya_soc.sv tb/tb_surya_rvfi.sv

HEX="$(pwd)/programs/build/surya_smoke.hex"

case "${1:-}" in
  negctrl)   # corrupt order check (a)
    echo "Running Surya RVFI checker (+NEGCTRL=1, expecting RVFI: FAIL)..."
    sim_expect_fail build/logs/rvfi-negctrl.log '^RVFI: FAIL' \
      "$VVP" sim/tb_surya_rvfi "+IMEM=$HEX" +NEGCTRL=1
    exit 0 ;;
  negstore)  # corrupt store check (e)
    echo "Running Surya RVFI checker (+NEGCTRL=2, expecting RVFI: FAIL)..."
    sim_expect_fail build/logs/rvfi-negstore.log '^RVFI: FAIL' \
      "$VVP" sim/tb_surya_rvfi "+IMEM=$HEX" +NEGCTRL=2
    exit 0 ;;
  negload)   # corrupt load-rmask check (f)
    echo "Running Surya RVFI checker (+NEGCTRL=3, expecting RVFI: FAIL)..."
    sim_expect_fail build/logs/rvfi-negload.log '^RVFI: FAIL' \
      "$VVP" sim/tb_surya_rvfi "+IMEM=$HEX" +NEGCTRL=3
    exit 0 ;;
esac

echo "Running Surya RVFI checker..."
sim_expect_pass build/logs/rvfi.log '^RVFI: PASS$' \
  "$VVP" sim/tb_surya_rvfi "+IMEM=$HEX"

echo "Running Surya RVFI order-check negative control (+NEGCTRL=1, expecting RVFI: FAIL)..."
sim_expect_fail build/logs/rvfi-negctrl.log '^RVFI: FAIL' \
  "$VVP" sim/tb_surya_rvfi "+IMEM=$HEX" +NEGCTRL=1

echo "Running Surya RVFI store-check negative control (+NEGCTRL=2, expecting RVFI: FAIL)..."
sim_expect_fail build/logs/rvfi-negstore.log '^RVFI: FAIL' \
  "$VVP" sim/tb_surya_rvfi "+IMEM=$HEX" +NEGCTRL=2

echo "Running Surya RVFI load-rmask negative control (+NEGCTRL=3, expecting RVFI: FAIL)..."
sim_expect_fail build/logs/rvfi-negload.log '^RVFI: FAIL' \
  "$VVP" sim/tb_surya_rvfi "+IMEM=$HEX" +NEGCTRL=3
