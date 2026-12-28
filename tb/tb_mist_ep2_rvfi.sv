// ============================================================================
// tb_mist_ep2_rvfi.sv — self-checking RVFI testbench for the multi-cycle
// MIST-EP2 core.  Build with -DRISCV_FORMAL, e.g.:
//   iverilog -g2012 -DRISCV_FORMAL ... tb/tb_mist_ep2_rvfi.sv
//   vvp sim/tb_mist_ep2_rvfi +IMEM=programs/build/smoke.hex
//
// MIST-EP2 retires at most ONE instruction per cycle (multi-cycle FSM), so a
// single RVFI channel is exact.  This TB reaches into dut.u_core.rvfi_* and
// asserts the core riscv-formal invariants on a REAL program run:
//   (a) rvfi_order increments by exactly 1 on each rvfi_valid.
//   (b) rvfi_rd_addr==0  =>  rvfi_rd_wdata==0.
//   (c) pc continuity: pc_wdata[n] == pc_rdata[n+1] (holds across traps because
//       pc_wdata already carries the mtvec/mepc redirect).
//   (d) rvfi_insn matches the instruction actually at rvfi_pc_rdata (checked for
//       the uncompressed instructions this RV32 program uses).
//   (e) on a store, rvfi_mem_wmask/addr/wdata reflect the committed write, and
//       that write is observed in memory.
// ============================================================================
`timescale 1ns/1ps

module tb_mist_ep2_rvfi;
  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;

  logic [31:0] tohost; logic tohost_we;
  logic        rv; logic [31:0] rpc, rins, rval; logic rwe; logic [4:0] rrd;

  mist_ep2_soc dut (
    .clk(clk), .rst(rst),
    .tohost(tohost), .tohost_we(tohost_we),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins),
    .retire_rd_we(rwe), .retire_rd(rrd), .retire_rd_val(rval)
  );

  string  imem_file; integer i, errors = 0, checked = 0, store_checks = 0;
  // Negative control: +NEG=1 skips one order tick at checked==8 so checker (a)
  // MUST fire -> proves the RVFI order checker is load-bearing.
  integer neg = 0;
  initial begin
    if (!$value$plusargs("IMEM=%s", imem_file)) begin $display("FATAL no +IMEM"); $finish; end
    if ($value$plusargs("NEG=%d", neg)) $display("[RVFI] NEG mode = %0d", neg);
    for (i = 0; i < 8192; i = i + 1) begin dut.imem[i] = 32'h0000_0013; dut.dram[i] = 32'h0; end
    $display("[RVFI] Loading IMEM from: %s", imem_file);
    $readmemh(imem_file, dut.imem);
    rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;
  end

  logic [63:0] expect_order = 64'd0;
  logic [31:0] prev_pc_wdata; logic have_prev = 1'b0;

  always @(posedge clk) begin
    if (!rst && dut.u_core.rvfi_valid) begin
      checked = checked + 1;

      // (a) order contiguous
      if (neg != 0 && checked == 8) expect_order = expect_order + 64'd1; // neg-ctrl inject
      if (dut.u_core.rvfi_order !== expect_order) begin
        $display("[RVFI] FAIL: order=%0d exp=%0d", dut.u_core.rvfi_order, expect_order);
        errors = errors + 1;
      end
      expect_order = dut.u_core.rvfi_order + 64'd1;

      // (c) pc continuity
      if (have_prev && (dut.u_core.rvfi_pc_rdata !== prev_pc_wdata)) begin
        $display("[RVFI] FAIL: pc_rdata=%08x != prev pc_wdata=%08x (order %0d)",
                 dut.u_core.rvfi_pc_rdata, prev_pc_wdata, dut.u_core.rvfi_order);
        errors = errors + 1;
      end
      prev_pc_wdata = dut.u_core.rvfi_pc_wdata; have_prev = 1'b1;

      // insn defined
      if (^dut.u_core.rvfi_insn === 1'bx) begin
        $display("[RVFI] FAIL: insn X at order %0d", dut.u_core.rvfi_order); errors = errors + 1;
      end

      // (d) rvfi_insn matches the word at rvfi_pc_rdata (uncompressed RV32 only)
      if (dut.u_core.u_core.instr_len == 3'd4) begin
        if (dut.u_core.rvfi_insn !== dut.imem[dut.u_core.rvfi_pc_rdata[31:2]]) begin
          $display("[RVFI] FAIL: insn=%08x != imem[pc=%08x]=%08x (order %0d)",
                   dut.u_core.rvfi_insn, dut.u_core.rvfi_pc_rdata,
                   dut.imem[dut.u_core.rvfi_pc_rdata[31:2]], dut.u_core.rvfi_order);
          errors = errors + 1;
        end
      end

      // (b) x0 writes carry wdata==0
      if (dut.u_core.rvfi_rd_addr == 5'd0 && dut.u_core.rvfi_rd_wdata != 32'd0) begin
        $display("[RVFI] FAIL: x0 wdata!=0 at order %0d", dut.u_core.rvfi_order); errors = errors + 1;
      end

      // (e) store: wmask/addr/wdata reflect a committed write to DRAM.
      // The addressed word is in DRAM; check that the masked bytes of rvfi_mem_wdata
      // land at rvfi_mem_addr. (dram is written this same cycle, so read next edge.)
      if (dut.u_core.rvfi_mem_wmask != 4'd0 &&
          dut.u_core.rvfi_mem_addr >= 32'h8000_0000) begin
        store_checks = store_checks + 1;
        check_store(dut.u_core.rvfi_mem_addr, dut.u_core.rvfi_mem_wmask,
                    dut.u_core.rvfi_mem_wdata, dut.u_core.rvfi_order);
      end
    end
  end

  // verify a committed store landed in DRAM (masked-byte compare)
  task check_store(input [31:0] addr, input [3:0] wmask,
                   input [31:0] wdata, input [63:0] ord);
    logic [31:0] didx, memw; integer b;
    begin
      @(negedge clk);   // let the SoC's synchronous DRAM write settle
      didx = (addr - 32'h8000_0000) >> 2;
      memw = dut.dram[didx];
      for (b = 0; b < 4; b = b + 1) begin
        if (wmask[b] && (memw[b*8 +: 8] !== wdata[b*8 +: 8])) begin
          $display("[RVFI] FAIL: store byte %0d addr=%08x mem=%02x wdata=%02x (order %0d)",
                   b, addr, memw[b*8 +: 8], wdata[b*8 +: 8], ord);
          errors = errors + 1;
        end
      end
    end
  endtask

  integer cycle = 0;
  always @(posedge clk) begin
    if (!rst) cycle <= cycle + 1;
    if (tohost_we) begin
      $display("[RVFI] retires checked=%0d, store_checks=%0d, errors=%0d",
               checked, store_checks, errors);
      if (errors == 0 && tohost == 32'd1 && checked > 0 && store_checks > 0)
           $display("RVFI: PASS");
      else $display("RVFI: FAIL");
      $finish;
    end
    if (cycle > 200000) begin $display("RVFI: FAIL (timeout)"); $finish; end
  end
endmodule
