# Makefile -- top-level entry point for MIST-EP2 workflows

.PHONY: all sim test clean help

all: sim

sim:
	./build.sh sim

test:
	./run_tests.sh

clean:
	./build.sh clean
	rm -rf sim/

help:
	@echo "MIST-EP2 Build & Test Targets:"
	@echo "  make              compile RTL & run GPU smoke & SIMT tests via Verilator"
	@echo "  make sim          run GPU control smoke & 8-lane SIMT tests"
	@echo "  make test         run full regression check (expected.txt)"
	@echo "  make clean        clean simulation artifacts"
