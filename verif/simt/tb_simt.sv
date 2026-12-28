// tb_simt.sv - runs a program of simt.py and prints every write of a scalar register, for the comparison with the model
module tb_simt;
  logic clk = 0, rst = 1; always #5 clk = ~clk;
  logic [31:0] tohost, pc, ins, val; logic thwe, rv, we; logic [4:0] rd; string f; int fd, n = 0;
  mist_ep2_soc dut (.clk, .rst, .tohost, .tohost_we(thwe), .retire_valid(rv), .retire_pc(pc), .retire_instr(ins), .retire_rd_we(we), .retire_rd(rd), .retire_rd_val(val));
  initial begin
    if (!$value$plusargs("hex=%s", f)) $fatal(1, "+hex=<file>"); $readmemh(f, dut.imem);
    if (!$value$plusargs("out=%s", f)) $fatal(1, "+out=<file>"); fd = $fopen(f, "w"); repeat (4) @(posedge clk); #1 rst = 0;
  end
  always @(posedge clk) if (!rst) begin
    n <= n + 1; if (rv && we) $fdisplay(fd, "%08x %08x %2d %08x", pc, ins, rd, val);
    if (thwe || n > 200000) begin $display("%s after %0d cycles", thwe ? "finished" : "TIMEOUT", n); $fclose(fd); $finish; end
  end
endmodule
