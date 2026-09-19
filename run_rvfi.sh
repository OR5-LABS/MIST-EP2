#!/usr/bin/env bash
# Build & run the Surya RVFI retirement-interface testbench under Icarus Verilog.
#   bash run_rvfi.sh            # normal: expect "RVFI: PASS"
#   bash run_rvfi.sh negctrl    # negative control: expect "RVFI: FAIL"
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build

# (re)build the smoke program the TB drives.
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/surya_smoke.S -o programs/build/surya_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/surya_smoke.elf programs/build/surya_smoke.bin
python shared/sw/bin2hex.py programs/build/surya_smoke.bin programs/build/surya_smoke.hex

echo "Building Surya RVFI testbench..."
# gandiva_rvc.sv IS required (surya_core instantiates gandiva_rvc for RV32C fetch).
"$IVL" -g2012 -I "$G" -I rtl -o sim/tb_surya_rvfi \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_muldiv.sv" \
  "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/surya_core.sv rtl/surya_soc.sv tb/tb_surya_rvfi.sv \
  2>&1 | grep -viE "sorry|warning" || true

ARG=""
if [ "${1:-}" = "negctrl" ]; then ARG="+NEGCTRL=1"; fi   # corrupt order check (a)
if [ "${1:-}" = "negstore" ]; then ARG="+NEGCTRL=2"; fi  # corrupt store check (e)
echo "Running Surya RVFI checker ${ARG}..."
"$VVP" sim/tb_surya_rvfi +IMEM="$(pwd)/programs/build/surya_smoke.hex" $ARG
