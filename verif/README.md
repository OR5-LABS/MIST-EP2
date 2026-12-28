# Verification of MIST-EP2 against reference models

Two set-ups: the RISC-V Architectural Certification Tests, whose expected values come from the Sail reference model, and
random programs that run on the core and on Spike at the same time. The tests are directed tests, not a full verification.
Results are in `results/`, with the commit they belong to.

| Path | Purpose |
|---|---|
| `tb/` | The core with a 16 MB RAM and test devices, an ELF loader and an instruction trace |
| `act/mkconfig.py` | Describes the core to the test suite: the list of its architectural choices |
| `act/run.sh` | Runs every compiled test and counts the results |
| `simt/` | Random SIMT programs and a model of the lanes in Python; `run_simt.sh` uses them |
| `spike/` | Random programs with interrupts on the core and on Spike, compared after every instruction, with and without wait states |

The suite itself is not copied here. Needed: riscv-arch-test `ff048d2af0f435591255c37d2cd07a2f4b2b7c26` with its Python
packages in an active virtual environment, the Sail RISC-V model 0.17.1, GCC 15 and Verilator. `$W` is a work directory on
a file system that can execute files, `$ACT` the riscv-arch-test checkout.

```bash
verif/tb/build.sh . $W/vt
python3 verif/act/mkconfig.py $ACT $W/cfg <gcc prefix> <sail_riscv_sim>
(cd $ACT && CONFIG_FILES=$W/cfg/test_config.yaml WORKDIR=$W/actwork \
  make)
verif/act/run.sh $W/vt/obj/vtop $W/actwork/mist-ep2/elfs $W/results
```

Spike does not know the SIMT instructions: `spike/simt.h` is a second model of them, which works on the registers of Spike. After every
instruction the bench compares all registers of all lanes, the mask and the stack.

Comparison with Spike (`7d673bdd2582a39e39d128167c80d0e068124f5d`, built as static libraries):

```bash
verif/spike/run.sh $SPIKE $SPIKE/build $W/spike 1000 500 8000
```
