# MIST-EP2 Core Benchmark Report

Cycle-accurate performance evaluation of the **MIST-EP2** (RV32IMAC + 8-Lane SIMT) core in Verilator simulation.

---

## Executive Summary

| Benchmark | Workload | Status | Cycles | Score |
| :--- | :--- | :---: | :---: | :---: |
| **CoreMark 1.0** | 10 iterations | **PASS** | 7,337,423 | **1.3629 CoreMark/MHz** |
| **Dhrystone 2.1** | 1,000 runs | **PASS** | 1,106,071 | **0.514 DMIPS/MHz** (CPI = 2.247) |

---

## Detailed Performance Analysis

### 1. CoreMark 1.0

- **Compiler:** `riscv64-unknown-elf-gcc (13.2.0) -march=rv32imac -mabi=ilp32 -O2`
- **Total Ticks:** 7,337,423 cycles across 10 iterations (733,742.3 cycles/iteration)
- **Validation:** All 4 validation checksums verified (`seedcrc=0xe9f5`, `crclist=0xe714`, `crcmatrix=0x1fd7`, `crcstate=0x8e3a`, `crcfinal=0xfcaf`).
- **CoreMark / MHz:** **1.3629**

### 2. Dhrystone 2.1

- **Execution:** 1,000 runs, non-register variables.
- **Cycles:** 1,106,071 cycles for 492,031 instructions retired.
- **Cycles Per Instruction (CPI):** **2.247**
- **Dhrystones / Second / MHz:** **904**
- **DMIPS / MHz:** **0.514** (VAX-11/780 baseline of 1,757 Dhrystones/second).

---

## Architecture Efficiency Notes

- **Multi-Cycle Control Core:** Lane 0 acts as the scalar master, processing scalar instructions with deterministic multi-cycle execution.
- **Hardware Misaligned Support:** Misaligned memory access split over 2 bus beats with zero trap overhead.
- **8-Lane SIMT Integer Acceleration:** Single instruction issues across 8 integer execution units simultaneously, providing massive parallel throughput for data-parallel graphics and mathematical kernels.

---

## Reproduction Commands

```bash
# Build Verilator model and execute full benchmark suite
make bench

# Or run benchmarks individually
make coremark
make dhrystone
```
