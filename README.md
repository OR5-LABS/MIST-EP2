<div align="center">

# MIST-EP2

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IMAC-green" alt="ISA"/>
  <img src="https://img.shields.io/badge/Extensions-8--Lane%20SIMT%20%28GPU%29-purple" alt="Extensions"/>
  <img src="https://img.shields.io/badge/Architecture-SIMT%20%2F%20GPU--Class-blue" alt="Architecture"/>
  <img src="https://img.shields.io/badge/License-MIT-green" alt="License"/>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen?logo=google-chrome" alt="Visit or5.org"/></a>
</p>

</div>

A high-throughput, GPU-class **RV32IMAC** SIMT (Single Instruction, Multiple Threads) processor core in synthesizable SystemVerilog. Built around a deterministic multi-cycle control state machine, MIST-EP2 couples a scalar master core (Lane 0) with an 8-lane parallel integer execution engine, a 4-deep hardware divergence mask stack, inter-lane warp shuffle, and parallel adder-tree reduction to accelerate data-parallel compute kernels, image processing, and numerical physics.

<!-- Architectural diagram on hold per project roadmap -->

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC` + 8-Lane SIMT Extensions (Opcode `0x0B`) |
| **Microarchitecture** | Multi-cycle control FSM + 8-Lane parallel SIMT execution engine |
| **Lanes** | 8 identical 32-bit integer ALU lanes with active mask predication |
| **Divergence Control** | Hardware divergence stack (depth 4) supporting `VLT`, `VPUSH`, `VELSE`, `VPOP` |
| **Inter-Lane Interconnect** | Warp shuffle down (`VSHFLDN`), scalar broadcast (`VBCAST`), parallel reduction (`VREDSUM`) |
| **Privilege Modes** | Machine (M) privilege mode |
| **Bus Interfaces** | Zero-latency tightly-coupled Harvard memories (64 KB IMEM, 64 KB DRAM, CLINT, tohost) |
| **Debug** | RISC-V External Debug via JTAG (debug spec 0.13.2, DTM + DM) |
| **Arch Compliance** | Official Berkeley `riscv-tests` user-mode suite (61/61 PASS) |
| **Simulation Engine** | Cycle-accurate Verilator 5.x harness |
| **Target FPGA** | AMD Xilinx Artix-7 100T (Digilent Arty A7) |

---

## Features

- **Predictable, Zero-Hazard Control FSM:** Multi-cycle scalar master core (Lane 0) executes control flow, branches, jumps, and memory transactions without pipeline bubbles or speculative side-channels.
- **8-Way Integer SIMT Datapath:** Dispatches a single instruction stream across 8 parallel ALU lanes with bitmask predication on commits.
- **Hardware Divergence Management:** Depth-4 execution mask stack automatically handles branch divergence and reconvergence across lanes (`VPUSH` on branch condition, `VELSE` for alternate paths, `VPOP` on reconvergence).
- **Flexible Inter-Lane Communication:** Fast lane-to-lane data exchange with scalar-to-vector broadcast (`VBCAST`), intra-warp shuffle down (`VSHFLDN`), and logarithmic adder-tree sum reduction (`VREDSUM`).
- **Hardware Misaligned Data Handling:** Memory requests spanning word boundaries are automatically sequenced into two consecutive bus beats without software traps.
- **Verilator-First Simulation:** Modernized build infrastructure using high-performance cycle-accurate Verilator harnesses for smoke testing, ISA compliance, and standard benchmarks.
- **Clean Synthesizable RTL:** Pure SystemVerilog design with no proprietary IP cores or vendor-locked primitives.

---

## Resource Utilization

Synthesized and implemented with **AMD Vivado** targeting the **Digilent Arty A7-100T** FPGA (`xc7a100tcsg324-1`).

| Component / Target | Slice LUTs | Logic LUTs | Memory LUTs | Registers (FF) | DSP48E1 | Block RAM | LUT Utilization |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **MIST-EP2 Core (OOC)** | **10,191** | 10,191 | 0 | **9,201** | **36** | **0** | **16.1%** |

## Benchmark Metrics

Measured in cycle-accurate Verilator simulation and bare-metal execution on physical FPGA silicon targeting the **Digilent Arty A7-100T** (`xc7a100tcsg324-1`).

| Benchmark | Simulation (Verilator) | FPGA (Arty A7-100T) |
| :--- | :--- | :--- |
| **CoreMark 1.0** (10 iterations) | **1.3629 CoreMark/MHz** (~1.36) (733,742.3 cycles/iter, CRC Validated) | **1.39 CoreMark/MHz** @ 25 MHz (34.84 CoreMark, 717,533.1 cycles/iter, CRC Validated) |
| **Dhrystone 2.1** (1,000 runs) | **0.514 DMIPS/MHz** (CPI = 2.247, 904 Dhrystones/sec/MHz) | **0.489 DMIPS/MHz** @ 12.5 MHz (6.11 DMIPS, 860 Dhrystones/sec/MHz) |

```bash
# Run CoreMark simulation
cd coremark && ./run_coremark_10.sh

# Run Dhrystone simulation
cd dhrystone && ./run_dhrystone.sh

# Build & run benchmarks on physical Arty A7-100T FPGA
cd coremark && ./run_coremark_arty.sh
cd dhrystone && ./run_dhrystone_arty.sh
```

Detailed results, compiler flags, and methodology: **[benchmark.md](benchmark.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.018 or later | Cycle-accurate RTL simulation for benchmarks & verification |
| **Icarus Verilog** | 12.0 or later | Core simulation (`iverilog` / `vvp`) |
| **Python** | 3.10 or later | Test-program builders, co-simulation, report generation |
| **RISC-V GCC** | 13.0 or later (`riscv-none-elf-*` or `riscv64-unknown-elf-*`) | Compiling firmware, test suites, and benchmarks |
| **Vivado** | 2023.2 *(optional)* | FPGA synthesis and implementation for Arty A7 |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

A top-level **Makefile** covers standard workflows. For fine-grained simulation control, every action is also accessible via `build.sh`.

### Makefile targets

```bash
make              # compile RTL + run GPU smoke & SIMT tests via Verilator
make sim          # run GPU control smoke & 8-lane SIMT tests
make coremark     # run CoreMark 1.0 benchmark (10 iterations via Verilator)
make dhrystone    # run Dhrystone 2.1 benchmark (1,000 runs via Verilator)
make bench        # run complete benchmark suite (CoreMark + Dhrystone)
make isa          # run official Berkeley riscv-tests ISA suites (RV32IMAC)
make test         # full regression check against tests/expected.txt
make clean        # remove simulation and build artifacts
make help         # list all targets
```

### All `build.sh` actions

```bash
./build.sh sim            # run GPU smoke & 8-lane SIMT tests via Verilator
./build.sh coremark       # run CoreMark 1.0 benchmark (10 iterations)
./build.sh dhrystone      # run Dhrystone 2.1 benchmark (1,000 runs)
./build.sh bench          # run full Verilator benchmark suite
./build.sh isa            # run official Berkeley riscv-tests ISA suite
./build.sh clean          # remove build and simulation artifacts
./run_debug.sh            # RISC-V Debug Module test runner
./run_rvfi.sh             # RVFI formal retirement test runner
./run_tests.sh            # automated test battery gate against tests/expected.txt
```

### What each test covers

| Test | Target | What it covers |
| :--- | :--- | :--- |
| `SoC Smoke` | `make sim` | Scalar RV32IM arithmetic, branches, and memory ops |
| `8-Lane SIMT` | `make sim` | Predication, mask stack, warp shuffle, reduction |
| `Reset Coherence` | `make sim` | Reset-release coherence check |
| `Debug Module` | `./run_debug.sh` | RISC-V 0.13.2 Debug Module abstract commands |
| `RVFI Checker` | `./run_rvfi.sh` | Formal retirement verification interface |
| `ISA Compliance` | `make isa` | Berkeley `riscv-tests` (`ui`, `um`, `ua`, `uc`) across 61 test suites |
| `Regression Gate` | `make test` | Automated regression battery checked against `tests/expected.txt` |

Full pass/fail results, logs, and per-test details: **[tests_report.md](tests_report.md)**.

---

## RISC-V Architectural Compliance

MIST-EP2 is verified against the official **Berkeley ISA compliance suite** (`riscv-tests`), running through high-performance Verilator simulation.

### Official Berkeley ISA Tests (`riscv-tests`)

```bash
./run_isa.sh                        # run all 61 compliance tests via Verilator
```

| Suite | Scope / Instructions | Tests Passing / Total |
| :--- | :--- | :---: |
| `rv32ui` | Base Integer (ADDI, LUI, branches, loads, stores, shifts) | 39 / 39 *(1 skipped: `fence_i`)* |
| `rv32um` | Multiply & Divide (MUL, MULH, MULHSU, MULHU, DIV, DIVU, REM, REMU) | 8 / 8 |
| `rv32ua` | Atomics (`amoadd`, `amoand`, `amomax`, `amomin`, `amoor`, `amoswap`, `lrsc`) | 8 / 8 |
| `rv32uc` | 16-bit Compressed Instructions (`rvc`) | 6 / 6 |
| **Total** | | **61 / 61 (100% Passing)** |

---

## SIMT Instruction Set Reference

All SIMT instructions use the RISC-V custom-0 major opcode (`0x0B`).

| funct3 | funct7 | Mnemonic | Operation | Description |
| :---: | :---: | :--- | :--- | :--- |
| `0x0` | `0x00` | `VSETMASK rs1` | `active_mask = rs1[7:0]` | Write active execution mask directly |
| `0x0` | `0x01` | `VBCAST rs1` | `lane[i].reg = rs1` | Broadcast scalar value from rs1 to all active lanes |
| `0x0` | `0x02` | `VLANEW rd, rs1, lane_id` | `lane[lane_id].reg = rs1` | Write scalar to specific lane register |
| `0x0` | `0x03` | `VLANERD rd, rs1, lane_id`| `rd = lane[lane_id].reg` | Read specific lane register into scalar rd |
| `0x0` | `0x04` | `VSHFLDN rd, rs1, delta` | `lane[i] = lane[i+delta]` | Intra-warp shuffle down by delta lanes |
| `0x0` | `0x05` | `VREDSUM rd, rs1` | `rd = sum(lane[0..7])` | Logarithmic adder-tree reduction to Lane 0 |
| `0x1` | `0x00` | `VADD vd, vs1, vs2` | `vd[i] = vs1[i] + vs2[i]` | 8-lane parallel integer addition |
| `0x1` | `0x01` | `VSUB vd, vs1, vs2` | `vd[i] = vs1[i] - vs2[i]` | 8-lane parallel integer subtraction |
| `0x1` | `0x02` | `VMUL vd, vs1, vs2` | `vd[i] = vs1[i] * vs2[i]` | 8-lane parallel integer multiplication (low) |
| `0x2` | `0x00` | `VAND / VOR / VXOR` | `vd[i] = vs1[i] op vs2[i]`| 8-lane parallel bitwise logic |
| `0x2` | `0x01` | `VSLL / VSRL / VSRA` | `vd[i] = vs1[i] shift vs2`| 8-lane parallel shifts |
| `0x3` | `0x00` | `VLT vd, vs1, vs2` | `new_mask[i] = vs1[i] < vs2`| Compute branch condition predicate mask |
| `0x3` | `0x01` | `VPUSH` | `push(active_mask)` | Push current mask and apply branch predicate |
| `0x3` | `0x02` | `VELSE` | `mask = top & ~active` | Invert active lanes under branch predicate |
| `0x3` | `0x03` | `VPOP` | `active_mask = pop()` | Pop mask stack on path reconvergence |

### Memory Map

| Address Range | Size | Access | Description |
| :--- | :---: | :---: | :--- |
| `0x0000_0000 - 0x0000_FFFF` | 64 KB | R/W | Unified Harvard Instruction/Data Memory |
| `0x0200_BFF0` | 4 B | R/W | CLINT `minstret` / instruction counter |
| `0x0200_BFF8` | 8 B | R/W | CLINT `mtime` timer register |
| `0x2000_0000` | 4 B | W | Mailbox `tohost` simulation control |
| `0x5C00_0000` | 4 B | W | Simulation UART (character console out) |

---

## Repository Layout

```
MIST-EP2/
├── Makefile                    top-level build & test automation entry point
├── README.md                   core overview, specifications, and documentation
├── benchmark.md                detailed performance benchmarks (CoreMark, Dhrystone)
├── tests_report.md             complete verification & compliance test report
├── build.sh                    core simulation runner (Verilator-first)
├── run_isa.sh                  official Berkeley riscv-tests runner (Verilator)
├── run_tests.sh                automated test battery gate against expected.txt
├── run_debug.sh                RISC-V Debug Module test runner
├── run_rvfi.sh                 RVFI formal retirement test runner
├── rtl/                        core synthesizable SystemVerilog RTL
│   ├── mist_ep2_core.sv        multi-cycle RV32IMAC core with 8 SIMT lanes
│   ├── mist_ep2_soc.sv         minimal reference SoC with Harvard memories
│   └── mist_ep2_pkg.sv         encodings, types, and SIMT constants
├── shared/                     vendored leaf cells
│   └── three_sipp_esr/rtl/     ALU, MULDIV, Register File, ImmGen
├── bench/                      cycle-accurate Verilator benchmark suite & reporting
│   ├── Makefile                benchmark compilation & execution harness
│   ├── common/                 bare-metal runtime (crt0.S, printf.c, bench.ld)
│   ├── coremark/               CoreMark 1.0 bare-metal port
│   ├── dhrystone/              Dhrystone 2.1 bare-metal port
│   ├── results/                execution logs and performance reports
│   └── verilator/              cycle-accurate bench_top wrapper & C++ harness
├── programs/                   directed scalar & SIMT test generators
├── tb/                         SystemVerilog simulation testbenches
├── tests/                      regression baselines (expected.txt)
└── third_party/compliance/     official Berkeley riscv-tests source tree
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.
