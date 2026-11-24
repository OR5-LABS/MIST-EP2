// ============================================================================
// mist_ep2_isa_soc.sv — compliance SoC used ONLY by run_isa.sh / tb_mist_ep2_isa.
//
// The official riscv-tests link their code and their data contiguously into
// ONE read/write memory, and they signal their verdict by storing to a tohost
// location. mist_ep2_soc keeps IMEM (read-only to the data port) separate from
// DRAM @0x8000_0000, so it cannot host those images. This SoC wraps the SAME
// mist_ep2_core with a single unified RAM instead:
//
//   0x0000_0000 .. RAM_WORDS*4-1 : unified instruction + data RAM
//                                  (mist_ep2_core resets its PC to 0, so the test
//                                   image is linked at 0x0 — see compliance/
//                                   link.ld)
//   0x2000_0000                  : tohost word (write-only verdict port,
//                                   same address as mist_ep2_soc)
//
// Nothing else about the core changes: the core instance, its port list and
// its reset behaviour are identical to mist_ep2_soc's.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module mist_ep2_isa_soc
  import three_sipp_esr_pkg::*;
#(
  parameter int unsigned RAM_WORDS   = 16384,             // 64 KB unified RAM
  parameter logic [XLEN-1:0] TOHOST_ADDR = 32'h2000_0000
)(
  input  logic              clk,
  input  logic              rst,
  output logic [XLEN-1:0]   tohost,
  output logic              tohost_we,
  output logic              retire_valid,
  output logic [XLEN-1:0]   retire_pc,
  output logic [XLEN-1:0]   retire_instr,
  output logic              retire_rd_we,
  output logic [4:0]        retire_rd,
  output logic [XLEN-1:0]   retire_rd_val
);
  localparam int AW = $clog2(RAM_WORDS);

  logic [XLEN-1:0] ram [0:RAM_WORDS-1];

  logic [XLEN-1:0] imem_addr, imem_rdata;
  logic [XLEN-1:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic            dmem_re, dmem_we;
  logic [3:0]      dmem_be;

  mist_ep2_core u_core (
    .clk(clk), .rst(rst),
    .imem_addr(imem_addr), .imem_rdata(imem_rdata),
    .dmem_addr(dmem_addr), .dmem_re(dmem_re), .dmem_we(dmem_we),
    .dmem_be(dmem_be), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
    .retire_valid(retire_valid), .retire_pc(retire_pc),
    .retire_instr(retire_instr), .retire_rd_we(retire_rd_we),
    .retire_rd(retire_rd), .retire_rd_val(retire_rd_val)
  );

  wire [AW-1:0] iidx = imem_addr[AW+1:2];
  wire [AW-1:0] didx = dmem_addr[AW+1:2];
  wire          in_ram = (dmem_addr < RAM_WORDS*4);

  assign imem_rdata = ram[iidx];
  assign dmem_rdata = in_ram ? ram[didx] : 32'h0;

  logic            tohost_we_r;
  logic [XLEN-1:0] tohost_r;
  assign tohost    = tohost_r;
  assign tohost_we = tohost_we_r;

  wire [XLEN-1:0] cur_word = ram[didx];
  wire [XLEN-1:0] merged_word = {
    dmem_be[3] ? dmem_wdata[31:24] : cur_word[31:24],
    dmem_be[2] ? dmem_wdata[23:16] : cur_word[23:16],
    dmem_be[1] ? dmem_wdata[15:8]  : cur_word[15:8],
    dmem_be[0] ? dmem_wdata[7:0]   : cur_word[7:0]
  };

  always_ff @(posedge clk) begin
    tohost_we_r <= 1'b0;
    if (!rst) begin
      if (dmem_we) begin
        if (in_ram) ram[didx] <= merged_word;
        else if (dmem_addr == TOHOST_ADDR) begin
          tohost_r <= dmem_wdata; tohost_we_r <= 1'b1;
        end
      end
    end
  end
endmodule
