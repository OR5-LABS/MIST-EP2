# third_party

## `riscv-tests/`

The official RISC-V ISA test suite from
[riscv-software-src/riscv-tests](https://github.com/riscv-software-src/riscv-tests),
vendored unmodified. Only what `run_isa.sh` actually builds is kept:

| Path | Contents |
|---|---|
| `riscv-tests/isa/rv32ui/*.S` | 42 RV32I user-mode tests (thin wrappers) |
| `riscv-tests/isa/rv64ui/*.S` | the 42 shared test bodies those wrappers include |
| `riscv-tests/isa/rv32um/*.S` | 8 RV32M user-mode tests |
| `riscv-tests/isa/macros/scalar/test_macros.h` | the `TEST_*` assertion macros |
| `riscv-tests/LICENSE` | upstream 3-clause BSD license |

Nothing under `riscv-tests/` is edited. The suites MIST-EP2 cannot run are not
deleted — they are simply not vendored, and `run_isa.sh` prints them as
skipped with the reason.

## `env/`

`env/riscv_test.h` and `env/link.ld` are **OR5 Labs originals** (MIT, like the
rest of this repository), not vendored code. They replace the upstream
`riscv-tests/env/p` environment, which needs CSRs, `mtvec` and an `ecall` trap
handler that MIST-EP2 does not implement. See the comment at the top of
`env/riscv_test.h` for the entry point, tohost address and trap-vector
decisions.
