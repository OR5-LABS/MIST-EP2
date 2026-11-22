// ============================================================================
// tb_mist_ep2_isa.sv — testbench that runs ONE official riscv-tests image on the
// MIST-EP2 core (via mist_ep2_isa_soc's unified RAM) and prints a single verdict:
//
//   ISA: PASS                      tohost == 1
//   ISA: FAIL (testnum N)          tohost == (N<<1)|1  (the test's own FAIL)
//   ISA: FAIL (unexpected trap)    tohost == 0x1337    (env trap handler)
//   ISA: FAIL (tohost 0x...)       any other tohost value
//   ISA: FAIL (timeout)            no tohost write inside MAX_CYCLES
//
// run_isa.sh turns that verdict line into the script's exit status.
//   vvp sim/tb_mist_ep2_isa +HEX=<image.hex> [+MAXCYC=<n>] [+TRACE=1]
// ============================================================================
`timescale 1ns/1ps

module tb_mist_ep2_isa;
  localparam int RAM_WORDS = 16384;

  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;
  logic [31:0] tohost; logic tohost_we;
  logic        rv; logic [31:0] rpc, rins, rval; logic rwe; logic [4:0] rrd;

  mist_ep2_isa_soc #(.RAM_WORDS(RAM_WORDS)) dut (
    .clk(clk), .rst(rst), .tohost(tohost), .tohost_we(tohost_we),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins),
    .retire_rd_we(rwe), .retire_rd(rrd), .retire_rd_val(rval)
  );

  string  hexf; integer i;
  integer max_cyc = 500000;
  integer do_trace = 0;

  initial begin
    if (!$value$plusargs("HEX=%s", hexf)) begin
      $display("ISA: FAIL (no +HEX argument)"); $finish;
    end
    if ($value$plusargs("MAXCYC=%d", max_cyc)) ;
    if ($value$plusargs("TRACE=%d", do_trace)) ;
    for (i = 0; i < RAM_WORDS; i = i + 1) dut.ram[i] = 32'h0;
    $readmemh(hexf, dut.ram);
    rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;
  end

  integer cycle = 0;
  always @(posedge clk) begin
    if (!rst) cycle <= cycle + 1;
    if (do_trace && rv)
      $display("[T] cyc=%0d pc=%08x instr=%08x rd=%0d we=%0b val=%08x",
               cycle, rpc, rins, rrd, rwe, rval);
    if (tohost_we) begin
      if      (tohost == 32'd1)      $display("ISA: PASS");
      else if (tohost == 32'h1337)   $display("ISA: FAIL (unexpected trap)");
      else if (tohost[0])            $display("ISA: FAIL (testnum %0d)", tohost >> 1);
      else                           $display("ISA: FAIL (tohost 0x%08x)", tohost);
      $finish;
    end
    if (cycle > max_cyc) begin $display("ISA: FAIL (timeout)"); $finish; end
  end
endmodule
