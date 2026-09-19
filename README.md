# Surya

**SIMT (GPU-class) RV32IMAC core**. Part of the OR5 Labs AstraV core family.

[![CI](https://github.com/OR5-LABS/surya/actions/workflows/ci.yml/badge.svg)](https://github.com/OR5-LABS/surya/actions/workflows/ci.yml)

> **Status: research prototype.** It builds, passes its own self-checking simulations and passes the user-mode official RISC-V ISA tests listed under [ISA test results](#isa-test-results). It has not been through RISCOF architectural compliance, formal verification or silicon, has no CSRs or trap support, and is not production-ready.

## Purpose

The family's GPU-style core: one instruction stream driving eight predicated integer lanes.

| | |
|---|---|
| ISA | RV32IMAC + custom SIMT instructions. **No Zicsr and no traps** — the whole SYSTEM opcode decodes as a NOP. |
| Specialty | SIMT execution for data-parallel kernels. |
| License | MIT |

## Microarchitecture

- Multi-cycle scalar/control core (lane 0) owns the PC, branches and loads/stores.
- 8 identical integer ALU lanes execute the same op on their own operands; an active mask predicates commits.
- Custom-0 (`0x0B`) SIMT instructions: `VSETMASK`, `VBCAST`, `VLANEW`, `VADD`/`VSUB`/`VAND`/`VOR`/`VXOR`/`VSLL`/`VMUL`, `VREDSUM`, `VLANERD`, `VSHFLDN` (warp shuffle-down), and the divergence/reconvergence set `VLT`/`VPUSH`/`VELSE`/`VPOP` over a depth-4 mask stack.
- Hardware misaligned data access: a load or store that crosses a word boundary is split into two bus beats.
- `LR.W`/`SC.W`/`AMO*.W` with a single-hart reservation; RV32C fetch through `gandiva_rvc`.
- RVFI retirement port (one in-order channel) and, under `-DRISCV_DEBUG`, a minimal in-core Debug-Module overlay.

## Build and test

Requirements: Icarus Verilog 12, Python 3 and a RISC-V GCC. Scripts look for `riscv-none-elf-gcc` on `PATH`, or in the directory given by `RISCV_TC`. On Ubuntu, `gcc-riscv64-unknown-elf` works once aliased to the `riscv-none-elf-` prefix (see `.github/workflows/ci.yml`).

```bash
./run_tests.sh             # run every test and compare with tests/expected.txt
./run_tests.sh --baseline  # re-record the baseline after an intended change

./build.sh                 # SoC smoke + 8-lane SIMT directed test + reset check
./run_isa.sh               # official riscv-tests (rv32ui, rv32um, rv32ua, rv32uc)
./run_debug.sh             # Debug-Module checker (+ its negative control)
./run_rvfi.sh              # RVFI retirement checker (+ its three negative controls)
```

`run_tests.sh` compares each script's exit code and PASS/FAIL verdict counts with the recorded baseline, because most testbenches end with `$finish` and exit 0 even on failure. Each script additionally turns its testbench's verdict into its own exit status through the shared helpers in `tests/verdict.sh`: a script exits non-zero if its testbench prints FAIL, TIMEOUT, MISMATCH or an error, or fails to print a PASS verdict at all.

The negative controls run as part of the normal invocation and are asserted to fail: `run_debug.sh negctrl`, `run_rvfi.sh negctrl|negstore|negload` run one control on its own and exit 0 when it correctly fails. Because the controls run in the default flow, the recorded baseline contains expected FAIL lines.

## Test status

Recorded in an Ubuntu 24.04 container (Icarus Verilog 12, GCC 13.2 for RISC-V) on 20 September 2026. `./run_tests.sh` exits 0 with this baseline.

| Script | Exit | PASS lines | FAIL lines | What it covers |
|---|---|---|---|---|
| `build.sh` | 0 | 3 | 0 | SoC smoke, 8-lane SIMT directed test, reset-coherence check |
| `run_debug.sh` | 0 | 1 | 3 | Debug-Module checker + 1 negative control (its FAIL lines are the control) |
| `run_isa.sh` | 0 | 61 | 0 | 61 official riscv-tests |
| `run_rvfi.sh` | 0 | 1 | 39 | RVFI checker + 3 negative controls (its FAIL lines are the controls) |

## ISA test results

`run_isa.sh` builds the official [riscv-tests](https://github.com/riscv-software-src/riscv-tests) (vendored under `third_party/riscv-tests`) against Surya's own bare-metal environment (`third_party/env`) and runs each one on the real `surya_core` inside `tb/surya_isa_soc.sv` — a unified-RAM SoC with the same core instance and the same tohost address (`0x2000_0000`) as `surya_soc`. A test passes only when it stores 1 to tohost.

**61 passed, 0 failed of 61.**

| Suite | Result |
|---|---|
| `rv32ui` | 42 / 42 |
| `rv32um` | 8 / 8 |
| `rv32ua` | 10 / 10 |
| `rv32uc` | 1 / 1 |

Suites that are **not** run, and why (`run_isa.sh` prints the same list every run):

| Suite | Reason |
|---|---|
| `rv32mi` | needs CSRs (`mtvec`/`mepc`/`mcause`/`mstatus`), `MRET` and taken exceptions; Surya decodes the whole SYSTEM opcode as a NOP and has no trap machinery |
| `rv32si` | Surya implements neither S-mode nor virtual memory |
| `rv32uf`, `rv32ud` | Surya has no floating-point unit (integer SIMT lanes only) |
| `rv32uzb*`, `rv32uzicond` | Surya implements no bit-manipulation or Zicond extensions |

## Known limitations

- **No CSRs and no traps.** The SYSTEM opcode (`ECALL`, `EBREAK`, `MRET`, all `CSRR*`) is decoded as a NOP, so there is no `mstatus`/`mtvec`/`mepc`/`mcause`, no interrupt or exception entry, and no illegal-instruction detection: an undefined encoding silently retires as a NOP with the PC advanced. This is why the `rv32mi` suite is not run. Adding a machine-mode CSR file and trap entry is a feature, not a bug fix, and has deliberately not been attempted here.
- **Misaligned accesses never fault.** They are completed in hardware over two bus beats, which is architecturally legal, but a core with traps would be expected to be able to report `CAUSE_MISALIGNED_LOAD`/`STORE` instead.
- `AMO*.W` truncates the address to the containing word rather than faulting on a misaligned atomic, again because there are no traps.
- The SIMT mask stack is 4 deep; a 5th nested `VLT`/`VPUSH` changes the active mask without pushing, so the matching `VPOP` restores the wrong parent mask. `run_isa.sh` does not cover this — it is a documented SIMT limitation, not something the ISA tests reach.
- Integer lanes only; no graphics or floating-point pipeline.
- No RISCOF architectural-compliance results, riscv-formal proofs, coverage data, FPGA timing closure or ASIC results are published yet.

## Vendored dependencies

- Stateless datapath leaf cells from the AstraV-era Gandiva (ALU, multiply/divide, register file, immediate generator and related packages) are vendored in `shared/gandiva/rtl/`. They are an older snapshot and are **not** kept in sync with [OR5-LABS/gandiva](https://github.com/OR5-LABS/gandiva).
- Common test programs, linker script and `bin2hex.py` from the AstraV tree are vendored in `shared/sw/`.
- The official riscv-tests sources used by `run_isa.sh` are vendored unmodified in `third_party/riscv-tests/` under their 3-clause BSD license. `third_party/env/` next to them is an OR5 Labs original, not vendored code — see `third_party/README.md`.

## Design notes

[`docs/design-notes.md`](docs/design-notes.md) describes the FSM, the SIMT execute stage and the custom instruction encodings as they are implemented in `rtl/surya_core.sv`.

## The AstraV family

See [or5.org](https://or5.org) and the other OR5-LABS repositories. Each core has a distinct role; pick the one whose purpose matches your workload.

## License

MIT. See [LICENSE](LICENSE).
