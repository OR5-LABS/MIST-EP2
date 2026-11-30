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

A GPU-class **RV32IMAC** SIMT (Single Instruction, Multiple Threads) core written in SystemVerilog. Built around a deterministic multi-cycle control state machine, it couples a scalar master core (Lane 0) with an 8-lane parallel integer engine, a 4-deep hardware divergence mask stack, inter-lane warp shuffle, and parallel adder-tree reduction to accelerate data-parallel compute kernels, image processing, and numerical physics.

![diagram](diagram.svg)

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC` + 8-Lane SIMT Extensions (opcode `0x0B`) |
| **Microarchitecture** | Multi-cycle control FSM + 8-lane parallel SIMT execution engine |
| **Lanes** | 8 identical 32-bit integer ALU lanes with active mask predication |
| **Divergence Control** | Hardware divergence stack (depth 4): `VLT`, `VPUSH`, `VELSE`, `VPOP` |
| **Inter-Lane Interconnect** | Warp shuffle down (`VSHFLDN`), scalar broadcast (`VBCAST`), parallel reduction (`VREDSUM`) |
| **Privilege Modes** | Machine (M) |
| **Bus Interfaces** | Zero-latency tightly-coupled Harvard memories (64 KB IMEM, 64 KB DRAM, CLINT, tohost) |
| **Debug** | RISC-V External Debug via JTAG (debug spec 0.13.2, DTM + DM) |
| **Target FPGA** | Digilent Arty A7-100T |

---

## Features

- **Predictable, Zero-Hazard Control FSM:** The scalar master core (Lane 0) executes control flow, branches, jumps, and memory transactions without pipeline bubbles or speculative side-channels
- **8-Way Integer SIMT Datapath:** One instruction stream dispatched across 8 parallel ALU lanes with bitmask predication on commits
- **Hardware Divergence Management:** Depth-4 execution mask stack handles branch divergence and reconvergence (`VPUSH` on branch condition, `VELSE` for the alternate path, `VPOP` on reconvergence)
- **Inter-Lane Communication:** Scalar-to-vector broadcast (`VBCAST`), intra-warp shuffle down (`VSHFLDN`), and logarithmic adder-tree sum reduction (`VREDSUM`)
- **Hardware-Resolved Misalignment:** Memory requests spanning word boundaries are sequenced into two bus beats without software traps
- **Clean Synthesizable RTL:** Pure SystemVerilog with no proprietary IP, verified across Icarus Verilog, Verilator, and Vivado

---

## Resource Utilization

Synthesized and implemented using **AMD Vivado** targeting the **Arty A7-100T** (`xc7a100tcsg324-1`) evaluation board.

| Configuration | LUTs | BRAM | DSP |
| :--- | :---: | :---: | :---: |
| **MIST-EP2 Core** (OOC) | 10,191 | 0 | 36 |

---

## Benchmark Metrics

Measured on FPGA **Arty A7-100T**.

| Benchmark | FPGA (Arty A7-100T) |
| :--- | :--- |
| **CoreMark 1.0** (10 iter) | **1.39 CoreMark/MHz** @ 25 MHz |
| **Dhrystone 2.1** (1,000 runs) | **0.489 DMIPS/MHz** @ 12.5 MHz |

Detailed results: **[tests.md](tests.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.018 or later | Cycle-accurate RTL simulation |
| **Icarus Verilog** | 12.0 or later | Core simulation (`iverilog` / `vvp`) |
| **Python** | 3.10 or later | Test-program builders and co-simulation |
| **RISC-V GCC** | 13.0 or later (`riscv-none-elf-*` or `riscv64-unknown-elf-*`) | Compiling firmware and test programs |
| **Vivado** | 2023.2 *(optional)* | FPGA synthesis and implementation for Digilent Arty A7-100T (xc7a100tcsg324-1) |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

A single top-level **Makefile** covers the most common workflows. For fine-grained control every action is also available directly through `build.sh`.

### Makefile targets

```bash
make              # compile RTL + run GPU smoke & 8-lane SIMT tests
make test         # full regression check against tests/expected.txt
make clean        # remove simulation and build artifacts
make help         # list all targets
```

### All `build.sh` actions

```bash
./build.sh sim        # GPU smoke & 8-lane SIMT tests
./build.sh clean      # remove build and simulation artifacts
./run_debug.sh        # RISC-V Debug Module test
./run_rvfi.sh         # RVFI formal retirement test
./run_tests.sh        # full regression battery checked against tests/expected.txt
```

For in depth results and per-test details: **[tests.md](tests.md)**.

---

## SIMT Instruction Set

All SIMT instructions use the RISC-V custom-0 major opcode (`0x0B`).

| funct3 | funct7 | Mnemonic | Operation | Description |
| :---: | :---: | :--- | :--- | :--- |
| `0x0` | `0x00` | `VSETMASK rs1` | `active_mask = rs1[7:0]` | Write active execution mask directly |
| `0x0` | `0x01` | `VBCAST rs1` | `lane[i].reg = rs1` | Broadcast scalar value from rs1 to all active lanes |
| `0x0` | `0x02` | `VLANEW rd, rs1, lane_id` | `lane[lane_id].reg = rs1` | Write scalar to specific lane register |
| `0x0` | `0x03` | `VLANERD rd, rs1, lane_id` | `rd = lane[lane_id].reg` | Read specific lane register into scalar rd |
| `0x0` | `0x04` | `VSHFLDN rd, rs1, delta` | `lane[i] = lane[i+delta]` | Intra-warp shuffle down by delta lanes |
| `0x0` | `0x05` | `VREDSUM rd, rs1` | `rd = sum(lane[0..7])` | Logarithmic adder-tree reduction to Lane 0 |
| `0x1` | `0x00` | `VADD vd, vs1, vs2` | `vd[i] = vs1[i] + vs2[i]` | 8-lane parallel integer addition |
| `0x1` | `0x01` | `VSUB vd, vs1, vs2` | `vd[i] = vs1[i] - vs2[i]` | 8-lane parallel integer subtraction |
| `0x1` | `0x02` | `VMUL vd, vs1, vs2` | `vd[i] = vs1[i] * vs2[i]` | 8-lane parallel integer multiplication (low) |
| `0x2` | `0x00` | `VAND / VOR / VXOR` | `vd[i] = vs1[i] op vs2[i]` | 8-lane parallel bitwise logic |
| `0x2` | `0x01` | `VSLL / VSRL / VSRA` | `vd[i] = vs1[i] shift vs2` | 8-lane parallel shifts |
| `0x3` | `0x00` | `VLT vd, vs1, vs2` | `new_mask[i] = vs1[i] < vs2` | Compute branch condition predicate mask |
| `0x3` | `0x01` | `VPUSH` | `push(active_mask)` | Push current mask and apply branch predicate |
| `0x3` | `0x02` | `VELSE` | `mask = top & ~active` | Invert active lanes under branch predicate |
| `0x3` | `0x03` | `VPOP` | `active_mask = pop()` | Pop mask stack on path reconvergence |

### Memory Map

| Address Range | Size | Access | Description |
| :--- | :---: | :---: | :--- |
| `0x0000_0000 – 0x0000_FFFF` | 64 KB | R/W | Unified Harvard Instruction/Data Memory |
| `0x0200_BFF0` | 4 B | R/W | CLINT `minstret` / instruction counter |
| `0x0200_BFF8` | 8 B | R/W | CLINT `mtime` timer register |
| `0x2000_0000` | 4 B | W | `tohost` simulation control mailbox |
| `0x5C00_0000` | 4 B | W | Simulation UART (character console out) |

---

## Repository Layout

```
MIST-EP2/
├── Makefile                    top-level build & test entry point
├── build.sh                    fine-grained simulation & test driver
├── tests.md                    comprehensive verification & test report
├── rtl/
│   ├── mist_ep2_core.sv        multi-cycle RV32IMAC core with 8 SIMT lanes
│   └── mist_ep2_soc.sv         minimal reference SoC with Harvard memories
├── shared/                     shared leaf cells (ALU, MulDiv, RegFile, ImmGen)
├── tb/                         testbenches
├── tests/                      regression test baseline (expected.txt)
├── programs/                   directed scalar & SIMT test generators
└── sw/                         firmware, binary-to-hex utilities, linker script
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.
