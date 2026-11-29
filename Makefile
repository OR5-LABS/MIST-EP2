# Makefile -- top-level entry point for MIST-EP2 workflows

.PHONY: all sim arch coremark dhrystone bench isa test clean help formal cocotb rand-cosim coverage

all: sim

sim:
	./build.sh sim

coremark:
	./build.sh coremark

dhrystone:
	./build.sh dhrystone

bench:
	$(MAKE) -C bench all

isa:
	./run_isa.sh

arch:
	$(MAKE) -C arch-test test

test:
	./run_tests.sh

clean:
	./build.sh clean
	$(MAKE) -C bench clean
	rm -rf sim/ build/isa/

help:
	@echo "MIST-EP2 Build & Test Targets:"
	@echo "  make              compile RTL & run GPU smoke & SIMT tests via Verilator"
	@echo "  make sim          run GPU control smoke & 8-lane SIMT tests"
	@echo "  make dhrystone    run Dhrystone 2.1 benchmark (via Verilator)"
	@echo "  make coremark     run CoreMark 1.0 benchmark (via Verilator)"
	@echo "  make bench        run full Verilator benchmark suite & generate report"
	@echo "  make isa          run official Berkeley riscv-tests ISA suites (RV32IMAC)"
	@echo "  make arch         run the official RISC-V Architecture Test suite (riscv-arch-test 2.7.4)"
	@echo "  make test         run full regression check (expected.txt)"
	@echo "  make clean        clean simulation & benchmark artifacts"

formal:
	chmod +x formal/run_formal.sh && ./formal/run_formal.sh

cocotb:
	mkdir -p sim
	$(MAKE) -C dv/cocotb VLT_VERSION=5.049

rand-cosim:
	python3 dv/riscv_dv/gen_and_cosim.py --seeds 5

coverage:
	./tests/run_coverage.sh

