# dv/cocotb/Makefile — cocotb + Verilator verification for MIST-EP2
TOPLEVEL_LANG = verilog
SIM ?= verilator
TOPLEVEL = mist_ep2_soc
MODULE = test_mist_ep2_cocotb
override VLT_VERSION := 5.049

ROOT := $(abspath ../..)
R := $(ROOT)/rtl
G := $(ROOT)/shared/three_sipp_esr/rtl

VERILOG_SOURCES = \
	$(G)/three_sipp_esr_pkg.sv \
	$(G)/three_sipp_esr_alu.sv \
	$(G)/three_sipp_esr_regfile.sv \
	$(G)/three_sipp_esr_muldiv.sv \
	$(G)/three_sipp_esr_immgen.sv \
	$(R)/mist_ep2_core.sv \
	$(R)/mist_ep2_soc.sv

EXTRA_ARGS += -I$(G) -I$(R) \
	--timing --coverage-line \
	-Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL -Wno-PINMISSING -Wno-CASEINCOMPLETE -Wno-TIMESCALEMOD

PLUSARGS += +verilator+coverage+file+$(ROOT)/sim/cov_cocotb.dat

include $(shell cocotb-config --makefiles)/Makefile.sim
