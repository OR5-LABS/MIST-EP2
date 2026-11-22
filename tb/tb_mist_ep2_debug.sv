// ============================================================================
// tb_mist_ep2_debug.sv — self-checking RISC-V Debug-Module testbench for MIST-EP2.
//
// MIST-EP2 exposes its Debug-Module hooks DIRECTLY on mist_ep2_core (dbg_haltreq,
// dbg_resumereq, dbg_halted, dbg_dpc, dbg_cause, and a single-beat abstract
// GPR access port). This TB therefore instantiates mist_ep2_core directly (the
// SoC does not wire the debug ports) with a small imem/dram model that mirrors
// mist_ep2_soc's word-indexed IMEM + DRAM @0x8000_0000 + tohost @0x2000_0000.
//
// Sequence (all built on the haltreq path — the primary DM entry):
//   1. Run the program (programs/build/mist_ep2_debug.hex): x5 counts up in a loop.
//   2. Assert dbg_haltreq -> confirm dbg_halted, dbg_cause==3 (haltreq),
//      and dbg_dpc points INSIDE the loop (sane saved PC).
//   3. Abstract READ x5 -> must be nonzero and < limit (mid-loop counter).
//   4. Abstract WRITE a sentinel into x6.  Read x6 back -> must equal sentinel.
//   5. Deassert haltreq, pulse dbg_resumereq -> core leaves debug mode.
//   6. Program runs to completion; its exit path stores x6 to DRAM[0] and
//      writes tohost=1. Confirm DRAM[0] == the debug-written sentinel, proving
//      the debug-written register value is in effect after resume.
//
// NEGATIVE CONTROL (+NEGCTRL=1): skip the abstract WRITE of x6. The exit path
// then stores the program's ORIGINAL x6 (0x11111111), not the sentinel, so the
// final DRAM[0] check MUST fail — proving the write+resume check is load-bearing.
//
// Reports "DEBUG: PASS" or "DEBUG: FAIL (...)".
// ============================================================================
`timescale 1ns/1ps

module tb_mist_ep2_debug;
  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;

  // ---- core <-> memory model wires -----------------------------------------
  logic [31:0] imem_addr, imem_rdata;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic        dmem_re, dmem_we;
  logic [3:0]  dmem_be;

  // retire / rvfi ports (unused here but must be connected)
  logic        rv; logic [31:0] rpc, rins, rval; logic rwe; logic [4:0] rrd;
  logic        rvfi_valid, rvfi_trap, rvfi_halt, rvfi_intr;
  logic [63:0] rvfi_order;
  logic [31:0] rvfi_insn;
  logic [1:0]  rvfi_mode, rvfi_ixl;
  logic [4:0]  rvfi_rs1_addr, rvfi_rs2_addr, rvfi_rd_addr;
  logic [31:0] rvfi_rs1_rdata, rvfi_rs2_rdata, rvfi_rd_wdata;
  logic [31:0] rvfi_pc_rdata, rvfi_pc_wdata;
  logic [31:0] rvfi_mem_addr, rvfi_mem_rdata, rvfi_mem_wdata;
  logic [3:0]  rvfi_mem_rmask, rvfi_mem_wmask;

  // ---- debug hooks ---------------------------------------------------------
  logic        dbg_haltreq, dbg_resumereq, dbg_halted;
  logic [31:0] dbg_dpc;
  logic [2:0]  dbg_cause;
  logic        dbg_ar_valid, dbg_ar_write;
  logic [4:0]  dbg_ar_regno;
  logic [31:0] dbg_ar_wdata, dbg_ar_rdata;
  logic        dbg_ar_done;

  mist_ep2_core dut (
    .clk(clk), .rst(rst),
    .imem_addr(imem_addr), .imem_rdata(imem_rdata),
    .dmem_addr(dmem_addr), .dmem_re(dmem_re), .dmem_we(dmem_we),
    .dmem_be(dmem_be), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins),
    .retire_rd_we(rwe), .retire_rd(rrd), .retire_rd_val(rval),
    .rvfi_valid(rvfi_valid), .rvfi_order(rvfi_order), .rvfi_insn(rvfi_insn),
    .rvfi_trap(rvfi_trap), .rvfi_halt(rvfi_halt), .rvfi_intr(rvfi_intr),
    .rvfi_mode(rvfi_mode), .rvfi_ixl(rvfi_ixl),
    .rvfi_rs1_addr(rvfi_rs1_addr), .rvfi_rs2_addr(rvfi_rs2_addr),
    .rvfi_rs1_rdata(rvfi_rs1_rdata), .rvfi_rs2_rdata(rvfi_rs2_rdata),
    .rvfi_rd_addr(rvfi_rd_addr), .rvfi_rd_wdata(rvfi_rd_wdata),
    .rvfi_pc_rdata(rvfi_pc_rdata), .rvfi_pc_wdata(rvfi_pc_wdata),
    .rvfi_mem_addr(rvfi_mem_addr), .rvfi_mem_rmask(rvfi_mem_rmask),
    .rvfi_mem_wmask(rvfi_mem_wmask), .rvfi_mem_rdata(rvfi_mem_rdata),
    .rvfi_mem_wdata(rvfi_mem_wdata),
    .dbg_haltreq(dbg_haltreq), .dbg_resumereq(dbg_resumereq),
    .dbg_halted(dbg_halted), .dbg_dpc(dbg_dpc), .dbg_cause(dbg_cause),
    .dbg_ar_valid(dbg_ar_valid), .dbg_ar_write(dbg_ar_write),
    .dbg_ar_regno(dbg_ar_regno), .dbg_ar_wdata(dbg_ar_wdata),
    .dbg_ar_rdata(dbg_ar_rdata), .dbg_ar_done(dbg_ar_done)
  );

  // ==========================================================================
  // Memory model — mirrors mist_ep2_soc: word-indexed IMEM @0, DRAM @0x8000_0000,
  // tohost @0x2000_0000. Async reads; sync byte-enabled write to DRAM.
  // ==========================================================================
  localparam int IMEM_WORDS = 8192;
  localparam int DRAM_WORDS = 8192;
  localparam logic [31:0] TOHOST_ADDR = 32'h2000_0000;
  localparam logic [31:0] DRAM_BASE   = 32'h8000_0000;

  logic [31:0] imem [0:IMEM_WORDS-1];
  logic [31:0] dram [0:DRAM_WORDS-1];

  assign imem_rdata = imem[imem_addr[$clog2(IMEM_WORDS)+1:2]];

  wire in_dram = (dmem_addr >= DRAM_BASE) && (dmem_addr < DRAM_BASE + DRAM_WORDS*4);
  wire [$clog2(DRAM_WORDS)-1:0] dram_idx =
        dmem_addr[$clog2(DRAM_WORDS)+1:2] - DRAM_BASE[$clog2(DRAM_WORDS)+1:2];
  wire in_imem = (dmem_addr < IMEM_WORDS*4);
  assign dmem_rdata = in_dram ? dram[dram_idx]
                    : in_imem ? imem[dmem_addr[$clog2(IMEM_WORDS)+1:2]] : 32'h0;

  wire [31:0] cur_word = dram[dram_idx];
  wire [31:0] merged_word = {
    dmem_be[3] ? dmem_wdata[31:24] : cur_word[31:24],
    dmem_be[2] ? dmem_wdata[23:16] : cur_word[23:16],
    dmem_be[1] ? dmem_wdata[15:8]  : cur_word[15:8],
    dmem_be[0] ? dmem_wdata[7:0]   : cur_word[7:0]
  };

  logic        tohost_we; logic [31:0] tohost;
  always_ff @(posedge clk) begin
    tohost_we <= 1'b0;
    if (!rst && dmem_we) begin
      if (in_dram) dram[dram_idx] <= merged_word;
      else if (dmem_addr == TOHOST_ADDR) begin tohost <= dmem_wdata; tohost_we <= 1'b1; end
    end
  end

  // ==========================================================================
  // Abstract-access helpers (single-beat handshake against mist_ep2_core).
  // Assert dbg_ar_valid for one cycle; the core services it IN the S_DEBUG
  // state and pulses dbg_ar_done with dbg_ar_rdata valid (for reads).
  // ==========================================================================
  integer wcnt;
  task automatic ar_read(input [4:0] regno, output [31:0] data);
    begin
      dbg_ar_regno = regno; dbg_ar_write = 1'b0; dbg_ar_wdata = 32'h0;
      dbg_ar_valid = 1'b1;
      // hold valid until the core acknowledges with done (robust to any
      // S_DEBUG entry latency); then capture rdata on the done cycle.
      @(posedge clk);
      wcnt = 0;
      while (!dbg_ar_done && wcnt < 40) begin @(posedge clk); wcnt = wcnt + 1; end
      data = dbg_ar_rdata;
      dbg_ar_valid = 1'b0;
      @(posedge clk);
    end
  endtask
  task automatic ar_write(input [4:0] regno, input [31:0] data);
    begin
      dbg_ar_regno = regno; dbg_ar_write = 1'b1; dbg_ar_wdata = data;
      dbg_ar_valid = 1'b1;
      @(posedge clk);
      wcnt = 0;
      while (!dbg_ar_done && wcnt < 40) begin @(posedge clk); wcnt = wcnt + 1; end
      dbg_ar_valid = 1'b0; dbg_ar_write = 1'b0;
      @(posedge clk);
    end
  endtask

  // ==========================================================================
  // Test sequence
  // ==========================================================================
  string  imem_file; integer i, errors = 0, negctrl = 0, hcnt;
  logic [31:0] x5_val, x6_rd, dram0;
  localparam logic [31:0] SENTINEL = 32'hC0FFEE42;

  task automatic chk(input [255:0] nm, input [31:0] got, input [31:0] exp);
    begin
      if (got !== exp) begin
        $display("[DBG] FAIL %0s: got %08x exp %08x", nm, got, exp); errors = errors + 1;
      end else $display("[DBG] ok   %0s = %08x", nm, got);
    end
  endtask

  initial begin
    if (!$value$plusargs("IMEM=%s", imem_file)) begin $display("FATAL no +IMEM"); $finish; end
    if ($value$plusargs("NEGCTRL=%d", negctrl)) ;
    for (i = 0; i < IMEM_WORDS; i = i + 1) imem[i] = 32'h0000_0013; // nop fill
    for (i = 0; i < DRAM_WORDS; i = i + 1) dram[i] = 32'h0;
    $readmemh(imem_file, imem);

    dbg_haltreq = 1'b0; dbg_resumereq = 1'b0;
    dbg_ar_valid = 1'b0; dbg_ar_write = 1'b0; dbg_ar_regno = 5'd0; dbg_ar_wdata = 32'h0;

    rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;
    $display("[DBG] reset released (negctrl=%0d)", negctrl);

    // ---- let the loop spin a while so the counter is comfortably mid-run ----
    repeat (120) @(posedge clk);

    // ---- (1) HALT: assert haltreq, wait for the core to park ---------------
    dbg_haltreq = 1'b1;
    hcnt = 0;
    while (!dbg_halted && hcnt < 200) begin @(posedge clk); hcnt = hcnt + 1; end
    if (!dbg_halted) begin
      $display("[DBG] FAIL: core did not halt on haltreq"); errors = errors + 1;
    end else begin
      $display("[DBG] ok   halted after %0d cyc, dpc=%08x cause=%0d", hcnt, dbg_dpc, dbg_cause);
      // cause must be 3 (haltreq)
      chk("dcsr.cause(haltreq)", {29'd0, dbg_cause}, 32'd3);
      // dpc must be sane: inside the program text (well below IMEM top, word-aligned-ish).
      if (dbg_dpc >= (IMEM_WORDS*4) || dbg_dpc < 32'd4) begin
        $display("[DBG] FAIL: dpc=%08x out of program range", dbg_dpc); errors = errors + 1;
      end else $display("[DBG] ok   dpc sane (inside program) = %08x", dbg_dpc);
    end

    // ---- confirm the core STAYS halted (does not retire) -------------------
    begin
      logic [31:0] a_before, a_after;
      ar_read(5'd5, a_before);         // x5 snapshot
      repeat (30) @(posedge clk);      // let cycles pass while halted
      ar_read(5'd5, a_after);
      chk("counter frozen while halted", a_after, a_before);
    end

    // ---- (2) abstract READ x5: nonzero, < limit (mid-loop counter) ---------
    ar_read(5'd5, x5_val);
    if (x5_val == 32'd0 || x5_val >= 32'd2000) begin
      $display("[DBG] FAIL: x5=%0d not a sane mid-loop counter", x5_val); errors = errors + 1;
    end else $display("[DBG] ok   abstract READ x5 = %0d (mid-loop)", x5_val);

    // ---- (3) abstract WRITE x6 <- SENTINEL, then read it back --------------
    if (!negctrl) begin
      ar_write(5'd6, SENTINEL);
      ar_read(5'd6, x6_rd);
      chk("abstract WRITE/READ x6", x6_rd, SENTINEL);
    end else begin
      $display("[DBG] NEGCTRL: skipping abstract WRITE of x6 (x6 keeps 0x11111111)");
    end

    // ---- (4) RESUME: deassert haltreq first, then pulse resumereq ----------
    dbg_haltreq = 1'b0;
    @(posedge clk);
    dbg_resumereq = 1'b1; @(posedge clk); dbg_resumereq = 1'b0;
    // wait for the core to leave debug mode
    hcnt = 0;
    while (dbg_halted && hcnt < 50) begin @(posedge clk); hcnt = hcnt + 1; end
    if (dbg_halted) begin
      $display("[DBG] FAIL: core did not resume"); errors = errors + 1;
    end else $display("[DBG] ok   resumed (left debug mode after %0d cyc)", hcnt);

    // ---- (5) let the program run to completion (tohost) --------------------
    hcnt = 0;
    while (!tohost_we && hcnt < 100000) begin @(posedge clk); hcnt = hcnt + 1; end
    if (!tohost_we) begin
      $display("[DBG] FAIL: program did not reach tohost after resume"); errors = errors + 1;
    end else begin
      $display("[DBG] ok   program completed, tohost=%08x", tohost);
      chk("tohost done marker", tohost, 32'd1);
      dram0 = dram[0];
      if (!negctrl) begin
        // DRAM[0] must be the DEBUG-WRITTEN sentinel, not the program default.
        chk("DRAM[0] == debug-written x6", dram0, SENTINEL);
      end else begin
        // NEGATIVE CONTROL: we skipped the write, so DRAM[0] is the program's
        // own 0x11111111 and the "== SENTINEL" expectation MUST fail.
        $display("[DBG] NEGCTRL: DRAM[0]=%08x (expect program default 0x11111111)", dram0);
        chk("DRAM[0] == debug-written x6", dram0, SENTINEL);   // deliberately fails
      end
    end

    if (errors == 0) $display("DEBUG: PASS");
    else             $display("DEBUG: FAIL (%0d errors)", errors);
    $finish;
  end

  initial begin #2000000; $display("DEBUG: FAIL (timeout)"); $finish; end
endmodule
