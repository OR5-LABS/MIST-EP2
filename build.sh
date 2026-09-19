#!/usr/bin/env bash
# Build & run the Surya GPU/GPGPU control-plane smoke under Icarus Verilog.
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
G=shared/gandiva/rtl
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
mkdir -p sim programs/build

# compile the smoke (.text.init at IMEM 0 via the shared link.ld)
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/surya_smoke.S -o programs/build/surya_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/surya_smoke.elf programs/build/surya_smoke.bin
python shared/sw/bin2hex.py programs/build/surya_smoke.bin programs/build/surya_smoke.hex

# compile the 8-lane SIMT directed test (widened datapath + shuffle-down + reduce)
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/surya_simt8.S -o programs/build/surya_simt8.elf
"$OBJCOPY" -O binary -j .text programs/build/surya_simt8.elf programs/build/surya_simt8.bin
python shared/sw/bin2hex.py programs/build/surya_simt8.bin programs/build/surya_simt8.hex

echo "Building Surya SoC (DISTINCT surya_core with 8-lane SIMT execute stage)..."
"$IVL" -g2012 -I "$G" -I rtl -o sim/tb_surya \
  "$G/gandiva_pkg.sv" "$G/gandiva_alu.sv" "$G/gandiva_muldiv.sv" "$G/gandiva_immgen.sv" \
  "$G/gandiva_rvc.sv" \
  rtl/surya_core.sv rtl/surya_soc.sv tb/tb_surya.sv 2>&1 | grep -viE "sorry|warning" || true

echo "Running Surya GPU control smoke..."
"$VVP" sim/tb_surya +IMEM="$(pwd)/programs/build/surya_smoke.hex"

echo "Running Surya 8-lane SIMT directed test (widen + shuffle-down + reduce)..."
"$VVP" sim/tb_surya +IMEM="$(pwd)/programs/build/surya_simt8.hex"
