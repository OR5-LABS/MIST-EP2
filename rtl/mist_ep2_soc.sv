// ============================================================================
// mist_ep2_soc.sv — "MIST-EP2" (the Sun): OR5's SIMT / GPGPU-class SoC.
//
// This top now instantiates the DISTINCT mist_ep2_core (its own multi-cycle
// RV32IM control core with a genuine 8-lane SIMT execute stage) — NOT
// three_sipp_esr_core. The SIMT capability lives INSIDE the pipeline as custom-0
// instructions (VSETMASK / VBCAST / VLANEW / VADD..VMUL / VREDSUM / VLANERD),
// so data-parallel execution is real in-pipeline work, not an MMIO peripheral.
//
// A tiny capability MMIO block remains only as a discoverable ID window:
//   +0x04 R  capid = 0x53550001 ("SU" v1): advertises the GPU/SIMT class.
//
// Address map (family-consistent): IMEM @0 · WARP @0x1000_0000 ·
// tohost @0x2000_0000 · DRAM @0x8000_0000.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module mist_ep2_soc
  import three_sipp_esr_pkg::*;
#(
  parameter int unsigned IMEM_WORDS = 8192,
  parameter int unsigned DRAM_WORDS = 8192,
  parameter logic [XLEN-1:0] WARP_BASE   = 32'h1000_0000,
  parameter logic [XLEN-1:0] TOHOST_ADDR = 32'h2000_0000,
  parameter logic [XLEN-1:0] DRAM_BASE   = 32'h8000_0000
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
  logic [XLEN-1:0] imem [0:IMEM_WORDS-1];
  logic [XLEN-1:0] dram [0:DRAM_WORDS-1];

  logic [XLEN-1:0] imem_addr, imem_rdata;
  logic [XLEN-1:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic            dmem_re, dmem_we;
  logic [3:0]      dmem_be;

  // ---- DISTINCT SIMT control core (mist_ep2_core, NOT three_sipp_esr_core) -----------
  mist_ep2_core u_core (
    .clk(clk), .rst(rst),
    .imem_addr(imem_addr), .imem_rdata(imem_rdata),
    .dmem_addr(dmem_addr), .dmem_re(dmem_re), .dmem_we(dmem_we),
    .dmem_be(dmem_be), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
    .retire_valid(retire_valid), .retire_pc(retire_pc),
    .retire_instr(retire_instr), .retire_rd_we(retire_rd_we),
    .retire_rd(retire_rd), .retire_rd_val(retire_rd_val)
  );

  wire [$clog2(IMEM_WORDS)-1:0] imem_idx = imem_addr[$clog2(IMEM_WORDS)+1:2];
  assign imem_rdata = imem[imem_idx];

  // ==========================================================================
  // Capability ID window (base 0x1000_0000) — discoverable class advertisement
  // ==========================================================================
  localparam logic [31:0] CAP_ID = 32'h5355_0001;    // "SU" + version 1

  wire [7:0]  warp_off = dmem_addr[7:0];
  wire        in_warp  = (dmem_addr[31:16] == WARP_BASE[31:16]);
  wire [31:0] warp_rdata = (warp_off == 8'h04) ? CAP_ID : 32'h0;

  // ---- memory decode -------------------------------------------------------
  wire in_dram = (dmem_addr >= DRAM_BASE) && (dmem_addr < DRAM_BASE + DRAM_WORDS*4);
  wire [$clog2(DRAM_WORDS)-1:0] dram_idx =
        dmem_addr[$clog2(DRAM_WORDS)+1:2] - DRAM_BASE[$clog2(DRAM_WORDS)+1:2];
  wire in_imem = (dmem_addr < IMEM_WORDS*4);
  wire [$clog2(IMEM_WORDS)-1:0] imem_didx = dmem_addr[$clog2(IMEM_WORDS)+1:2];

  assign dmem_rdata = in_dram ? dram[dram_idx]
                    : in_warp ? warp_rdata
                    : in_imem ? imem[imem_didx] : 32'h0;

  logic            tohost_we_r;
  logic [XLEN-1:0] tohost_r;
  assign tohost    = tohost_r;
  assign tohost_we = tohost_we_r;

  wire [XLEN-1:0] cur_word = dram[dram_idx];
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
        if (in_dram) dram[dram_idx] <= merged_word;
        else if (dmem_addr == TOHOST_ADDR) begin
          tohost_r <= dmem_wdata; tohost_we_r <= 1'b1;
        end
        // capid window is read-only: ignore writes
      end
    end
  end
endmodule
