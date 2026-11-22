// tb_mist_ep2.sv — smoke testbench for the MIST-EP2 GPU/GPGPU control SoC.
//   vvp sim/tb_mist_ep2 +IMEM=programs/build/mist_ep2_smoke.hex
// tohost == 1 -> PASS, else FAIL.
//
// +RESETCHK=1 switches the testbench to a reset-coherence check instead of the
// tohost verdict: run until the program has put the core into a diverged SIMT
// state (active mask nonzero and/or a pushed mask-stack entry), then assert rst
// again and require EVERY piece of SIMT control state to be back at its reset
// value. `initial` values do not exist in synthesised flops, so control state
// that only the initial block clears is state a real reset never clears.
// Prints "RESET: PASS" or "RESET: FAIL (...)".
`timescale 1ns/1ps
module tb_mist_ep2;
  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;
  logic [31:0] tohost; logic tohost_we;
  logic rv; logic [31:0] rpc, rins, rval; logic rwe; logic [4:0] rrd;

  mist_ep2_soc dut(
    .clk(clk), .rst(rst), .tohost(tohost), .tohost_we(tohost_we),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins),
    .retire_rd_we(rwe), .retire_rd(rrd), .retire_rd_val(rval)
  );

  string imem_file; integer i; integer resetchk = 0;
  initial begin
    if (!$value$plusargs("IMEM=%s", imem_file)) begin $display("FATAL: no +IMEM"); $finish; end
    if ($value$plusargs("RESETCHK=%d", resetchk)) ;
    for (i = 0; i < 8192; i = i + 1) begin dut.imem[i] = 32'h0000_0013; dut.dram[i] = 32'h0; end
    $display("[TB] Loading IMEM from: %s", imem_file);
    $readmemh(imem_file, dut.imem);
    rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;
    $display("[TB] Reset released");
  end

  integer cycle = 0;
  always @(posedge clk) begin
    if (!rst) cycle <= cycle + 1;
    if (!resetchk && tohost_we) begin
      $display("[TB] tohost = 0x%08x at cycle %0d", tohost, cycle);
      if (tohost == 32'd1) $display("[TB] PASS"); else $display("[TB] FAIL (code %0d)", tohost);
      $finish;
    end
    if (cycle > 20000) begin $display("[TB] TIMEOUT"); $finish; end
  end

  // ---- reset-coherence check -------------------------------------------------
  integer rc_errors = 0, rc_wait = 0, rc_armed = 0;
  initial begin
    if (!$value$plusargs("RESETCHK=%d", resetchk)) resetchk = 0;
    if (resetchk) begin
      @(negedge rst);                         // the program is running
      // wait for it to load a nonzero, known SIMT active mask
      while (!rc_armed && rc_wait < 20000) begin
        @(posedge clk); rc_wait = rc_wait + 1;
        if ((^dut.u_core.lanemask !== 1'bx) && (dut.u_core.lanemask !== 8'h00))
          rc_armed = 1;
      end
      if (!rc_armed) begin
        $display("[TB] RESET: FAIL (program never set a nonzero lanemask)");
        $finish;
      end
      $display("[TB] pre-reset SIMT state: lanemask=%02x msp=%0d",
               dut.u_core.lanemask, dut.u_core.msp);
      // assert reset again and check the core came back to a defined state
      rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0; @(posedge clk);
      if (dut.u_core.lanemask !== 8'h00) begin
        $display("[TB] RESET: lanemask survived reset: %02x (expected 00)",
                 dut.u_core.lanemask);
        rc_errors = rc_errors + 1;
      end
      if (dut.u_core.msp !== 3'd0) begin
        $display("[TB] RESET: msp survived reset: %0d (expected 0)", dut.u_core.msp);
        rc_errors = rc_errors + 1;
      end
      if (dut.u_core.pc !== 32'd0) begin
        $display("[TB] RESET: pc after reset = %08x (expected 00000000)", dut.u_core.pc);
        rc_errors = rc_errors + 1;
      end
      if (rc_errors == 0) $display("RESET: PASS");
      else                $display("RESET: FAIL (%0d errors)", rc_errors);
      $finish;
    end
  end
endmodule
