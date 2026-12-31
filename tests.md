# Test report: MIST-EP2

MIST-EP2 is a multi-cycle RV32IMAC core with eight SIMT lanes.

| | |
| :--- | :--- |
| Tested RTL | commit `0014505` |
| Simulator | Verilator 5.036 |
| Compiler | xPack GCC 14.2.0; GCC 15 for the architecture tests |
| Reference models | Spike `7d673bd`, Sail RISC-V model 0.17.1 |
| FPGA tool and board | AMD Vivado 2023.2, Digilent Arty A7-100T |

## 1. Summary

| Test | What it checks | Amount | Result | Section |
| :--- | :--- | :--- | :--- | :---: |
| Repository regression | All test scripts of the repository | 4 scripts | 4 / 4 | 2 |
| Directed tests | Scalar core, SIMT instructions, rules, debug port | 4 programs, 8 rules | pass | 3 |
| Architecture tests | Instructions, CSRs, traps, interrupts | 145 programs | 145 / 145 | 4 |
| Random programs against Spike and a lane model | Whole core and lane state after every instruction | 16,064,000 instructions | 0 differences | 5 |
| Random SIMT programs against a second model | Every register write | 1,200 programs, 4,618,735 writes | 0 differences | 6 |
| Upstream `riscv-tests` | RV32IMAC and machine mode | 78 programs | 76 / 78 | 7 |
| All instruction codes | Decoder against the specification | 2^30 32-bit codes, every 16-bit code | 0 errors | 8 |
| Planted bugs | Quality of the test benches | 18 bugs | 18 found | 9 |
| CoreMark, Dhrystone on the board | Scores at 100 MHz | 27.1 s, 3.8 s | validated | 10 |

## 2. Repository regression

`run_tests.sh` compares the exit code and the number of PASS and FAIL lines of every script with
`tests/expected.txt`. FAIL lines come from negative controls, which must fail.

| Script | What it checks | PASS lines | FAIL lines | Result |
| :--- | :--- | :---: | :---: | :---: |
| `build.sh` | Directed programs: scalar core, two programs for the SIMT instructions, SIMT rules and traps | 4 | 0 | pass |
| `run_simt.sh` | 40 random SIMT programs of 5,000 steps against a model in Python | 1 | 0 | pass |
| `run_debug.sh` | Debug port, with a negative control | 2 | 0 | pass |
| `run_negative.sh` | Negative controls of the debug port test, the RVFI check and the SIMT model | 0 | 8 | pass |

## 3. Directed tests

| Program or bench | What it covers |
| :--- | :--- |
| `programs/build_smoke.py` | Scalar ALU, multiply and divide, branches, byte, halfword and word accesses, CSR access, ECALL and MRET |
| `programs/mist_ep2_smoke.S` | Scalar core, misaligned loads, lane moves, arithmetic, masks, sums, `VBCAST`, divergence and rejoining on lanes 0 to 3 |
| `programs/mist_ep2_simt8.S` | All eight lanes: sums, `VLT`, `VADD`, `VSHFLDN`, `VBCAST` with an inactive lane 0 |
| `programs/simt_rules.S` | The rules in the table below |
| `tb/tb_mist_ep2_debug.sv` | Halt, read and write of registers and debug CSRs, resume, EBREAK into debug mode |
| `tb/tb_mist_ep2_rvfi.sv` | RVFI trace: order numbers, PC chain, `x0`, instruction word, store data |

`programs/simt_rules.S`:

| Check | Rule |
| :---: | :--- |
| 1 | No lane is active after reset |
| 2 | Register 0 of lane 0 stays 0; register 0 of the other lanes is an ordinary register |
| 3 | Four nested branches with `VPUSH`, `VELSE`, `VPOP` |
| 4 | `VELSE` and `VPOP` on an empty stack do nothing |
| 5 | A fifth push changes the mask but saves nothing |
| 6 | Undefined SIMT codes trap, with the instruction in `mtval`, and change no lane and not the mask |
| 7 | RVV instructions and vector CSRs trap; `mstatus.VS` reads 0 |
| 8 | Other undefined codes and misaligned atomics trap; a misaligned load and store work |

## 4. RISC-V architecture tests

Suite: `riscv-arch-test` `ff048d2`. Every test compares its results with values computed by the Sail RISC-V model 0.17.1. Compiler: GCC 15.
Bench: the core with a 16 MB RAM and test devices for the timer, software and external interrupts.

| Group | Passed |
| :--- | :---: |
| I | 39 / 39 |
| M | 8 / 8 |
| Zmmul | 4 / 4 |
| Zaamo | 9 / 9 |
| Zalrsc | 2 / 2 |
| Zca | 26 / 26 |
| Zicsr | 6 / 6 |
| Zicntr | 2 / 2 |
| Zifencei | 1 / 1 |
| Exceptions | 7 / 7 |
| Interrupts | 12 / 12 |
| Machine-mode CSRs and trap return (Sm) | 29 / 29 |
| **Total** | **145 / 145** |

## 5. Random programs against Spike and a model of the lanes

Random programs run at the same time on the RTL and on Spike, configured as RV32IMAC. A model in C++ (`verif/spike/simt.h`) executes the SIMT
instructions on the registers of Spike. After every instruction the bench compares the address, the register result, the memory writes, the trap
state, all registers of all lanes, the active mask and the stack.

The generator writes straight code, branches, loops, calls, self-modified code, multiplications and divisions, compressed instructions,
aligned and misaligned loads and stores, atomics and `LR`/`SC` pairs, CSR accesses, undefined codes, traps and interrupts.
Timer, software and external interrupts arrive at random times; many of them directly after the CSR write or `MRET` that enables them.
The SIMT instructions are mixed in, with pushes on a full stack, `VELSE` and `VPOP` on an empty stack, and undefined codes.

| Configuration | Seeds | Instructions | Differences |
| :--- | :---: | ---: | ---: |
| Memories without wait states | 1000 – 1503 | 4,032,000 | 0 |
| Random wait states on both memory ports | 1000 – 1503 | 4,032,000 | 0 |
| Memories without wait states | 2000 – 2499 | 4,000,000 | 0 |
| Random wait states on both memory ports | 2000 – 2499 | 4,000,000 | 0 |

Each seed runs 8,000 instructions.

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

Differences that the specification allows are accepted and counted by name: a failing `SC` after another store, atomic or trap of
the hart, the exception type of misaligned atomics, `mtvec` with direct mode, `marchid`, cycle counters, interrupt lines in `mip` and `misa.X`.

## 6. Random SIMT programs against a second model

`verif/simt/simt.py` generates programs of SIMT instructions and computes the expected values with its own model, written from the description of the
instructions. The bench compares every write of a scalar register; at the end the program reads every register of every lane.

| | |
| :--- | ---: |
| Programs, seeds 1 – 1200, 5,000 steps each | 1,200 |
| Register writes compared | 4,618,735 |
| Differences, this RTL | 0 |
| Differences, earlier RTL `7b05c53` | 0 |

## 7. Upstream riscv-tests

Commit `d11abcf`, physical memory, GCC 14.2.0.

| Group | Passed |
| :--- | :---: |
| rv32ui | 43 / 43 |
| rv32um | 8 / 8 |
| rv32ua | 10 / 10 |
| rv32uc | 1 / 1 |
| rv32mi | 14 / 16 |
| **Total** | **76 / 78** |

| Program | Reason |
| :--- | :--- |
| `rv32mi/breakpoint` | For cores with trigger registers |
| `rv32mi/pmpaddr` | For cores with physical memory protection |

## 8. Check of all instruction codes

Every 32-bit code (all 2^30 codes with the low bits 11) and every 16-bit code goes through the decode logic of the core. The illegal-instruction
signal is compared with the specification, taken from `riscv-opcodes`; for the standard scalar and
floating-point instructions this reference was itself compared with Spike, code by code.

| | |
| :--- | :--- |
| RTL | `b55343b`, rtl identical to the tested commit |
| Declared instructions | RV32IMAC, Zicsr, Zifencei, SIMT instructions |
| Configuration | Machine mode |
| Undefined codes that run | 0 |
| Legal codes that trap | 0 |

## 9. Test bench quality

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

Negative controls in the regression: a debugger write that is left out, a skipped order number in the RVFI trace, and one wrong bit in an expected value of the
SIMT model. All are reported.

## 10. Benchmarks on the board

Method: Digilent Arty A7-100T, program and data in block RAM, xPack GCC 14.2.0, `-march=rv32im_zicsr`. CoreMark uses the unmodified EEMBC sources
(MD5 sums checked) with the performance seeds; Dhrystone is built without inlining. Each run is timed by the cycle counter of the SoC and by
the PC that receives the report.

| | CoreMark | Dhrystone 2.1 |
| :--- | :---: | :---: |
| Score | **184.2 CoreMark**, 1.842 per MHz | **75.2 DMIPS**, 0.752 per MHz |
| Iterations | 5,000 | 500,000 |
| Cycles | 2,713,867,761 | 378,500,039 |
| Time from the cycle counter | 27.14 s | 3.79 s |
| Time measured by the PC | 27.15 s | 3.79 s |
| Result check | Checksums correct | Correct |

The scores are computed from the cycle counts and rounded.

Compiler options, CoreMark: `-O3 -funroll-all-loops -finline-limit=10000 --param max-inline-insns-auto=200 -mbranch-cost=1 -fno-code-hoisting
-fno-if-conversion2`. Dhrystone: `-O3 -fno-inline -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`.

## 11. FPGA implementation

AMD Vivado 2023.2, `xc7a100tcsg324-1` (slowest speed grade), benchmark design with block RAM, after place and route.

| | |
| :--- | :--- |
| Clock | 100 MHz, timing met |
| Setup slack | +0.365 ns |
| Hold slack | +0.047 ns |

| Part | LUTs | of these memory | Registers | DSP | RAMB36 / RAMB18 |
| :--- | ---: | ---: | ---: | :---: | :---: |
| Benchmark design | 4,788 | 44 | 1,592 | 28 | 24 / 14 |
| CSR file, part of the scalar core | 556 | 0 | 330 | 0 | 0 / 0 |
| Multiply and divide, part of the scalar core | 277 | 0 | 160 | 4 | 0 / 0 |
| SIMT unit | 2,714 | 0 | 638 | 24 | 0 / 14 |

The core alone, scalar core and SIMT unit, uses 4,730 LUTs, 1,451 registers, 28 DSP blocks and 14 block RAMs of 18 Kbit; the scalar core in it uses 2,010 LUTs, 813 registers
and 4 DSP blocks.

## 12. Tool versions

| Round | Verilator | RISC-V GCC | Commit | Regression |
| :--- | :--- | :--- | :---: | :---: |
| Main round | 5.036 | 14.2.0 | `0014505` | 4 / 4 |
| Versions of the GitHub workflow (Ubuntu 24.04) | 5.020 | 13.2 | `988305c` | 4 / 4 |

## 13. Errors found and fixed

| Error | Found by | Fixed in |
| :--- | :--- | :---: |
| `VBCAST` wrote lane 0 while it was inactive | Directed SIMT program | `1f795c8` |
| The active mask kept its value over a reset | Reset check of the test bench | `1f795c8` |
| `rvfi_mem_rmask` named the wrong bytes for loads with a byte offset | RVFI check | `1f795c8` |

## 14. Reproducing the results

```bash
./run_tests.sh                                                # regression
verif/act/run.sh <vtop> <elf dir> <results file>              # architecture tests
verif/spike/run.sh <spike> <spike build> <work dir> 1000 500 8000   # comparison with Spike
SEEDS=1200 ./run_simt.sh                                      # random SIMT programs
```

Set-up of the reference models: [verif/README.md](verif/README.md). Board: [fpga/arty_bench/README.md](fpga/arty_bench/README.md).
