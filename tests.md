# Verification and test report: MIST-EP2

MIST-EP2 is a multi-cycle RV32IMAC core with Zicsr, Zifencei and Zicntr, machine mode only, with eight SIMT lanes. All results
below belong to RTL commit `0014505`. Simulator: Verilator 5.036.

## 1. Summary

| Method | Result |
| :--- | :--- |
| Random programs compared with Spike and a model of the lanes, interrupts included | 16,064,000 instructions, 0 differences |
| Random SIMT programs compared with a second model and with the earlier RTL | 1,200 programs, 4,618,735 register writes, 0 differences |
| RISC-V architecture tests (`riscv-arch-test` `ff048d2`, Sail 0.17.1 reference) | **145 / 145** |
| Upstream `riscv-tests` (`d11abcf`) | 76 / 78 |
| Repository regression (`run_tests.sh`) | 4 / 4 scripts |

## 2. Repository regression

`run_tests.sh` compares the exit code and the number of PASS and FAIL lines of every script with
`tests/expected.txt`. FAIL lines come from negative controls, which must fail.

| Script | What it checks | PASS lines | FAIL lines |
| :--- | :--- | :---: | :---: |
| `build.sh` | Directed programs: scalar core, two programs for the SIMT instructions, and the rules below | 4 | 0 |
| `run_simt.sh` | 40 random SIMT programs of 5,000 steps: every write of a scalar register, and at the end every register of every lane, against a model in Python | 1 | 0 |
| `run_debug.sh` | Halt, resume, register and CSR access, with a negative control | 2 | 0 |
| `run_negative.sh` | Damaged programs and values are detected | 0 | 8 |

`programs/simt_rules.S`:

| Check | Rule |
| :---: | :--- |
| 1 | No lane is active after reset |
| 2 | Register 0 of lane 0 stays 0; register 0 of the other lanes is an ordinary register |
| 3 | Four nested branches with `VPUSH`, `VELSE`, `VPOP` |
| 4 | `VELSE` and `VPOP` on an empty stack do nothing |
| 5 | A fifth push changes the mask but saves nothing |
| 6 | SIMT codes that do not exist trap, with the instruction in `mtval`, and change no lane and not the mask |
| 7 | Vector instructions and their CSRs do not exist; `mstatus.VS` reads 0 |
| 8 | Other codes that do not exist and misaligned atomics trap; a misaligned load and store work |

## 3. Comparison with Spike

Random programs run at the same time on the RTL and on Spike, the RISC-V reference simulator, configured as RV32IMAC. A model in
C++ executes the SIMT instructions on the registers of Spike. After every instruction the bench compares the address, the register
result, the memory writes, the trap state, all registers of all lanes, the active mask and the stack.

| | |
| :--- | ---: |
| Instructions, half of them with wait states on both memory ports | 16,064,000 |
| Traps | 382,616 |
| Interrupts | 1,166,770 |
| SIMT instructions | 1,193,308 |
| `VLT`, `VPUSH` / `VELSE` / `VPOP` | 130,757 / 42,972 / 89,043 |
| Push on a full stack | 68,187 |
| Illegal codes in the SIMT opcode | 64,784 |
| Differences | 0 |

Eighteen bugs were planted, one at a time, in copies of the RTL. All were found:

| Planted bug | `build.sh` | `run_simt.sh` | Spike |
| :--- | :---: | :---: | :---: |
| Operands of `VSUB` swapped | yes | yes | yes |
| `VLT` compares unsigned values | no | yes | yes |
| `VLT` activates lanes that were not active | no | yes | yes |
| `VREDSUM` adds lanes that are not active | yes | yes | yes |
| `VSHFLDN` wraps around at lane 7 | yes | yes | yes |
| `VLANEW` obeys the mask | no | yes | yes |
| `VELSE` ignores the mask on the stack | yes | yes | yes |
| `VELSE` removes the mask from the stack | yes | yes | yes |
| A push on a full stack overwrites an entry | yes | yes | yes |
| `VPOP` on an empty stack changes the mask | yes | yes | yes |
| `VMUL` writes lane 0 when it is not active | no | yes | yes |
| `VMUL` writes all lanes | no | yes | yes |
| Codes with another `funct3` are executed | yes | no | yes |
| An illegal code changes lanes or the mask | yes | no | yes |
| An unused `funct7` is accepted | yes | no | yes |
| `VSLL` uses six bits of the distance | no | yes | yes |
| All lanes are active after reset | yes | no | yes |
| `mstatus.VS` can be written | yes | no | no |

The check of all lanes after an illegal code was added to `simt_rules.S` because the first version of it missed that bug.

## 4. RISC-V architecture tests

Every test compares its results with values computed by the Sail RISC-V model.

| Group | Passed |
| :--- | :---: |
| I | 39 / 39 |
| M, Zmmul | 12 / 12 |
| Zaamo, Zalrsc | 11 / 11 |
| Zca | 26 / 26 |
| Zicsr, Zicntr, Zifencei | 9 / 9 |
| Exceptions | 7 / 7 |
| Interrupts | 12 / 12 |
| Machine-mode CSRs and trap return (Sm) | 29 / 29 |
| **Total** | **145 / 145** |

## 5. Upstream riscv-tests

`rv32ui`, `rv32um`, `rv32ua`, `rv32uc` and `rv32mi`: 76 / 78 pass.

| Test | Reason |
| :--- | :--- |
| `rv32mi/breakpoint` | Tests trigger registers, which this core does not have |
| `rv32mi/pmpaddr` | Tests physical memory protection, which this core does not have |

## 6. Benchmarks and FPGA implementation

Digilent Arty A7-100T, 100 MHz, code and data in block RAM. Each run is timed by the cycle counter of the SoC and by the PC
that receives the report. Both programs are scalar.

| | CoreMark | Dhrystone 2.1 |
| :--- | :---: | :---: |
| Score | **184.2 CoreMark**, 1.842 per MHz | **75.1 DMIPS**, 0.751 per MHz |
| Iterations | 5,000 | 500,000 |
| Cycles | 2,713,867,761 | 378,500,039 |
| Time from the cycle counter | 27.14 s | 3.79 s |
| Time measured by the PC | 27.15 s | 3.79 s |
| Result check | Checksums correct | Correct |

AMD Vivado 2023.2, benchmark SoC after place and route: setup slack +0.365 ns, hold slack +0.047 ns. The core alone uses
4,730 LUTs, 1,451 registers, 28 DSP blocks and 14 block RAMs of 18 Kbit. Logs and reports:
[fpga/arty_bench/results/](fpga/arty_bench/results/).

## 7. Reproducing the results

`./run_tests.sh` runs section 2; it needs Verilator, Python and a RISC-V GCC. Architecture tests and the
comparison with Spike: [verif/README.md](verif/README.md). Benchmarks: [fpga/arty_bench/](fpga/arty_bench/).
