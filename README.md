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

An **RV32IMAC** core with eight SIMT lanes (Single Instruction, Multiple Threads) for data-parallel kernels.

![diagram](diagram.svg)

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV32IMAC_Zicsr_Zifencei_Zicntr` and SIMT instructions in the custom-0 opcode (`0x0B`) |
| **Microarchitecture** | Multi-cycle scalar core with an 8-lane SIMT unit, one instruction at a time |
| **Lanes** | 8 lanes of 32 bits with an active mask; lane 0 is the scalar register file |
| **Divergence** | Stack of 4 masks: `VLT`, `VPUSH`, `VELSE`, `VPOP` |
| **Between Lanes** | Shift (`VSHFLDN`), broadcast (`VBCAST`), sum (`VREDSUM`) |
| **Privilege Modes** | Machine (M) |
| **Interrupts** | Machine timer, software and external |
| **Bus Interfaces** | Separate instruction and data ports for synchronous memories, with a wait input |
| **Debug** | Debug port: halt, resume, single step, register and CSR access |
| **Target FPGA** | Digilent Arty A7-100T |

---

## Features

- **Scalar control:** the scalar core executes branches, loads and stores; lane values move through `VLANEW` and `VLANERD`
- **Divergence:** `VLT` or `VPUSH` enters a branch path, `VELSE` switches to the other one, `VPOP` rejoins them
- **Traps:** instructions that do not exist and misaligned atomics trap; other misaligned loads and stores complete in hardware
- **Plain SystemVerilog** without proprietary IP

---

## Performance

Measured on a Digilent Arty A7-100T, code and data in on-chip block RAM, GCC 14.2.0. CoreMark uses the unmodified EEMBC sources and runs for more than 10 seconds; Dhrystone is built without inlining. Both are scalar programs and do not use the lanes.

| Benchmark | 100 MHz |
| :--- | :---: |
| CoreMark, `rv32im` | **184.2 CoreMark**, 1.842 CoreMark/MHz |
| Dhrystone 2.1 | **75.1 DMIPS**, 0.751 DMIPS/MHz |

Board logs and the steps to reproduce the scores: [fpga/arty_bench/](fpga/arty_bench/).

---

## FPGA Implementation

Core only, placed and routed with AMD Vivado 2023.2 for the Artix-7 `xc7a100tcsg324-1` (slowest speed grade).

| | |
| :--- | :---: |
| Clock (timing met) | 100 MHz |
| LUTs | 4,730 |
| Registers | 1,451 |
| DSP blocks | 28 |
| Block RAM | 14 of 18 Kbit, for the lane registers |

---

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (`riscv-arch-test`, Sail reference) | **145 / 145** |
| Random programs with SIMT instructions and interrupts compared with Spike and a model of the lanes | 16,064,000 instructions, 0 differences |
| Upstream `riscv-tests` for RV32IMAC and machine mode | 76 / 78; the others test triggers and memory protection |

Details: [tests.md](tests.md).

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.018 or later | Cycle-accurate RTL simulation |
| **Python** | 3.10 or later | Test-program builders |
| **RISC-V GCC** | 13.0 or later (`riscv-none-elf-*` or `riscv64-unknown-elf-*`) | Compiling test programs |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

```bash
./build.sh          # directed programs: scalar core, SIMT instructions, rules and traps
./run_simt.sh       # random SIMT programs against a model of the lanes
./run_debug.sh      # debug port
./run_negative.sh   # negative controls: damaged values must be found
./run_tests.sh      # all of these, checked against tests/expected.txt
```

---

## SIMT Instructions

R-type, opcode custom-0 (`0x0B`), `funct3` = 0. `reg[r]` is register `r` of a lane. For lane 0 that is `x[r]`; the other lanes
have 32 registers of their own, and their register 0 is an ordinary register. Only active lanes are written.

| funct7 | Instruction | Operation |
| :---: | :--- | :--- |
| `0x00` | `VSETMASK rs1` | active mask = `x[rs1][7:0]` |
| `0x01` | `VBCAST rd, rs1` | `reg[rd] = x[rs1]` |
| `0x02` | `VLANEW rd, rs1, rs2` | lane `x[rs2][2:0]`: `reg[rd] = x[rs1]`, also if that lane is not active |
| `0x10` – `0x14` | `VADD`, `VSUB`, `VAND`, `VOR`, `VXOR rd, rs1, rs2` | `reg[rd] = reg[rs1] op reg[rs2]` |
| `0x15` | `VSLL rd, rs1, rs2` | `reg[rd] = reg[rs1] << reg[rs2][4:0]` |
| `0x16` | `VMUL rd, rs1, rs2` | `reg[rd] = reg[rs1] * reg[rs2]`, low 32 bits |
| `0x20` | `VREDSUM rd, rs1` | `x[rd]` = sum of `reg[rs1]` of the active lanes |
| `0x21` | `VLANERD rd, rs1, rs2` | `x[rd] = reg[rs1]` of lane `x[rs2][2:0]` |
| `0x22` | `VSHFLDN rd, rs1, rs2` | `reg[rd] = reg[rs1]` of the lane `x[rs2][2:0]` higher; of the lane itself if there is none |
| `0x30` | `VLT rd, rs1, rs2` | push the mask; `x[rd]` and the mask = active lanes with `reg[rs1] < x[rs2]`, signed |
| `0x31` | `VPUSH rs1` | push the mask; mask = `x[rs1][7:0]` |
| `0x32` | `VELSE` | mask = top of the stack without the lanes that are active now |
| `0x33` | `VPOP` | mask = top of the stack, and remove it |

No lane is active after reset. The stack holds four masks: a fifth `VPUSH` or `VLT` changes the mask but saves nothing. `VELSE` and
`VPOP` on an empty stack do nothing. All other codes are illegal instructions. The compiler does not know these instructions;
[programs/mist_ep2_simt8.S](programs/mist_ep2_simt8.S) shows them with `.insn`.

### Memory Map

The core has no fixed addresses. The small SoC for the tests, `rtl/mist_ep2_soc.sv`, uses these:

| Address | Description |
| :--- | :--- |
| `0x0000_0000` | Program memory, 32 KB |
| `0x1000_0004` | Capability word, read-only: `0x5355_0001` |
| `0x2000_0000` | `tohost`: end of a test |
| `0x8000_0000` | Data memory, 32 KB |

---

## Repository Layout

```
MIST-EP2/
├── rtl/
│   ├── mist_ep2_core.sv        scalar core and SIMT unit, connected
│   ├── mist_ep2_simt.sv        SIMT unit: eight lanes, active mask, stack of masks
│   ├── mist_ep2_soc.sv         small SoC with memories, for the tests
│   └── files.sh                list of the RTL files, for the scripts
├── shared/mist_es/rtl/         the MIST-ES scalar core with atomics and an interface for the SIMT unit
├── fpga/arty_bench/            CoreMark and Dhrystone on the Arty A7-100T, with results
├── programs/                   directed test programs
├── tb/                         testbenches
├── tests/                      expected results of the regression
└── verif/                      architecture tests, comparison with Spike, model of the lanes
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.
