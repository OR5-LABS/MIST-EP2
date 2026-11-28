// ============================================================================
// mist_ep2_core.sv — "MIST-EP2": OR5's SIMT / GPGPU-class core.
//
// DISTINCT implementation — this is NOT three_sipp_esr_core. MIST-EP2 is its own
// non-pipelined (single-instruction-at-a-time, multi-cycle) RV32IM control
// core fused with a genuine 8-lane SIMT execute stage. Design ideas (SIMT
// warps, a scalar/control lane driving predicated data-parallel lanes, warp
// reductions) are drawn from the Vortex RISC-V GPU; all RTL is original.
//
// MICROARCHITECTURE (3 macro-states: FETCH -> EXECUTE -> [MULDIV wait] -> WB):
//   * A tiny FSM issues one scalar RV32IM instruction per pass. Lane 0 is the
//     scalar/control lane: it owns the architectural x-regfile, the PC, all
//     branches/jumps, loads/stores and CSR-free machine flow.
//   * The execute stage instantiates N_LANES = 8 IDENTICAL integer ALU lanes.
//     Every lane runs the SAME decoded ALU op on ITS OWN operands each cycle,
//     but only lanes whose active-mask bit is set commit. This is real SIMT:
//     one instruction stream, N data lanes, per-lane predication.
//   * Lanes 1..7 carry a private vector register file  vregs[lane][0:31].
//     Lane 0's "vector" view is just the scalar x-regfile, so a broadcast puts
//     a scalar into all lanes and vector results can be reduced back to scalar.
//
// SIMT custom instructions (custom-0 opcode 0x0B, funct7 selects the op):
//   Encoded R-type:  funct7 | rs2 | rs1 | funct3 | rd | 0x0B
//   -----------------------------------------------------------------------
//   VSETMASK  f7=0x00 f3=0 : lanemask <- rs1[7:0]          (rd ignored)
//   VBCAST    f7=0x01 f3=0 : vregs[all lanes][rd] <- rs1   (active lanes only;
//                            lane0 slot mirrors the scalar x[rd])
//   VLANEW    f7=0x02 f3=0 : vregs[rs2[2:0]][rd] <- rs1    (write ONE lane's
//                            vreg#rd, lane index = the VALUE in rs2, 0..7);
//                            lane0 -> x[rd]
//   VADD      f7=0x10 f3=0 : per-lane vregs[L][rd] <- vregs[L][rs1]+vregs[L][rs2]
//   VSUB      f7=0x11 f3=0 : per-lane  ... - ...
//   VAND      f7=0x12 f3=0 : per-lane  ... & ...
//   VOR       f7=0x13 f3=0 : per-lane  ... | ...
//   VXOR      f7=0x14 f3=0 : per-lane  ... ^ ...
//   VSLL      f7=0x15 f3=0 : per-lane  ... << ...
//   VMUL      f7=0x16 f3=0 : per-lane  low32(a*b)          (reuses lane ALU add
//                            path only for index; mul is a dedicated per-lane *)
//   VREDSUM   f7=0x20 f3=0 : x[rd] <- sum over ACTIVE lanes of vregs[L][rs1]
//   VLANERD   f7=0x21 f3=0 : x[rd] <- vregs[rs2[2:0]][rs1] (read one lane vreg)
//
// The per-lane arithmetic (VADD..VMUL) is genuinely executed in 8 parallel
// hardware lanes in the execute stage (mist_ep2_lane instances), masked by the
// active mask — this is the core identity, not an MMIO peripheral.
//
// Memory / SoC interface matches the family convention (imem + dmem + retire).
// ============================================================================
`include "three_sipp_esr_pkg.sv"

// ---------------------------------------------------------------------------
// mist_ep2_lane — ONE SIMT integer datapath lane (combinational).
// Reused N_LANES times in the execute stage. Purely combinational math so the
// FSM latches results in a single cycle; keeps the lanes truly identical.
// ---------------------------------------------------------------------------
module mist_ep2_lane
  import three_sipp_esr_pkg::*;
(
  input  logic [2:0]       vop,      // 0 add,1 sub,2 and,3 or,4 xor,5 sll,6 mul
  input  logic [XLEN-1:0]  a,
  input  logic [XLEN-1:0]  b,
  output logic [XLEN-1:0]  y
);
  logic [63:0] p;
  assign p = a * b;                  // full product; take low 32 for VMUL
  always_comb begin
    unique case (vop)
      3'd0: y = a + b;
      3'd1: y = a - b;
      3'd2: y = a & b;
      3'd3: y = a | b;
      3'd4: y = a ^ b;
      3'd5: y = a << b[4:0];
      3'd6: y = p[31:0];
      default: y = '0;
    endcase
  end
endmodule


module mist_ep2_core
  import three_sipp_esr_pkg::*;
#(
  parameter int unsigned N_LANES = 8
)(
  input  logic              clk,
  input  logic              rst,
  // instruction memory (word addressed, async read)
  output logic [XLEN-1:0]   imem_addr,
  input  logic [XLEN-1:0]   imem_rdata,
  // data memory (async read; sync write via be)
  output logic [XLEN-1:0]   dmem_addr,
  output logic              dmem_re,
  output logic              dmem_we,
  output logic [3:0]        dmem_be,
  output logic [XLEN-1:0]   dmem_wdata,
  input  logic [XLEN-1:0]   dmem_rdata,
  // retire trace (for tb visibility)
  output logic              retire_valid,
  output logic [XLEN-1:0]   retire_pc,
  output logic [XLEN-1:0]   retire_instr,
  output logic              retire_rd_we,
  output logic [4:0]        retire_rd,
  output logic [XLEN-1:0]   retire_rd_val,
  // -------------------------------------------------------------------------
  // RVFI retirement port (RISC-V Formal Interface). Single channel: mist_ep2 is a
  // multi-cycle FSM that retires exactly ONE instruction per commit(), so one
  // in-order channel is complete and correct. Every field is driven from the
  // actual committing instruction (the commit() task), latched so it presents
  // on the SAME cycle as rvfi_valid.
  // -------------------------------------------------------------------------
  output logic              rvfi_valid,
  output logic [63:0]       rvfi_order,
  output logic [31:0]       rvfi_insn,
  output logic              rvfi_trap,
  output logic              rvfi_halt,
  output logic              rvfi_intr,
  output logic [1:0]        rvfi_mode,
  output logic [1:0]        rvfi_ixl,
  output logic [4:0]        rvfi_rs1_addr,
  output logic [4:0]        rvfi_rs2_addr,
  output logic [XLEN-1:0]   rvfi_rs1_rdata,
  output logic [XLEN-1:0]   rvfi_rs2_rdata,
  output logic [4:0]        rvfi_rd_addr,
  output logic [XLEN-1:0]   rvfi_rd_wdata,
  output logic [XLEN-1:0]   rvfi_pc_rdata,
  output logic [XLEN-1:0]   rvfi_pc_wdata,
  output logic [XLEN-1:0]   rvfi_mem_addr,
  output logic [3:0]        rvfi_mem_rmask,
  output logic [3:0]        rvfi_mem_wmask,
  output logic [XLEN-1:0]   rvfi_mem_rdata,
  output logic [XLEN-1:0]   rvfi_mem_wdata
`ifdef RISCV_DEBUG
  ,
  // -------------------------------------------------------------------------
  // RISC-V External Debug (Debug Spec 0.13) — minimal-but-real Debug Module
  // hooks. ALL of this is gated behind RISCV_DEBUG so the compliance / SoC
  // build (which never defines it) is byte-for-byte unaffected. A tiny in-core
  // debug FSM overlay lets an external DM (or the debug TB directly):
  //   * halt the core at the next instruction boundary  (dbg_haltreq)
  //   * observe halt + saved PC                          (dbg_halted, dpc)
  //   * READ / WRITE any GPR x1..x31 while halted         (abstract cmd handshake)
  //   * resume from dpc                                   (dbg_resumereq)
  // -------------------------------------------------------------------------
  input  logic              dbg_haltreq,    // request entry to debug mode
  input  logic              dbg_resumereq,  // request resume (pulse)
  output logic              dbg_halted,     // core is parked in debug mode
  output logic [XLEN-1:0]   dbg_dpc,        // saved PC (debug PC)
  output logic [2:0]        dbg_cause,      // dcsr.cause (1=ebreak,3=haltreq)
  // Abstract GPR access (serviced by the core while halted). Single-beat:
  // assert dbg_ar_valid with regno (+ wdata/write); core pulses dbg_ar_done
  // for one cycle with dbg_ar_rdata valid (for reads).
  input  logic              dbg_ar_valid,   // abstract access request
  input  logic              dbg_ar_write,   // 1=write GPR, 0=read GPR
  input  logic [4:0]        dbg_ar_regno,   // GPR number (1..31; 0 = no-op)
  input  logic [XLEN-1:0]   dbg_ar_wdata,   // write data
  output logic [XLEN-1:0]   dbg_ar_rdata,   // read data (valid with dbg_ar_done)
  output logic              dbg_ar_done     // 1-cycle completion pulse
`endif
);
  // -------------------------------------------------------------------------
  // Custom SIMT opcode / funct7 map
  // -------------------------------------------------------------------------
`ifdef FORMAL_SLANG
  // yosys-slang needs these declared before their first use in the FSM.
  logic [63:0]     rvfi_order_r;      // order value presented WITH current valid
  logic [63:0]     rvfi_order_ctr;    // free-running next-order counter
  logic            rvfi_valid_r;
  logic [31:0]     rvfi_insn_r;
  logic [4:0]      rvfi_rs1a_r, rvfi_rs2a_r, rvfi_rda_r;
  logic [XLEN-1:0] rvfi_rs1v_r, rvfi_rs2v_r, rvfi_rdv_r;
  logic [XLEN-1:0] rvfi_pcr_r, rvfi_pcw_r;
  logic [XLEN-1:0] rvfi_memaddr_r, rvfi_memrd_r, rvfi_memwd_r;
  logic [3:0]      rvfi_memrmask_r, rvfi_memwmask_r;
`endif
  localparam logic [6:0] OP_CUSTOM0 = 7'b0001011;   // 0x0B
  localparam logic [6:0] F7_VSETMASK = 7'h00;
  localparam logic [6:0] F7_VBCAST   = 7'h01;
  localparam logic [6:0] F7_VLANEW   = 7'h02;
  localparam logic [6:0] F7_VADD     = 7'h10;
  localparam logic [6:0] F7_VSUB     = 7'h11;
  localparam logic [6:0] F7_VAND     = 7'h12;
  localparam logic [6:0] F7_VOR      = 7'h13;
  localparam logic [6:0] F7_VXOR     = 7'h14;
  localparam logic [6:0] F7_VSLL     = 7'h15;
  localparam logic [6:0] F7_VMUL     = 7'h16;
  localparam logic [6:0] F7_VREDSUM  = 7'h20;
  localparam logic [6:0] F7_VLANERD  = 7'h21;
  // ---- warp SHUFFLE-DOWN (GPU-class lane-shuffle primitive) -----------------
  // VSHFLDN f7=0x22 f3=0 : per-lane vregs[L][rd] <- vregs[L+delta][rs1], where
  //   delta = rv2[2:0]. Lanes whose source index (L+delta) is out of range
  //   (>7) keep reading their OWN lane (clamp), the standard CUDA __shfl_down
  //   boundary convention. Only ACTIVE lanes (lanemask[L]) commit. This is a
  //   genuine cross-lane data movement feeding the reduction tree below.
  localparam logic [6:0] F7_VSHFLDN  = 7'h22;
  // ---- SIMT branch DIVERGENCE / RECONVERGENCE (per-lane mask + mask stack) --
  localparam logic [6:0] F7_VLT      = 7'h30;  // divergent branch: new mask = (cur & (vreg[L][rs1] <s rv2)); push parent, enter THEN
  localparam logic [6:0] F7_VPUSH    = 7'h31;  // push cur mask, set lanemask <- rs1[7:0]
  localparam logic [6:0] F7_VELSE    = 7'h32;  // ELSE side: lanemask <- parent & ~cur (complement within parent)
  localparam logic [6:0] F7_VPOP     = 7'h33;  // reconverge: lanemask <- parent (pop stack)

  // -------------------------------------------------------------------------
  // Architectural state
  // -------------------------------------------------------------------------
  logic [XLEN-1:0] pc, pc_n;
  logic [7:0]      lanemask;                 // active-lane predicate (bit L), 8 lanes
  // SIMT mask stack: parent (pre-divergence) masks. Depth 4 supports nested
  // divergence. sp points at the next FREE slot; mstack[sp-1] is the top (the
  // active parent mask that VELSE complements against and VPOP restores).
  logic [7:0]      mstack [0:3];
  logic [2:0]      msp;                       // 0..4 (stack pointer / depth)
  // scalar register file (lane 0's view lives here)
  logic [XLEN-1:0] xregs [1:31];
  // vector register files for lanes 1..7 (lane 0 uses xregs). Indexed
  // [lane][vreg#]; lane 0 slot is present but unused (lane 0 -> xregs).
  logic [XLEN-1:0] vregs [1:7][0:31];

  integer gi, gj;
  initial begin
    pc = '0; lanemask = 8'h00; msp = 3'd0;
    for (gi = 0; gi < 4; gi = gi + 1) mstack[gi] = 8'h00;
    for (gi = 1; gi < 32; gi = gi + 1) xregs[gi] = '0;
    for (gi = 1; gi < 8; gi = gi + 1)
      for (gj = 0; gj < 32; gj = gj + 1) vregs[gi][gj] = '0;
  end

  // -------------------------------------------------------------------------
  // FSM
  // -------------------------------------------------------------------------
  typedef enum logic [3:0] { S_FETCH, S_EXEC, S_MDWAIT, S_MEM2,
                             S_AMO_LD, S_AMO_ST, S_FETCH2, S_DEBUG } state_e;
  state_e state;

`ifdef RISCV_DEBUG
  // ---- Debug-mode overlay state (only present when RISCV_DEBUG defined) -----
  logic            dbg_mode;      // 1 = parked in debug mode (halted)
  logic [XLEN-1:0] dpc_r;         // saved PC captured on halt entry
  logic [2:0]      dcsr_cause_r;  // 1=ebreak, 3=haltreq
  logic            dbg_ar_done_r;
  logic [XLEN-1:0] dbg_ar_rdata_r;
  assign dbg_halted   = dbg_mode;
  assign dbg_dpc      = dpc_r;
  assign dbg_cause    = dcsr_cause_r;
  assign dbg_ar_done  = dbg_ar_done_r;
  assign dbg_ar_rdata = dbg_ar_rdata_r;
  // ebreak: SYSTEM opcode with funct12 = 0x001 (ir[31:20]==1), rd=rs1=0.
  wire dbg_is_ebreak = (opcode == OP_SYSTEM) && (ir[31:20] == 12'h001);
`endif

  // latched instruction for the EXEC pass
  logic [31:0]     ir;
  logic [XLEN-1:0] pc_q;
  // ---- RV32C fetch support -----------------------------------------------
  // instr_len = 2 for a compressed instruction, 4 for a full one. PC advances
  // by instr_len (not a hard-wired 4) so 16-bit and 32-bit instructions and
  // 2-byte-boundary alignment all work. lo16 buffers the low halfword of a
  // 32-bit instruction that STRADDLES two fetch words (pc[1]==1).
  logic [2:0]      instr_len;
  logic [15:0]     lo16;

  // Decompress the halfword at the current PC. The fetch mux picks the correct
  // 16 bits from the async imem word: low half when pc[1]==0, high half else.
  wire [15:0] fetch_h  = pc[1] ? imem_rdata[31:16] : imem_rdata[15:0];
  wire        c_is_comp;         // this halfword is a 16-bit compressed instr
  wire [31:0] c_instr32;         // expanded 32-bit form
  wire        c_illegal;
  three_sipp_esr_rvc u_rvc (
    .instr16(fetch_h), .instr32(c_instr32),
    .is_compressed(c_is_comp), .decomp_illegal(c_illegal)
  );

  // decode fields (from latched ir)
  wire [6:0] opcode = ir[6:0];
  wire [4:0] rd     = ir[11:7];
  wire [2:0] funct3 = ir[14:12];
  wire [4:0] rs1    = ir[19:15];
  wire [4:0] rs2    = ir[24:20];
  wire [6:0] funct7 = ir[31:25];

  // immediates (shared leaf cell)
  wire [XLEN-1:0] imm_i, imm_s, imm_b, imm_u, imm_j;
  three_sipp_esr_immgen u_imm (
    .instr(ir), .imm_i(imm_i), .imm_s(imm_s),
    .imm_b(imm_b), .imm_u(imm_u), .imm_j(imm_j)
  );

  // scalar register reads (async)
  wire [XLEN-1:0] rv1 = (rs1 == 5'd0) ? '0 : xregs[rs1];
  wire [XLEN-1:0] rv2 = (rs2 == 5'd0) ? '0 : xregs[rs2];

  // -------------------------------------------------------------------------
  // Scalar ALU (reuse shared three_sipp_esr_alu leaf cell)
  // -------------------------------------------------------------------------
  alu_op_e        alu_op;
  logic [XLEN-1:0] alu_a, alu_b, alu_y;
  three_sipp_esr_alu u_alu (.op(alu_op), .a(alu_a), .b(alu_b), .y(alu_y));

  // scalar ALU op decode for OP / OP-IMM
  always_comb begin
    unique case (funct3)
      3'b000: begin if (opcode == OP_OP && funct7[5]) alu_op = ALU_SUB; else alu_op = ALU_ADD; end
      3'b001: alu_op = ALU_SLL;
      3'b010: alu_op = ALU_SLT;
      3'b011: alu_op = ALU_SLTU;
      3'b100: alu_op = ALU_XOR;
      3'b101: begin if (funct7[5]) alu_op = ALU_SRA; else alu_op = ALU_SRL; end
      3'b110: alu_op = ALU_OR;
      3'b111: alu_op = ALU_AND;
      default: alu_op = ALU_ADD;
    endcase
    // operands
    if (opcode == OP_OPIMM) begin
      alu_a = rv1; alu_b = imm_i;
    end else begin
      alu_a = rv1; alu_b = rv2;
    end
  end

  // -------------------------------------------------------------------------
  // Branch compare
  // -------------------------------------------------------------------------
  logic branch_taken;
  always_comb begin
    unique case (funct3)
      3'b000: branch_taken = (rv1 == rv2);                       // BEQ
      3'b001: branch_taken = (rv1 != rv2);                       // BNE
      3'b100: branch_taken = ($signed(rv1) <  $signed(rv2));     // BLT
      3'b101: branch_taken = ($signed(rv1) >= $signed(rv2));     // BGE
      3'b110: branch_taken = (rv1 <  rv2);                       // BLTU
      3'b111: branch_taken = (rv1 >= rv2);                       // BGEU
      default: branch_taken = 1'b0;
    endcase
  end

  // -------------------------------------------------------------------------
  // Muldiv unit (shared leaf cell) — multi-cycle
  // -------------------------------------------------------------------------
  logic            md_start;
  md_op_e          md_op;
  logic            md_busy, md_done;
  logic [XLEN-1:0] md_result;
  three_sipp_esr_muldiv u_md (
    .clk(clk), .rst(rst), .start(md_start), .op(md_op),
    .a(rv1), .b(rv2), .busy(md_busy), .done(md_done), .result(md_result)
  );
  assign md_op = md_op_e'(funct3);
  wire is_muldiv = (opcode == OP_OP) && (funct7 == 7'b0000001);

  // -------------------------------------------------------------------------
  // SIMT execute stage: N_LANES identical lanes.
  // Lane L reads two vreg operands (rs1, rs2) from ITS OWN vreg file and
  // performs the decoded vop. Lane 0 uses the scalar xregs as its vreg file.
  // -------------------------------------------------------------------------
  wire [2:0] vop =
      (funct7 == F7_VSUB) ? 3'd1 :
      (funct7 == F7_VAND) ? 3'd2 :
      (funct7 == F7_VOR ) ? 3'd3 :
      (funct7 == F7_VXOR) ? 3'd4 :
      (funct7 == F7_VSLL) ? 3'd5 :
      (funct7 == F7_VMUL) ? 3'd6 : 3'd0;   // default add

  // per-lane rs1 / rs2 operand view. Lane 0 reads the scalar xregs; lanes 1..7
  // read their private vreg file. lane_rs1[L]/lane_rs2[L] centralise this so the
  // reduction tree, shuffle, and compare all share one indexing convention.
  wire [XLEN-1:0] lane_rs1 [0:7];
  wire [XLEN-1:0] lane_rs2 [0:7];
  assign lane_rs1[0] = (rs1==5'd0)?'0:xregs[rs1];
  assign lane_rs2[0] = (rs2==5'd0)?'0:xregs[rs2];
  genvar gl;
  generate
    for (gl = 1; gl < 8; gl = gl + 1) begin : g_lanerd
      assign lane_rs1[gl] = vregs[gl][rs1];
      assign lane_rs2[gl] = vregs[gl][rs2];
    end
  endgenerate

  // ---- warp SHUFFLE-DOWN source select --------------------------------------
  // For VSHFLDN, lane L wants vregs[L+delta][rs1]; clamp to L when L+delta>7.
  wire [2:0] shfl_delta = rv2[2:0];
  wire [XLEN-1:0] shfl_src [0:7];
  generate
    for (gl = 0; gl < 8; gl = gl + 1) begin : g_shfl
      // source lane index, saturated at 7 (CUDA __shfl_down clamp semantics)
      wire [3:0] src_idx4 = gl[3:0] + {1'b0, shfl_delta};
      wire [2:0] src_idx  = (src_idx4 > 4'd7) ? gl[2:0] : src_idx4[2:0];
      assign shfl_src[gl] = lane_rs1[src_idx];
    end
  endgenerate

  // Each of the 8 physical lanes runs the SAME decoded vop on ITS OWN operands.
  wire [XLEN-1:0] ly [0:7];
  generate
    for (gl = 0; gl < 8; gl = gl + 1) begin : g_lane
      mist_ep2_lane u_lane (.vop(vop), .a(lane_rs1[gl]), .b(lane_rs2[gl]), .y(ly[gl]));
    end
  endgenerate
  // convenience aliases for the scalar (lane 0) writeback path
  wire [XLEN-1:0] ly0 = ly[0];

  // cross-lane reduce-add of vregs[L][rs1] over ACTIVE lanes (for VREDSUM).
  // This is the warp-wide REDUCTION TREE: a balanced adder over all 8 lanes,
  // each lane's contribution gated by its active-mask bit.
  wire [XLEN-1:0] red_s0 = (lanemask[0] ? lane_rs1[0] : 32'h0)
                         + (lanemask[1] ? lane_rs1[1] : 32'h0);
  wire [XLEN-1:0] red_s1 = (lanemask[2] ? lane_rs1[2] : 32'h0)
                         + (lanemask[3] ? lane_rs1[3] : 32'h0);
  wire [XLEN-1:0] red_s2 = (lanemask[4] ? lane_rs1[4] : 32'h0)
                         + (lanemask[5] ? lane_rs1[5] : 32'h0);
  wire [XLEN-1:0] red_s3 = (lanemask[6] ? lane_rs1[6] : 32'h0)
                         + (lanemask[7] ? lane_rs1[7] : 32'h0);
  wire [XLEN-1:0] red_sum = (red_s0 + red_s1) + (red_s2 + red_s3);

  // ---- SIMT per-lane compare for divergence (VLT) --------------------------
  // Each lane compares ITS OWN vregs[L][rs1] (signed) against the broadcast
  // scalar threshold rv2. The THEN-mask keeps lanes that are BOTH currently
  // active AND below threshold; those lanes take path A. The parent (current)
  // mask is saved so VELSE can activate the complementary lanes (path B) and
  // VPOP can reconverge.  This is genuine data-dependent SIMT divergence.
  wire [7:0] lt_mask;
  generate
    for (gl = 0; gl < 8; gl = gl + 1) begin : g_lt
      assign lt_mask[gl] = ($signed(lane_rs1[gl]) < $signed(rv2));
    end
  endgenerate
  wire [7:0] then_mask = lanemask & lt_mask;   // path A: active AND below threshold

  // one-lane read (VLANERD): pick vregs[rv2[2:0]][rs1]. The lane index is the
  // VALUE in rs2 (rv2), not the register number. 3 bits now selects 8 lanes.
  wire [2:0] lane_sel = rv2[2:0];
  wire [XLEN-1:0] lane_rd_val = lane_rs1[lane_sel];

  // -------------------------------------------------------------------------
  // Memory address + width, and HARDWARE MISALIGNED 2-beat data access.
  //
  // A misaligned data access crosses a word boundary (word at off!=0, or half
  // at off==3). We read/write TWO words over TWO cycles: beat0 at the aligned
  // base word, beat1 (S_MEM2) at base+4. Loads assemble {word1,word0} >> off*8
  // then width-extract; stores place the value in an 8-byte window split into a
  // low-word beat (be_win[3:0]) and a high-word beat (be_win[7:4]). This is the
  // family 2-beat recipe (see three_sipp_esr_core.sv MEM stage).
  // -------------------------------------------------------------------------
  wire is_load  = (opcode == OP_LOAD);
  wire is_store = (opcode == OP_STORE);
  wire [XLEN-1:0] mem_addr_calc = rv1 + imm_i;              // load  base = rs1+immI
  wire [XLEN-1:0] store_addr    = rv1 + imm_s;              // store base = rs1+immS
  wire [XLEN-1:0] eff_addr = is_store ? store_addr : mem_addr_calc;
  wire [1:0]      byte_off = eff_addr[1:0];
  // mem width: 0=byte, 1=half, 2=word  (funct3[1:0])
  wire [1:0]      mem_w = funct3[1:0];
  wire            mem_unsigned = funct3[2];

  // -------------------------------------------------------------------------
  // RV32 'A' extension — LR.W / SC.W / AMO<op>.W  (opcode 0101111, funct3=010).
  // Read-modify-write recipe (proven family recipe, cf. mist_esr_core.sv):
  //   * AMO<op>: S_AMO_LD reads M[rs1] into amo_t; S_AMO_ST writes op(amo_t,rs2);
  //     rd receives the ORIGINAL word amo_t.
  //   * LR.W: S_AMO_LD reads M[rs1] into rd and SETS the reservation (addr+valid).
  //   * SC.W: succeeds only if the reservation is still valid & matches the word
  //     address — then S_AMO_ST stores rs2 and rd<-0; else rd<-1 and no store.
  // The full word at rs1 is always aligned; funct5 = instr[31:27] picks the op.
  // -------------------------------------------------------------------------
  localparam logic [6:0] OP_AMO = 7'b0101111;
  wire        is_amo    = (opcode == OP_AMO) && (funct3 == 3'b010);
  wire [4:0]  amo_f5    = ir[31:27];
  wire        is_lr     = is_amo && (amo_f5 == 5'b00010);   // LR.W (rs2 must be 0)
  wire        is_sc     = is_amo && (amo_f5 == 5'b00011);   // SC.W
  wire        is_amo_rmw= is_amo && !is_lr && !is_sc;        // AMO<op>.W
  // recognised AMO funct5 set (anything else is not a valid A op here)
  wire        amo_valid = is_amo &&
      ((amo_f5==5'b00010 && rs2==5'd0) ||                    // LR.W
       (amo_f5==5'b00011) || (amo_f5==5'b00001) ||           // SC / SWAP
       (amo_f5==5'b00000) || (amo_f5==5'b00100) ||           // ADD / XOR
       (amo_f5==5'b01100) || (amo_f5==5'b01000) ||           // AND / OR
       (amo_f5==5'b10000) || (amo_f5==5'b10100) ||           // MIN / MAX
       (amo_f5==5'b11000) || (amo_f5==5'b11100));            // MINU / MAXU

  // single-hart reservation set (valid + word address).
  logic            resv_valid;
  logic [XLEN-1:0] resv_addr;
  wire [XLEN-1:0]  amo_word_addr = {rv1[XLEN-1:2], 2'b00};   // AMO address = rs1
  wire             sc_ok = resv_valid && (resv_addr == amo_word_addr);

  // captured original memory word (= rd for AMO<op>) and the value to store back.
  logic [XLEN-1:0] amo_t;
  logic [XLEN-1:0] amo_res;
  always_comb begin
    unique case (amo_f5)
      5'b00001: amo_res = rv2;                                          // SWAP
      5'b00000: amo_res = amo_t + rv2;                                  // ADD
      5'b00100: amo_res = amo_t ^ rv2;                                  // XOR
      5'b01100: amo_res = amo_t & rv2;                                  // AND
      5'b01000: amo_res = amo_t | rv2;                                  // OR
      5'b10000: amo_res = ($signed(amo_t) < $signed(rv2)) ? amo_t : rv2;// MIN
      5'b10100: amo_res = ($signed(amo_t) > $signed(rv2)) ? amo_t : rv2;// MAX
      5'b11000: amo_res = (amo_t < rv2) ? amo_t : rv2;                  // MINU
      5'b11100: amo_res = (amo_t > rv2) ? amo_t : rv2;                  // MAXU
      default:  amo_res = rv2;
    endcase
  end

  // 2nd-beat control: registered flag set after beat0 of a misaligned access
  logic            beat2;         // this cycle drives the 2nd (high) beat
  logic [31:0]     ld_w0;         // captured first word of a misaligned load

  // does THIS access cross a word boundary?
  wire mem_mis = (is_load || is_store) &&
                 ((mem_w == 2'd2 && byte_off != 2'b00) ||   // word at off 1/2/3
                  (mem_w == 2'd1 && byte_off == 2'b11));     // half at off 3

  // ---- store data placed in an 8-byte window at the byte offset ------------
  wire [31:0] st_raw = (mem_w == 2'd0) ? {24'b0, rv2[7:0]}  :
                       (mem_w == 2'd1) ? {16'b0, rv2[15:0]} :
                                         rv2;
  wire [63:0] st_win = {32'b0, st_raw} << {byte_off, 3'b000};
  wire [7:0]  be_win = (((mem_w == 2'd0) ? 8'h01 :
                         (mem_w == 2'd1) ? 8'h03 : 8'h0F)) << byte_off;

  // ---- load assembly: {word1,word0} >> off*8, then width-extract -----------
  wire [63:0] ld_comb = beat2 ? {dmem_rdata, ld_w0} : {32'b0, dmem_rdata};
  wire [63:0] ld_sh   = ld_comb >> {byte_off, 3'b000};
  wire [7:0]  lb_byte = ld_sh[7:0];
  wire [15:0] lh_half = ld_sh[15:0];
  logic [XLEN-1:0] load_result;
  always_comb begin
    unique case (mem_w)
      2'd0: load_result = mem_unsigned ? {24'b0, lb_byte} : {{24{lb_byte[7]}}, lb_byte};
      2'd1: load_result = mem_unsigned ? {16'b0, lh_half} : {{16{lh_half[15]}}, lh_half};
      default: load_result = ld_sh[31:0];
    endcase
  end

  // -------------------------------------------------------------------------
  // Memory interface drive.  During S_MEM2 (beat2) we target base+4 and drive
  // the high half of the window; on beat0 we target the aligned base word and
  // the low half.  The SoC ignores dmem_addr[1:0] (word-indexed + byte-enables).
  // -------------------------------------------------------------------------
  wire mem_active = (state == S_EXEC) || (state == S_MEM2);
  wire amo_ld_st  = (state == S_AMO_LD) || (state == S_AMO_ST);
  // SC.W stores rs2; AMO<op> stores the computed result; both are aligned words.
  wire [31:0] amo_store_data = is_sc ? rv2 : amo_res;
  // In S_FETCH2 we need the SECOND word (the one after the word holding pc's low
  // halfword) to complete a straddling 32-bit instruction. imem is word-indexed
  // (low 2 bits ignored), so target the aligned next word.
  assign imem_addr  = (state == S_FETCH2) ? ({pc[XLEN-1:2], 2'b00} + 32'd4) : pc;
  assign dmem_addr  = amo_ld_st ? amo_word_addr
                    : {eff_addr[XLEN-1:2], 2'b00} + (beat2 ? 32'd4 : 32'd0);
  assign dmem_re    = (mem_active && is_load) || (state == S_AMO_LD);
  assign dmem_we    = (mem_active && is_store) || (state == S_AMO_ST);
  assign dmem_be    = amo_ld_st ? 4'b1111
                    : (beat2 ? be_win[7:4] : be_win[3:0]);
  assign dmem_wdata = amo_ld_st ? amo_store_data
                    : (beat2 ? st_win[63:32] : st_win[31:0]);

  // -------------------------------------------------------------------------
  // Writeback value + destination selection (scalar path)
  // -------------------------------------------------------------------------
  logic            wb_we;      // scalar x[rd] write enable
  logic [XLEN-1:0] wb_val;
  always_comb begin
    wb_we  = 1'b0;
    wb_val = '0;
    pc_n   = pc_q + {29'b0, instr_len};   // +2 (compressed) or +4 (full)
    unique case (opcode)
      OP_LUI:    begin wb_we = 1'b1; wb_val = imm_u; end
      OP_AUIPC:  begin wb_we = 1'b1; wb_val = pc_q + imm_u; end
      OP_JAL:    begin wb_we = 1'b1; wb_val = pc_q + {29'b0, instr_len};
                       pc_n = pc_q + imm_j; end
      OP_JALR:   begin wb_we = 1'b1; wb_val = pc_q + {29'b0, instr_len};
                       pc_n = (rv1 + imm_i) & ~32'h1; end
      OP_BRANCH: begin if (branch_taken) pc_n = pc_q + imm_b; end
      OP_OPIMM:  begin wb_we = 1'b1; wb_val = alu_y; end
      OP_OP:     begin wb_we = 1'b1;
                       wb_val = is_muldiv ? md_result : alu_y; end
      OP_LOAD:   begin wb_we = 1'b1; wb_val = load_result; end
      OP_STORE:  ;
      OP_AMO: begin
        // LR/SC/AMO<op> all write rd. Value depends on the beat we commit in:
        //   LR.W   (commits in S_AMO_LD): rd <- loaded word (dmem_rdata)
        //   AMO<op>(commits in S_AMO_ST): rd <- ORIGINAL word amo_t
        //   SC.W success (S_AMO_ST)      : rd <- 0
        //   SC.W fail   (commits S_EXEC) : rd <- 1
        if (amo_valid) begin
          wb_we = 1'b1;
          if      (is_lr) wb_val = dmem_rdata;                  // LR.W
          else if (is_sc) wb_val = (state == S_AMO_ST) ? 32'd0 : 32'd1;
          else            wb_val = amo_t;                       // AMO<op>
        end
      end
      OP_CUSTOM0: begin
        // scalar-writing custom ops
        unique case (funct7)
          F7_VREDSUM: begin wb_we = 1'b1; wb_val = red_sum; end
          F7_VLANERD: begin wb_we = 1'b1; wb_val = lane_rd_val; end
          F7_VLT:     begin wb_we = 1'b1; wb_val = {24'b0, then_mask}; end
          // lane 0's "vector" view IS the scalar x-regfile, so a broadcast may
          // only land in x[rd] when lane 0 is ACTIVE — same predication as the
          // per-lane writes below and as lanes 1..7 get in commit().
          F7_VBCAST:  begin
            if (lanemask[0]) begin wb_we = 1'b1; wb_val = rv1; end
          end
          F7_VLANEW:  begin // lane0 slot -> x[rd] when target lane==0
            if (rv2[2:0] == 3'd0) begin wb_we = 1'b1; wb_val = rv1; end
          end
          F7_VSHFLDN: begin
            // lane 0 result: shuffled-in value from lane (0+delta) IF lane0 active
            if (lanemask[0]) begin wb_we = 1'b1; wb_val = shfl_src[0]; end
          end
          F7_VADD, F7_VSUB, F7_VAND, F7_VOR, F7_VXOR, F7_VSLL, F7_VMUL: begin
            // lane 0 result writes scalar x[rd] IF lane 0 active
            if (lanemask[0]) begin wb_we = 1'b1; wb_val = ly0; end
          end
          default: ; // VSETMASK: no scalar write
        endcase
      end
      OP_FENCE:  ;
      OP_SYSTEM: ;   // treat as nop (no CSR/ecall in smoke)
      default:   ;
    endcase
  end

  // -------------------------------------------------------------------------
  // Sequential control
  // -------------------------------------------------------------------------
  logic            do_wb;     // pulse: committing a scalar write this cycle
  logic [4:0]      wb_rd;
  logic [XLEN-1:0] wb_data;

  always_ff @(posedge clk) begin
    md_start     <= 1'b0;
    retire_valid <= 1'b0;
    retire_rd_we <= 1'b0;
    do_wb        <= 1'b0;
    rvfi_valid_r <= 1'b0;              // RVFI: deassert unless commit() fires
`ifdef RISCV_DEBUG
    dbg_ar_done_r <= 1'b0;             // abstract-access done is a 1-cycle pulse
`endif
    if (rst) begin
      state    <= S_FETCH;
      pc       <= '0;
      beat2    <= 1'b0;
      ld_w0    <= 32'b0;
      // SIMT predication state: msp alone is not enough — a stale lanemask
      // would survive reset and predicate the first instructions of the next
      // run (the `initial` value above does not exist in synthesised flops).
      lanemask <= 8'h00;
      msp      <= 3'd0;
      resv_valid <= 1'b0;
      resv_addr  <= '0;
      amo_t      <= '0;
      instr_len  <= 3'd4;
      lo16       <= 16'h0;
      rvfi_order_ctr <= 64'd0;         // RVFI: reset retire counter
`ifdef RISCV_DEBUG
      dbg_mode      <= 1'b0;
      dpc_r         <= '0;
      dcsr_cause_r  <= 3'd0;
      dbg_ar_rdata_r<= '0;
`endif
    end else begin
      unique case (state)
        // -----------------------------------------------------------------
        S_FETCH: begin
          pc_q <= pc;
`ifdef RISCV_DEBUG
          // Halt at the instruction boundary: if a debug halt is requested and
          // we are not already in debug mode, save the (not-yet-executed) PC to
          // dpc, record cause=3 (haltreq), and park in S_DEBUG WITHOUT retiring
          // this instruction. Resume re-fetches from dpc == this PC.
          if (dbg_haltreq && !dbg_mode) begin
            dbg_mode     <= 1'b1;
            dpc_r        <= pc;
            dcsr_cause_r <= 3'd3;         // haltreq
            state        <= S_DEBUG;
          end else
`endif
          if (c_is_comp) begin
            // 16-bit compressed: expand now (illegal -> 0, decodes as illegal).
            ir        <= c_illegal ? 32'h0000_0000 : c_instr32;
            instr_len <= 3'd2;
            state     <= S_EXEC;
          end else if (!pc[1]) begin
            // aligned 32-bit instruction: the whole word is this instruction.
            ir        <= imem_rdata;
            instr_len <= 3'd4;
            state     <= S_EXEC;
          end else begin
            // straddling 32-bit instruction: low half is imem_rdata[31:16];
            // grab the next word for the high half in S_FETCH2.
            lo16  <= imem_rdata[31:16];
            state <= S_FETCH2;
          end
        end
        // second fetch beat: high half of a straddling 32-bit instruction.
        S_FETCH2: begin
          ir        <= {imem_rdata[15:0], lo16};
          instr_len <= 3'd4;
          state     <= S_EXEC;
        end
        // -----------------------------------------------------------------
        S_EXEC: begin
`ifdef RISCV_DEBUG
          if (dbg_is_ebreak && !dbg_mode) begin
            // EBREAK while debug enabled -> enter debug mode. Save the EBREAK's
            // own PC (pc_q) to dpc, cause=1 (ebreak). Do NOT commit/advance PC.
            dbg_mode     <= 1'b1;
            dpc_r        <= pc_q;
            dcsr_cause_r <= 3'd1;         // ebreak
            state        <= S_DEBUG;
          end else
`endif
          if (is_amo && amo_valid) begin
            // 'A' atomics. A memory-accessing AMO (LR / AMO<op> / SC-success)
            // runs its read-modify-write beats. An SC that FAILS its reservation
            // commits right here (rd<-1, no store) and clears any reservation.
            if (is_sc && !sc_ok) begin
              resv_valid <= 1'b0;
              commit();
              state <= S_FETCH;
            end else begin
              state <= S_AMO_LD;
            end
          end else if (is_muldiv) begin
            md_start <= 1'b1;
            state    <= S_MDWAIT;
          end else if (mem_mis) begin
            // MISALIGNED access: this cycle was beat0 (aligned base word).
            // Capture word0 for loads, then take a 2nd beat at base+4.
            ld_w0 <= dmem_rdata;     // low word (used by load assembly)
            beat2 <= 1'b1;
            state <= S_MEM2;
          end else begin
            // aligned / non-memory: commit this instruction
            commit();
            state <= S_FETCH;
          end
        end
        // -----------------------------------------------------------------
        // 2nd beat of a misaligned load/store: base+4 is driven this cycle
        // (beat2=1). dmem_rdata now holds the high word; assemble & commit.
        S_MEM2: begin
          commit();
          beat2 <= 1'b0;
          state <= S_FETCH;
        end
        // -----------------------------------------------------------------
        // AMO read beat: capture M[rs1] into amo_t. LR.W is load-only — it
        // commits here (rd<-loaded word) and SETS the reservation. AMO<op>
        // and SC-success proceed to the write-back beat.
        S_AMO_LD: begin
          amo_t <= dmem_rdata;                 // original word (used by AMO<op>)
          if (is_lr) begin
            resv_valid <= 1'b1;
            resv_addr  <= amo_word_addr;
            commit();                          // rd <- dmem_rdata (wb path)
            state <= S_FETCH;
          end else begin
            state <= S_AMO_ST;                 // AMO<op> / SC-success write beat
          end
        end
        // AMO write-back beat: store op-result (AMO<op>) or rs2 (SC). Any
        // successful SC / AMO clears the reservation. Commits (rd path).
        S_AMO_ST: begin
          resv_valid <= 1'b0;
          commit();
          state <= S_FETCH;
        end
        // -----------------------------------------------------------------
        S_MDWAIT: begin
          if (md_done) begin
            commit();
            state <= S_FETCH;
          end
        end
`ifdef RISCV_DEBUG
        // -----------------------------------------------------------------
        // S_DEBUG: parked in debug mode. The core retires nothing here. It
        // services abstract GPR accesses (read/write x1..x31 directly against
        // the scalar regfile) and waits for a resume request.
        //   * READ : dbg_ar_rdata_r <- xregs[regno]; pulse dbg_ar_done.
        //   * WRITE: xregs[regno]   <- dbg_ar_wdata; pulse dbg_ar_done.
        //   * RESUME: restore pc <- dpc and re-enter S_FETCH (leave debug mode).
        // Abstract access has priority; a resume only fires when no access is
        // in flight this cycle, so a debug-written value is guaranteed in place
        // before execution continues.
        S_DEBUG: begin
          if (dbg_ar_valid) begin
            if (dbg_ar_write) begin
              if (dbg_ar_regno != 5'd0) xregs[dbg_ar_regno] <= dbg_ar_wdata;
              dbg_ar_rdata_r <= dbg_ar_wdata;
            end else begin
              dbg_ar_rdata_r <= (dbg_ar_regno == 5'd0) ? '0 : xregs[dbg_ar_regno];
            end
            dbg_ar_done_r <= 1'b1;         // 1-cycle completion pulse
          end else if (dbg_resumereq) begin
            dbg_mode <= 1'b0;
            pc       <= dpc_r;             // resume from saved PC
            state    <= S_FETCH;
          end
        end
`endif
        default: state <= S_FETCH;
      endcase
    end
  end

  // =========================================================================
  // RVFI retirement port.  All fields are latched inside commit() so they
  // present on the same cycle as rvfi_valid (== retire_valid).  Single
  // in-order channel: mist_ep2 retires exactly one instruction per commit().
  // =========================================================================
`ifndef FORMAL_SLANG
  logic [63:0]     rvfi_order_r;      // order value presented WITH current valid
  logic [63:0]     rvfi_order_ctr;    // free-running next-order counter
  logic            rvfi_valid_r;
  logic [31:0]     rvfi_insn_r;
  logic [4:0]      rvfi_rs1a_r, rvfi_rs2a_r, rvfi_rda_r;
  logic [XLEN-1:0] rvfi_rs1v_r, rvfi_rs2v_r, rvfi_rdv_r;
  logic [XLEN-1:0] rvfi_pcr_r, rvfi_pcw_r;
  logic [XLEN-1:0] rvfi_memaddr_r, rvfi_memrd_r, rvfi_memwd_r;
  logic [3:0]      rvfi_memrmask_r, rvfi_memwmask_r;
`endif

  // Combinational mem masks at commit time.  For a misaligned 2-beat access we
  // report the aligned base word + beat0 (low-word) mask.  Loads and stores use
  // the SAME byte-enable window, so both masks are just be_win[3:0]: the bytes
  // of the base word this access really touches, starting at byte_off.  (The
  // earlier load expression assumed every access started at byte 0 of the word
  // and reported bytes 0..1 for a halfword at offset 1, and all four bytes for
  // a word at offset 1..3.)
  wire [3:0] rvfi_rmask_c = be_win[3:0];
  // low-word write mask (beat0) from the byte-enable window
  wire [3:0] rvfi_wmask_c = be_win[3:0];

  assign rvfi_valid     = rvfi_valid_r;
  assign rvfi_order     = rvfi_order_r;
  assign rvfi_insn      = rvfi_insn_r;
  assign rvfi_trap      = 1'b0;        // mist_ep2 smoke never traps (no exceptions)
  assign rvfi_halt      = 1'b0;
  assign rvfi_intr      = 1'b0;        // no interrupts in this core
  assign rvfi_mode      = 2'b11;       // M-mode
  assign rvfi_ixl       = 2'b01;       // XLEN=32
  assign rvfi_rs1_addr  = rvfi_rs1a_r;
  assign rvfi_rs2_addr  = rvfi_rs2a_r;
  assign rvfi_rs1_rdata = rvfi_rs1v_r;
  assign rvfi_rs2_rdata = rvfi_rs2v_r;
  assign rvfi_rd_addr   = rvfi_rda_r;
  assign rvfi_rd_wdata  = rvfi_rdv_r;
  assign rvfi_pc_rdata  = rvfi_pcr_r;
  assign rvfi_pc_wdata  = rvfi_pcw_r;
  assign rvfi_mem_addr  = rvfi_memaddr_r;
  assign rvfi_mem_rmask = rvfi_memrmask_r;
  assign rvfi_mem_wmask = rvfi_memwmask_r;
  assign rvfi_mem_rdata = rvfi_memrd_r;
  assign rvfi_mem_wdata = rvfi_memwd_r;

  // NOTE: rvfi_valid_r is deasserted-by-default and rvfi_order_ctr is reset in
  // the MAIN sequential always_ff block below (single driver), alongside the
  // existing retire_valid default. commit() (called from that block) reasserts
  // rvfi_valid_r and latches every field.

  // -------------------------------------------------------------------------
  // commit(): perform PC update, scalar writeback, and per-lane vector writes.
  // A task so both the single-cycle and post-muldiv paths share one body.
  // -------------------------------------------------------------------------
  task automatic commit;
    integer li;
    begin
      pc <= pc_n;

      // scalar writeback
      if (wb_we && (rd != 5'd0)) begin
        xregs[rd] <= wb_val;
      end

      // ---- SIMT per-lane vector writes -------------------------------
      if (opcode == OP_CUSTOM0) begin
        unique case (funct7)
          F7_VSETMASK: lanemask <= rv1[7:0];

          // ---- SIMT divergence / reconvergence -------------------------
          // VLT: push the current (parent) mask, then enter the THEN side by
          // narrowing the active mask to lanes that are active AND below the
          // threshold. If the stack is full we saturate (do not push) — the
          // smoke never nests deeper than the depth-4 stack.
          F7_VLT: begin
            if (msp < 3'd4) begin
              mstack[msp] <= lanemask;
              msp         <= msp + 3'd1;
            end
            lanemask <= then_mask;
          end

          // VPUSH: generic push — save current mask, load rs1[7:0].
          F7_VPUSH: begin
            if (msp < 3'd4) begin
              mstack[msp] <= lanemask;
              msp         <= msp + 3'd1;
            end
            lanemask <= rv1[7:0];
          end

          // VELSE: switch to the ELSE side. The parent mask is the top of the
          // stack; the lanes still to do are (parent & ~current-active).
          F7_VELSE: begin
            if (msp != 3'd0)
              lanemask <= mstack[msp-3'd1] & ~lanemask;
          end

          // VPOP: reconverge — restore the parent mask and pop the stack.
          F7_VPOP: begin
            if (msp != 3'd0) begin
              lanemask <= mstack[msp-3'd1];
              msp      <= msp - 3'd1;
            end
          end

          F7_VBCAST: begin
            // broadcast scalar rv1 into vregs[L][rd] for ACTIVE lanes 1..7
            for (li = 1; li < 8; li = li + 1)
              if (lanemask[li]) vregs[li][rd] <= rv1;
          end

          F7_VLANEW: begin
            // write ONE lane's vreg#rd with scalar rv1 (index rv2[2:0]).
            // lane 0 handled by the scalar wb path above.
            for (li = 1; li < 8; li = li + 1)
              if (rv2[2:0] == li[2:0]) vregs[li][rd] <= rv1;
          end

          F7_VADD, F7_VSUB, F7_VAND, F7_VOR, F7_VXOR, F7_VSLL, F7_VMUL: begin
            // each ACTIVE lane commits its own ALU result to vregs[L][rd]
            for (li = 1; li < 8; li = li + 1)
              if (lanemask[li]) vregs[li][rd] <= ly[li];
            // lane 0 -> scalar x[rd] handled by wb_we path above
          end

          F7_VSHFLDN: begin
            // warp shuffle-down: each ACTIVE lane L writes vregs[L+delta][rs1]
            // (clamped at lane 7). Cross-lane data movement in one instruction.
            for (li = 1; li < 8; li = li + 1)
              if (lanemask[li]) vregs[li][rd] <= shfl_src[li];
            // lane 0 -> scalar x[rd] handled by wb_we path above
          end

          default: ; // VREDSUM / VLANERD: scalar-only, done via wb path
        endcase
      end

      // retire trace
      retire_valid <= 1'b1;
      retire_pc    <= pc_q;
      retire_instr <= ir;
      retire_rd_we <= wb_we && (rd != 5'd0);
      retire_rd    <= rd;
      retire_rd_val<= wb_val;

      // ---- RVFI retirement channel (one in-order retire per commit) --------
      rvfi_valid_r  <= 1'b1;
      rvfi_order_r  <= rvfi_order_ctr;
      rvfi_order_ctr<= rvfi_order_ctr + 64'd1;
      rvfi_insn_r   <= ir;
      // rs1/rs2 architectural addresses + read values that drove this instr.
      rvfi_rs1a_r   <= rs1;
      rvfi_rs2a_r   <= rs2;
      rvfi_rs1v_r   <= rv1;
      rvfi_rs2v_r   <= rv2;
      // rd: report x0/no-write as addr 0 wdata 0 (RVFI x0 invariant).
      rvfi_rda_r    <= (wb_we && (rd != 5'd0)) ? rd     : 5'd0;
      rvfi_rdv_r    <= (wb_we && (rd != 5'd0)) ? wb_val : 32'd0;
      // pc: this instr's fetch PC and the next PC it computed.
      rvfi_pcr_r    <= pc_q;
      rvfi_pcw_r    <= pc_n;
      // memory: aligned base word address + beat0 masks/data. For a misaligned
      // 2-beat load the low word is ld_w0 (captured beat0); else dmem_rdata.
      rvfi_memaddr_r  <= {eff_addr[XLEN-1:2], 2'b00};
      rvfi_memrmask_r <= is_load  ? rvfi_rmask_c : 4'd0;
      rvfi_memwmask_r <= is_store ? rvfi_wmask_c : 4'd0;
      rvfi_memrd_r    <= beat2 ? ld_w0 : dmem_rdata;
      rvfi_memwd_r    <= st_win[31:0];
    end
  endtask
endmodule
