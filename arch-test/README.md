# RISC-V Architecture Test: MIST-EP2

Runs the official riscv-arch-test suite, tag 2.7.4 (legacy framework with
in-repo reference signatures), against the scalar RV32IMAC control core of MIST-EP2.
The suite and its reference signatures are used unmodified; only the files in
this directory and `tb/tb_mist_ep2_arch.sv` are core specific.

## Run

    ./build.sh arch        # build the simulator and run all suites
    make arch              # same, via the top-level Makefile
    python3 arch-test/run_arch_test.py --suite C   # one suite (simulator must be built)

The runner uses `arch-test/riscv-arch-test` if it exists (for example a
symlink to a local checkout of the 2.7.4 tag) and otherwise runs
`git clone --branch 2.7.4` of the upstream repository. It needs
`riscv-none-elf-gcc` (or another riscv GCC with Zicsr support) and Verilator.
`arch-test/build/`, `riscv-arch-test`, `riscv-test-suite` and `riscv-test-env`
are git-ignored.

## Configuration tested

`mist_ep2_core` runs behind the existing `tb/mist_ep2_isa_soc.sv` (one unified
instruction+data RAM at 0x0, reset PC 0, tohost at 0x2000_0000), instantiated
from `tb/tb_mist_ep2_arch.sv` with 2 MB. This is the scalar/control lane that
runs the program; the 8 SIMT lanes are not exercised. Suites: I, M, C,
Zifencei. The privilege suite is not run: the core has no CSRs, mtvec or trap
machinery (SYSTEM opcode is a NOP).

## Result

74 tests in the selected suites, 73 run, 73 passed, 0 failed, 1 skipped.

Skipped:

| Test | Reason |
|---|---|
| C/cebreak-01 | Checks the breakpoint trap taken by `c.ebreak` (mtvec/mepc/mcause). `mist_ep2_core` decodes the whole SYSTEM opcode as a NOP (`OP_SYSTEM: ;` in `rtl/mist_ep2_core.sv`), so no trap can occur. Same limitation as the rv32mi skip in `run_isa.sh`. |

## Not covered by this suite version

riscv-arch-test 2.7.4 has rv32i_m suites I, M, C, F, K, Zifencei and privilege
only. There is no A (atomics) suite and no B/Zb* suite, so those extensions are
not covered here. The SIMT custom instructions (VSETMASK, VADD, VREDSUM, ...) are outside the scope of this suite.
