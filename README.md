<div align="center">

# MIST-EP2

**A multi-cycle RV32IMAC core with eight SIMT lanes, for data-parallel kernels on FPGAs**

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV32IMAC%20%2B%20SIMT-orange" alt="ISA"/>
  <img src="https://img.shields.io/badge/Pipeline-Multi--cycle-purple" alt="Pipeline"/>
  <img src="https://img.shields.io/badge/CoreMark%2FMHz-1.84-0969da" alt="CoreMark/MHz"/>
  <img src="https://img.shields.io/badge/DMIPS%2FMHz-0.75-0969da" alt="DMIPS/MHz"/>
  <img src="https://img.shields.io/badge/Artix--7-100%20MHz-0969da" alt="Artix-7 clock"/>
  <a href="https://github.com/OR5-LABS/MIST-EP2/actions/workflows/ci.yml"><img src="https://github.com/OR5-LABS/MIST-EP2/actions/workflows/ci.yml/badge.svg" alt="CI"/></a>
  <img src="https://img.shields.io/badge/License-MIT-green" alt="License"/>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5" alt="LinkedIn"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen?logo=google-chrome" alt="or5.org"/></a>
</p>

</div>

![Block diagram of MIST-EP2: scalar core, seven additional lanes, active mask and mask stack](diagram.svg)

## Overview

MIST-EP2 executes one instruction stream on up to eight lanes (Single Instruction, Multiple Threads). The scalar registers are lane 0; seven more lanes have 32 registers each. An active mask and a stack of masks let the lanes take different branch paths.

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC_Zicsr_Zifencei`, counters `cycle` and `instret`, SIMT instructions in the custom-0 opcode (`0x0B`) |
| **Microarchitecture** | Multi-cycle scalar core and SIMT unit, one instruction at a time |
| **Lanes** | 8 lanes of 32 bits; lane 0 is the scalar register file |
| **Divergence** | Active mask and a stack of 4 masks |
| **Privilege modes** | Machine (M) |
| **Interrupts** | Machine timer, software and external |
| **Memory interface** | Separate instruction and data ports for synchronous memories, with a wait input |
| **Debug** | Debug port for an external debug module: halt, resume, single step, register and CSR access |
| **Target FPGA** | Digilent Arty A7-100T |

## Features

- **Eight lanes:** add, subtract, logic, shift and multiply on all active lanes in 4 or 5 cycles
- **Divergence:** `VLT` and `VPUSH` enter a branch path, `VELSE` switches to the other one, `VPOP` rejoins them
- **Across the lanes:** sum of the active lanes, shift to lower lanes, broadcast
- **Scalar control:** the scalar core executes branches, loads and stores; `VLANEW` and `VLANERD` move lane values
- **Precise traps:** undefined instructions trap before they change a lane or the mask
- **Misaligned loads and stores** complete in hardware
- **Plain SystemVerilog** without proprietary IP

## Performance

Measured on a Digilent Arty A7-100T, program and data in block RAM, GCC 14.2.0, `rv32im`, unmodified EEMBC CoreMark sources.

| Benchmark | 100 MHz | Per MHz |
| :--- | :---: | :---: |
| CoreMark | **184.2** | 1.842 |
| Dhrystone 2.1 | **75.2 DMIPS** | 0.752 |

Steps to repeat the runs: [fpga/arty_bench/](fpga/arty_bench/README.md).

## FPGA Implementation

The core in the benchmark SoC, placed and routed with AMD Vivado 2023.2 for the Artix-7 `xc7a100tcsg324-1`.

| | |
| :--- | :---: |
| Clock (timing met) | 100 MHz |
| LUTs | 4,730 |
| Registers | 1,451 |
| DSP blocks | 28 |
| Block RAM | 14 × 18 Kbit, lane registers |

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (Sail reference) | **145 / 145** |
| Random programs with SIMT instructions and interrupts against Spike and a lane model | 16,064,000 instructions, 0 differences |
| Random SIMT programs against a second model | 1,200 programs, 0 differences |
| Upstream `riscv-tests` | 76 / 78 |
| Planted bugs | 18 / 18 found |

Full report: [tests.md](tests.md).

## Getting Started

### Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.020 or later | RTL simulation |
| **RISC-V GCC** | 13.2 or later (`riscv-none-elf-*` or `riscv64-unknown-elf-*`) | Test programs |
| **Python** | 3.10 or later | Test programs and lane model |

Set `RISCV_TC=/path/to/toolchain/bin` if the RISC-V compiler is not on `PATH`.

### Build and test

```bash
./build.sh            # directed programs: scalar core, SIMT instructions, rules and traps
./build.sh rvfi       # check of the RVFI trace
./run_simt.sh         # random SIMT programs against a model of the lanes
./run_debug.sh        # debug port
./run_negative.sh     # negative controls
./run_tests.sh        # all test scripts against tests/expected.txt
```

## SIMT Instructions

| Group | Instructions | funct7 |
| :--- | :--- | :---: |
| Mask | `VSETMASK` | `0x00` |
| Move between scalar core and lanes | `VBCAST`, `VLANEW`, `VLANERD` | `0x01`, `0x02`, `0x21` |
| Arithmetic on active lanes | `VADD`, `VSUB`, `VAND`, `VOR`, `VXOR`, `VSLL`, `VMUL` | `0x10` – `0x16` |
| Across the lanes | `VREDSUM`, `VSHFLDN` | `0x20`, `0x22` |
| Divergence | `VLT`, `VPUSH`, `VELSE`, `VPOP` | `0x30` – `0x33` |

R-type, opcode `0x0B`, `funct3` = 0. After reset all lanes are inactive: a program starts with `VSETMASK`. Exact operation, stack rules, cycles
and memory map: [docs/design-notes.md](docs/design-notes.md). Example: [programs/mist_ep2_simt8.S](programs/mist_ep2_simt8.S).

## Repository Layout

```
MIST-EP2/
├── rtl/
│   ├── mist_ep2_core.sv        scalar core and SIMT unit, connected
│   ├── mist_ep2_simt.sv        SIMT unit: eight lanes, active mask, stack of masks
│   ├── mist_ep2_soc.sv         small SoC with memories, for the tests
│   └── files.sh                list of the RTL files, for the scripts
├── shared/mist_es/rtl/         the MIST-ES scalar core with atomics and an interface for the SIMT unit
├── fpga/arty_bench/            CoreMark and Dhrystone on the Arty A7-100T
├── programs/                   directed test programs
├── tb/                         testbenches
├── tests/                      expected results of the regression
└── verif/                      architecture tests, comparison with Spike, model of the lanes
```

## Documentation

- [tests.md](tests.md): tests and results
- [docs/design-notes.md](docs/design-notes.md): microarchitecture, SIMT instructions, cycles, memory map
- [verif/README.md](verif/README.md): set-up of the reference models
- [fpga/arty_bench/README.md](fpga/arty_bench/README.md): benchmark design for the Arty A7-100T

## License

Released under the [MIT License](LICENSE).
