#!/usr/bin/env bash
# build.sh — build and run MIST-EP2 (RV32IMAC with eight SIMT lanes) in Verilator.
#   ./build.sh [sim]       directed programs: scalar core, SIMT instructions, rules and traps
#   ./build.sh rvfi [neg]  check of the RVFI trace, or its negative control
#   ./build.sh clean
set -euo pipefail
cd "$(dirname "$0")"
ACTION="${1:-sim}"; VERILATOR="${VERILATOR:-verilator}"; source rtl/files.sh
[[ "$ACTION" == clean ]] && { rm -rf sim programs/build obj_dir; echo "Cleaned."; exit 0; }
mkdir -p sim programs/build; V="$VERILATOR --binary --timing -j 2 -fno-life -Wno-fatal -Wno-lint -I$K"
python3 programs/build_smoke.py

if [[ "$ACTION" == rvfi ]]; then
  $V -DRISCV_FORMAL --top-module tb_mist_ep2_rvfi --Mdir sim/rvfi_obj $F rtl/mist_ep2_soc.sv tb/tb_mist_ep2_rvfi.sv > sim/rvfi_build.log 2>&1 || { tail -20 sim/rvfi_build.log; exit 1; }
  if [[ "${2:-}" == neg ]]; then want=FAIL; NEG=+NEG=1; echo "== NEGATIVE CONTROL (expect RVFI: FAIL) =="; else want=PASS; NEG=; echo "== RVFI self-check =="; fi
  out="$(sim/rvfi_obj/Vtb_mist_ep2_rvfi +IMEM=programs/build/smoke.hex $NEG 2>&1 || true)"; printf '%s\n' "$out"
  grep -q "^RVFI: $want" <<< "$out" || { echo "ERROR: expected RVFI: $want"; exit 1; }
  [[ $want == FAIL ]] || ! grep -q '^RVFI: FAIL' <<< "$out" || exit 1
  exit 0
fi

PRE=""; for p in ${RISCV_TC:+"$RISCV_TC/riscv-none-elf-"} riscv-none-elf- riscv64-unknown-elf- riscv64-elf- riscv32-unknown-elf-; do command -v "${p}gcc" > /dev/null && { PRE=$p; break; }; done
[ -n "$PRE" ] || { echo "ERROR: RISC-V GCC not found."; exit 1; }
for p in mist_ep2_smoke mist_ep2_simt8 simt_rules; do
  "${PRE}gcc" -march=rv32ima_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax -T shared/sw/link.ld programs/$p.S -o programs/build/$p.elf
  "${PRE}objcopy" -O binary -j .text programs/build/$p.elf programs/build/$p.bin
  python3 shared/sw/bin2hex.py programs/build/$p.bin programs/build/$p.hex > /dev/null
done
$V --top-module tb_mist_ep2 --Mdir sim/obj $F rtl/mist_ep2_soc.sv tb/tb_mist_ep2.sv > sim/build.log 2>&1 || { tail -20 sim/build.log; exit 1; }
st=0
for p in smoke mist_ep2_smoke mist_ep2_simt8 simt_rules; do
  echo "== $p =="; sim/obj/Vtb_mist_ep2 +IMEM=programs/build/$p.hex | tee sim/$p.log; grep -q '^\[TB\] PASS' sim/$p.log && ! grep -qE '^\[TB\] (FAIL|TIMEOUT)|^FATAL' sim/$p.log || st=1
done
exit $st
