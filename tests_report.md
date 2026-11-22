# MIST-EP2 Verification & Test Report

Comprehensive report of directed smoke tests, 8-lane SIMT functional tests, official Berkeley `riscv-tests` architectural compliance, Debug Module verification, and RVFI retirement port checking on the **MIST-EP2** (RV32IMAC + 8-Lane SIMT) processor core.

---

## 1. Test Summary Matrix

| Test Category | Command | Target / Suite | Verdict | Passing / Total |
| :--- | :--- | :--- | :---: | :---: |
| **SoC Smoke** | `make sim` (`./build.sh sim`) | RV32IM basic control smoke | **PASS** | 1/1 |
| **8-Lane SIMT Smoke** | `make sim` (`./build.sh sim`) | Predication, mask stack, warp shuffle, reduction | **PASS** | 1/1 |
| **Reset Coherence** | `make sim` (`./build.sh sim`) | Reset-release coherence check | **PASS** | 1/1 |
| **Debug Module** | `./run_debug.sh` | RISC-V 0.13.2 Debug Module abstract commands | **PASS** | 1/1 (neg caught) |
| **RVFI Checker** | `./run_rvfi.sh` | RISC-V Formal Interface retirement validation | **PASS** | 1/1 (neg caught) |
| **ISA Compliance** | `make isa` (`./run_isa.sh`) | Berkeley `riscv-tests` (`ui`, `um`, `ua`, `uc`) | **PASS** | 61/61 |
| **Verilator Benchmarks** | `make bench` (`make -C bench all`) | Cycle-accurate CoreMark 1.0 & Dhrystone 2.1 | **PASS** | 2/2 (CRCs Valid) |
| **Full Regression** | `make test` (`./run_tests.sh`) | Full battery verification against `tests/expected.txt` | **PASS** | 4/4 suites |

---

## 2. Berkeley ISA Compliance Breakdown (61/61 PASS)

- **`rv32ui` (Base Integer):** 42/42 passing.
- **`rv32um` (Multiply / Divide):** 8/8 passing.
- **`rv32ua` (Atomics):** 10/10 passing (`amoadd_w`, `amoand_w`, `amomax_w`, `amomaxu_w`, `amomin_w`, `amominu_w`, `amoor_w`, `amoswap_w`, `amoxor_w`, `lrsc`).
- **`rv32uc` (Compressed 16-bit):** 1/1 passing (`rvc`).

*Note on Unrun Suites:*
- `rv32mi`: MIST-EP2 omits machine CSRs and traps; the SYSTEM opcode decodes as NOP.
- `rv32si`: MIST-EP2 implements M-mode only (no virtual memory / S-mode).
- `rv32uf`, `rv32ud`: MIST-EP2 implements integer SIMT lanes only.

All tests execute via cycle-accurate Verilator simulation.
