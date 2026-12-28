# MIST-EP2 benchmarks on the Digilent Arty A7-100T

A minimal SoC around the core in this repository: 64 KB program and 32 KB data memory in block RAM,
a cycle counter and a UART. The block RAMs connect directly to the synchronous memory
ports of the core.

```bash
./bench.sh -f 100           # CoreMark: firmware, bitstream, program, capture the board's report
./bench.sh -b dhrystone     # Dhrystone 2.1
HERV=<path> ./bench.sh -b ntt   # 32-bit NTT of the HERV library, scalar and vector code, 128 KB data memory

sw/build.sh coremark -n 10 -o build/cm.mem && ./sim.sh build/cm.mem    # same SoC in Verilator, no board
```

The report is timed twice: by the cycle counter of the SoC, and by the PC, which records when each UART
line arrives (`results/*.times.txt`).

`bench.sh` needs Vivado and `riscv-none-elf-gcc` on `PATH` and the board on USB. It stops if timing is not met.
Clocks: 10 to 120 MHz in steps of 5. CoreMark runs for more than 10 seconds, as its rules require.

The CoreMark sources (`core_*.c`, `coremark.h`) are the unmodified EEMBC files; the build checks their MD5 sums.
Only `sw/coremark/port/` is ours. CoreMark is (c) EEMBC; see [LICENSE.md](sw/coremark/LICENSE.md).

## 32-bit NTT

`-b ntt` runs the 32-bit negacyclic NTT of the HERV library (q = 1073479681) and compares every result with a plain
transform computed on the board. Measured at 100 MHz, code and data in block RAM, GCC 14.2.0, RTL `dfe4559`, HERV `27ed5d2`,
in cycles. A product of two polynomials is two forward transforms, a multiplication and an inverse transform.

| n | Forward, scalar | Forward, vector | Inverse, scalar | Inverse, vector | Product, scalar | Product, vector |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 256 | 43,433 | 10,868 (4.00x) | 42,266 | 10,716 (3.94x) | 142,097 | 35,768 (3.97x) |
| 1024 | 207,654 | 50,778 (4.09x) | 200,824 | 50,500 (3.98x) | 667,501 | 165,164 (4.04x) |
| 4096 | 968,835 | 235,089 (4.12x) | 929,826 | 234,330 (3.97x) | 3,072,701 | 756,784 (4.06x) |

For n = 4096 the product takes 7.57 ms with vector code. With exactly the program of the earlier measurement, the vector forward transform on this core needs
234,567 cycles, and the earlier one (RTL `e31a9f1`, 40 MHz) 177,025: more cycles for each instruction, but 2.35 ms instead of 4.43 ms.

The benchmark SoC with 128 KB data memory meets 100 MHz with 0.310 ns to spare.
Logs: `results/ntt_100MHz.uart.txt`, `results/implementation_ntt_100MHz.txt`; the program of the earlier measurement:
`results/ntt_e31a9f1_program_100MHz.uart.txt` and `results/ntt_40MHz.uart.txt`.
