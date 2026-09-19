#!/usr/bin/env bash
# Build & run the Surya RISC-V Debug-Module testbench under Icarus Verilog.
#   bash run_debug.sh            # normal: expect "DEBUG: PASS"
#   bash run_debug.sh negctrl    # negative control: expect "DEBUG: FAIL"
#
# Builds surya_core with -DRISCV_DEBUG so the in-core Debug-Module overlay
# (haltreq -> halt+dpc+cause, abstract GPR read/write, resumereq) is present.
# The compliance / SoC build never defines RISCV_DEBUG, so it is unaffected.
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build

# (re)build the debug program the TB drives.
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/surya_debug.S -o programs/build/surya_debug.elf
"$OBJCOPY" -O binary -j .text programs/build/surya_debug.elf programs/build/surya_debug.bin
python shared/sw/bin2hex.py programs/build/surya_debug.bin programs/build/surya_debug.hex

echo "Building Surya Debug-Module testbench (-DRISCV_DEBUG)..."
"$IVL" -g2012 -DRISCV_DEBUG -I "$G" -I rtl -o sim/tb_surya_debug \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_muldiv.sv" \
  "$G/gandiva_immgen.sv" "$G/gandiva_rvc.sv" \
  rtl/surya_core.sv tb/tb_surya_debug.sv \
  2>&1 | grep -viE "sorry|warning" || true

ARG=""
if [ "${1:-}" = "negctrl" ]; then ARG="+NEGCTRL=1"; fi
echo "Running Surya Debug-Module checker ${ARG}..."
"$VVP" sim/tb_surya_debug +IMEM="$(pwd)/programs/build/surya_debug.hex" $ARG
