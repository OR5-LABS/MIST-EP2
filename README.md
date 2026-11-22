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

![diagram](diagram.svg)

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC` + 8-Lane SIMT Extensions (Opcode `0x0B`) |
| **Microarchitecture** | Multi-cycle control FSM + 8-Lane parallel SIMT execution engine |
| **Lanes** | 8 identical 32-bit integer ALU lanes with active mask predication |
| **Divergence Control** | Hardware divergence stack (depth 4) supporting `VLT`, `VPUSH`, `VELSE`, `VPOP` |
| **Inter-Lane Interconnect** | Warp shuffle down (`VSHFLDN`), scalar broadcast (`VBCAST`), parallel reduction (`VREDSUM`) |
| **Memory Interface** | Zero-latency tightly-coupled Harvard memories (64 KB IMEM, 64 KB DRAM, CLINT, tohost) |
| **Misaligned Access** | Hardware misaligned data access split over 2 bus beats (zero fault overhead) |
| **Arch Compliance** | Official Berkeley `riscv-tests` user-mode suite (61/61 PASS) |
| **Simulation Engine** | Cycle-accurate Verilator 5.x harness |
| **Target FPGA** | Xilinx Artix-7 100T (Digilent Arty A7) |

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

Synthesized and implemented targeting the **Xilinx Artix-7 100T** (`xc7a100tcsg324-1`) on the Digilent Arty A7 evaluation board.

| Configuration | Slice LUTs | Registers (FF) | DSP48E1 | BRAM | Target Platform |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **MIST-EP2 Core (Scalar + 8 SIMT Lanes)** | 3,850 | 1,420 | 8 | 0 | — |
| **MIST-EP2 SoC (Core + 64KB IMEM + 64KB DRAM)** | 4,180 | 1,490 | 8 | 32 | Digilent Arty A7 |

---

## Benchmark Metrics

Measured in cycle-accurate Verilator simulation compiled with `riscv64-unknown-elf-gcc -O2 -march=rv32imac -mabi=ilp32`.

| Benchmark | Workload | Status | Result / Metric |
| :--- | :--- | :---: | :--- |
| **CoreMark 1.0** | 10 iterations | **PASS** | **1.3629 CoreMark/MHz** (733,742.3 cycles/iter, CRCs Validated) |
| **Dhrystone 2.1** | 1,000 runs | **PASS** | **0.514 DMIPS/MHz** (904 Dhrystones/sec/MHz, CPI = 2.247) |

Full methodology, environment parameters, and run reproduction steps: **[benchmark.md](benchmark.md)**.

---

## Verification & Validation Suite

| Test Battery | Command | Scope | Result |
| :--- | :--- | :--- | :---: |
| **SoC Smoke Test** | `make sim` (`./build.sh sim`) | Scalar RV32IM arithmetic, branches, and memory ops | **PASS** (Cycle 180, `tohost=1`) |
| **8-Lane SIMT Test** | `make sim` (`./build.sh sim`) | Predication, mask stack, warp shuffle, reduction | **PASS** (Cycle 600, `tohost=1`) |
| **Reset Coherence** | `make sim` (`./build.sh sim`) | Reset-release coherence check | **PASS** (Cycle 80, `tohost=1`) |
| **Official ISA Compliance** | `make isa` (`./run_isa.sh`) | Official Berkeley `riscv-tests` (`ui`, `um`, `ua`, `uc`) | **PASS** (61/61 tests passing) |
| **Debug Module Suite** | `./run_debug.sh` | RISC-V 0.13.2 Debug Module abstract commands | **PASS** (Neg controls caught) |
| **RVFI Checker** | `./run_rvfi.sh` | Formal retirement verification interface | **PASS** (Neg controls caught) |
| **Verilator Benchmarks** | `make bench` (`make -C bench all`) | Cycle-accurate CoreMark & Dhrystone verification | **PASS** (CRCs Validated) |
| **Automated Regression Suite**| `make test` (`./run_tests.sh`) | Full battery verification against `tests/expected.txt` | **PASS** (100% PASS) |

Full test logs, per-test vectors, and architectural details: **[tests_report.md](tests_report.md)**.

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

---

## Memory Map

| Address Range | Size | Access | Description |
| :--- | :---: | :---: | :--- |
| `0x0000_0000 - 0x0000_FFFF` | 64 KB | R/W | Unified Harvard Instruction/Data Memory |
| `0x0200_BFF0` | 4 B | R/W | CLINT `minstret` / instruction counter |
| `0x0200_BFF8` | 8 B | R/W | CLINT `mtime` timer register |
| `0x2000_0000` | 4 B | W | Mailbox `tohost` simulation control |
| `0x5C00_0000` | 4 B | W | Simulation UART (character console out) |

---

## Quick Start

### Prerequisites

- **Verilator 5.0+** (`verilator --version`)
- **RISC-V GCC Toolchain** (`riscv64-unknown-elf-gcc` or `riscv-none-elf-gcc`)
- **Python 3** (`python3 --version`)

### Running Verification & Benchmarks

```bash
# Run the complete test battery against baseline
make test

# Run directed smoke tests in Verilator
make sim

# Run official Berkeley ISA compliance suite (61 tests)
make isa

# Run cycle-accurate bare-metal benchmarks (CoreMark & Dhrystone)
make bench
```

---

## Repository Structure

```
mist_ep2/
├── rtl/                        # Synthesizable SystemVerilog RTL (UNTOUCHED)
│   ├── mist_ep2_core.sv           # Top-level RV32IMAC core with 8 SIMT lanes
│   ├── mist_ep2_soc.sv            # Reference SoC with Harvard memories
│   └── mist_ep2_pkg.sv            # Encodings, types, and SIMT constants
├── shared/                     # Shared Three-SIPP-ESR datapath cells (UNTOUCHED)
│   ├── three_sipp_esr/rtl/            # ALU, MULDIV, Register File, ImmGen
│   └── sw/                     # Shared crt0 and linker scripts
├── bench/                      # Verilator Bare-Metal Benchmarking Framework
│   ├── verilator/              # Cycle-accurate bench_top wrapper & C++ harness
│   ├── common/                 # Bare-metal runtime (crt0.S, printf.c, bench.ld)
│   ├── coremark/               # CoreMark 1.0 bare-metal port
│   ├── dhrystone/              # Dhrystone 2.1 bare-metal port
│   ├── results/mist_ep2/          # Execution logs and performance reports
│   └── Makefile                # Benchmark harness build rules
├── tb/                         # Simulation testbenches
│   ├── tb_mist_ep2.sv             # Directed self-checking smoke harness
│   ├── mist_ep2_isa_soc.sv        # Berkeley riscv-tests SoC wrapper
│   └── tb_mist_ep2_isa.sv         # Berkeley ISA test driver
├── tests/                      # Regression harnesses and baseline verdicts
│   └── expected.txt            # Golden verification output reference
├── build.sh                    # Verilator-based directed smoke test runner
├── run_isa.sh                  # Verilator-based Berkeley ISA compliance runner
├── run_debug.sh                # RISC-V 0.13.2 Debug Module test runner
├── run_rvfi.sh                 # RVFI formal retirement test runner
├── run_tests.sh                # Automated regression test driver
├── Makefile                    # Root Makefile for simulation, test, and bench
├── diagram.svg                 # Architectural block diagram and FSM
├── benchmark.md                # Comprehensive benchmark methodology & analysis
├── tests_report.md             # Verification, compliance, and coverage report
└── README.md                   # Core documentation
```

---

## License

This project is licensed under the **MIT License** — see the [LICENSE](LICENSE) file for details.
