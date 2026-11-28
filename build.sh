#!/usr/bin/env bash
# ============================================================================
# build.sh — build & run MIST-EP2 (RV32IMAC 8-lane SIMT GPU core).
#
#   ./build.sh [sim|coremark|dhrystone|bench|isa|arch|arch-sim|clean]
#
#   sim / default   build & run GPU smoke & 8-lane SIMT tests via Verilator
#   coremark        run CoreMark 1.0 benchmark (10 iterations via Verilator)
#   dhrystone       run Dhrystone 2.1 benchmark (cycle-accurate Verilator)
#   bench           run full Verilator benchmark suite (CoreMark + Dhrystone + report)
#   isa             run official Berkeley riscv-tests ISA suite
#   arch            run the official riscv-arch-test suite (arch-sim: build only)
#   clean           remove simulation and build artifacts
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")"

ACTION="${1:-sim}"
G=shared/three_sipp_esr/rtl
VERILATOR="${VERILATOR:-verilator}"
IVL="${IVERILOG:-iverilog}"
VVP="${VVP:-vvp}"
PYTHON="${PYTHON:-$(command -v python3 || command -v python)}"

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

if [[ "$ACTION" == "clean" ]]; then
  rm -rf sim programs/build build/logs build/isa obj_dir *.vcd
  make -C bench clean 2>/dev/null || true
  echo "Cleaned build and simulation artifacts."
  exit 0
fi

if [[ -z "$GCC" ]]; then
  echo "ERROR: RISC-V GCC not found." >&2
  exit 1
fi

mkdir -p sim programs/build build/logs

# ---- RISC-V Architecture Test (official riscv-arch-test 2.7.4) ---------------
if [[ "$ACTION" == "arch-sim" || "$ACTION" == "arch" ]]; then
  mkdir -p sim
  echo "Building MIST-EP2 (scalar RV32IMAC control core) architecture-test simulator..."
  "$VERILATOR" --binary --timing -Wno-lint -Wno-UNOPTFLAT -Wno-fatal -j 0 \
    -I"$G" -Irtl -Itb \
    "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_muldiv.sv" \
    "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
    rtl/mist_ep2_core.sv tb/mist_ep2_isa_soc.sv \
    tb/tb_mist_ep2_arch.sv --top-module tb_mist_ep2_arch --Mdir sim -o tb_mist_ep2_arch \
    > sim/verilator_arch.log 2>&1 || { cat sim/verilator_arch.log; echo "ERROR: arch simulator build failed"; exit 1; }
  if [[ "$ACTION" == "arch" ]]; then
    echo "Running RISC-V Architecture Test suite..."
    exec "$PYTHON" arch-test/run_arch_test.py "${@:2}"
  fi
  exit 0
fi

# ---- Benchmark Targets -----------------------------------------------------
if [[ "$ACTION" == "dhrystone" ]]; then
  bash dhrystone/run_dhrystone.sh
  exit $?
fi

if [[ "$ACTION" == "coremark" ]]; then
  bash coremark/run_coremark_10.sh
  exit $?
fi

if [[ "$ACTION" == "bench" ]]; then
  echo "Running MIST-EP2 benchmark suite (CoreMark + Dhrystone) via Verilator..."
  make -C bench all \
    ${ITERATIONS:+ITERATIONS="$ITERATIONS"} \
    ${NUM_RUNS:+NUM_RUNS="$NUM_RUNS"}
  exit $?
fi

if [[ "$ACTION" == "isa" ]]; then
  bash run_isa.sh
  exit $?
fi

# ---- Default / Sim Target (Verilator-First) --------------------------------
# compile the smoke
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/mist_ep2_smoke.S -o programs/build/mist_ep2_smoke.elf
"$OBJCOPY" -O binary -j .text programs/build/mist_ep2_smoke.elf programs/build/mist_ep2_smoke.bin
"$PYTHON" shared/sw/bin2hex.py programs/build/mist_ep2_smoke.bin programs/build/mist_ep2_smoke.hex

# compile the 8-lane SIMT directed test
"$GCC" -march=rv32im_zicsr -mabi=ilp32 -nostdlib -nostartfiles -Wl,--no-relax \
  -T shared/sw/link.ld programs/mist_ep2_simt8.S -o programs/build/mist_ep2_simt8.elf
"$OBJCOPY" -O binary -j .text programs/build/mist_ep2_simt8.elf programs/build/mist_ep2_simt8.bin
"$PYTHON" shared/sw/bin2hex.py programs/build/mist_ep2_simt8.bin programs/build/mist_ep2_simt8.hex

echo "Building MIST-EP2 simulation model with Verilator..."
if [ ! -x sim/Vtb_mist_ep2 ]; then
  $VERILATOR --binary --timing -Wno-lint -Wno-UNOPTFLAT -Wno-fatal \
    -I"$G" -Irtl \
    "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_muldiv.sv" \
    "$G/three_sipp_esr_immgen.sv" "$G/three_sipp_esr_rvc.sv" \
    rtl/mist_ep2_core.sv rtl/mist_ep2_soc.sv tb/tb_mist_ep2.sv \
    --top-module tb_mist_ep2 -o "$(pwd)/sim/Vtb_mist_ep2" > build/logs/verilator_build.log 2>&1 || {
      echo "Verilator build failed, falling back to Icarus..."
      "$IVL" -g2012 -I "$G" -I rtl -o sim/tb_mist_ep2 \
        "$G/three_sipp_esr_pkg.sv" "$G/three_sipp_esr_alu.sv" "$G/three_sipp_esr_muldiv.sv" "$G/three_sipp_esr_immgen.sv" \
        "$G/three_sipp_esr_rvc.sv" rtl/mist_ep2_core.sv rtl/mist_ep2_soc.sv tb/tb_mist_ep2.sv
  }
fi

SIM_RUNNER=""
if [[ -x sim/Vtb_mist_ep2 ]]; then
  SIM_RUNNER="./sim/Vtb_mist_ep2"
else
  SIM_RUNNER="$VVP sim/tb_mist_ep2"
fi

echo "Running MIST-EP2 GPU control smoke..."
out1=$($SIM_RUNNER "+IMEM=$(pwd)/programs/build/mist_ep2_smoke.hex" 2>&1)
echo "$out1" | tee build/logs/build-smoke.log
if ! echo "$out1" | grep -q '^\[TB\] PASS' || echo "$out1" | grep -qE '^\[TB\] (FAIL|TIMEOUT)'; then
  echo "ERROR: smoke test failed"; exit 1
fi

echo "Running MIST-EP2 8-lane SIMT directed test (widen + shuffle-down + reduce)..."
out2=$($SIM_RUNNER "+IMEM=$(pwd)/programs/build/mist_ep2_simt8.hex" 2>&1)
echo "$out2" | tee build/logs/build-simt8.log
if ! echo "$out2" | grep -q '^\[TB\] PASS' || echo "$out2" | grep -qE '^\[TB\] (FAIL|TIMEOUT)'; then
  echo "ERROR: SIMT directed test failed"; exit 1
fi

echo "Running MIST-EP2 reset-coherence check (SIMT control state must clear on rst)..."
out3=$($SIM_RUNNER "+IMEM=$(pwd)/programs/build/mist_ep2_simt8.hex" +RESETCHK=1 2>&1)
echo "$out3" | tee build/logs/build-reset.log
if ! echo "$out3" | grep -q '^RESET: PASS' || echo "$out3" | grep -qE 'RESET: FAIL'; then
  echo "ERROR: reset-coherence check failed"; exit 1
fi
