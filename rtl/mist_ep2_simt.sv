// ============================================================================
// mist_ep2_simt.sv — SIMT unit of MIST-EP2: eight 32-bit lanes behind one instruction
// stream, with an active mask and a stack of masks for divergent branches.
//
// Register number r of lane 0 is x[r] of the scalar core; lanes 1..7 have 32 registers
// of their own (their register 0 is an ordinary register). An instruction changes the
// active lanes only.
//
// The core hands over an instruction by staying in its state S_VEC (`active`), with
// instr, x[rs1] and x[rs2] in registers:
//   c1  decode; read the lane registers
//   c2  operate; the core takes the trap (`done`, `trap`) or the result of lane 0 (`done`);
//       products and partial sums go to registers
//   c3  VMUL and VREDSUM only: `done` with the result
// The other lanes are written one cycle after `done`, before the next instruction reads.
//
// Opcode custom-0 (0x0B), funct3 = 0, funct7:
//   00 VSETMASK  mask = x[rs1][7:0]              01 VBCAST   reg[rd] = x[rs1]
//   02 VLANEW    lane x[rs2][2:0]: reg[rd] = x[rs1], whatever the mask says
//   10 VADD  11 VSUB  12 VAND  13 VOR  14 VXOR  15 VSLL  16 VMUL   reg[rd] = reg[rs1] op reg[rs2]
//   20 VREDSUM   x[rd] = sum of reg[rs1]         21 VLANERD  x[rd] = reg[rs1] of lane x[rs2][2:0]
//   22 VSHFLDN   reg[rd] = reg[rs1] of the lane x[rs2][2:0] higher; of the lane itself if there is none
//   30 VLT       push the mask; mask, x[rd] = active lanes with reg[rs1] < x[rs2], signed
//   31 VPUSH     push the mask; mask = x[rs1][7:0]
//   32 VELSE     mask = top of the stack without the lanes that are active now
//   33 VPOP      mask = top of the stack, and remove it
// The stack holds four masks. A push on a full stack changes the mask but saves nothing;
// VELSE and VPOP on an empty stack do nothing. All other codes are illegal instructions.
// ============================================================================
module mist_ep2_simt (
  input  logic         clk, rst,
  input  logic         active,           // the core is in S_VEC
  input  logic [31:0]  instr, rs1_val, rs2_val,
  output logic         done,             // the core may finish the instruction in this cycle
  output logic         trap,             // with done: illegal instruction
  output logic         rd_we,            // with done: result for x[rd]
  output logic [31:0]  rd_val
);
  wire [6:0] f7  = instr[31:25];
  wire [4:0] rs1 = instr[19:15], rs2 = instr[24:20], rd = instr[11:7];

  // ---- c1: decode and read ------------------------------------------------------
  wire is_arith = (f7 >= 7'h10 && f7 <= 7'h16);
  wire legal    = instr[6:0] == 7'b0001011 && instr[14:12] == 3'd0 &&
                  (f7 <= 7'h02 || is_arith || (f7 >= 7'h20 && f7 <= 7'h22) || (f7 >= 7'h30 && f7 <= 7'h33));

  typedef enum logic [1:0] { U_IDLE, U_C2, U_C3 } u_e;
  u_e          u;
  logic [6:0]  q_f7;
  logic        q_ill, q_two;
  logic [4:0]  q_rd;
  logic [31:0] a [0:7], b [0:7];         // operands of the lanes
  logic [31:0] q_x1, q_x2;               // x[rs1], x[rs2]

  logic [7:0]  w_we;                     // lane registers are written in the cycle after the result
  logic [4:0]  w_rd;
  logic [31:0] w_d [0:7];
  wire  [31:0] v1 [0:7], v2 [0:7];
  assign v1[0] = rs1_val;
  assign v2[0] = rs2_val;
  for (genvar l = 1; l < 8; l++) begin : g_lane
    logic [31:0] r [0:31];               // this form fits the memory blocks of FPGAs
    initial for (int i = 0; i < 32; i++) r[i] = '0;
    always_ff @(posedge clk) if (w_we[l]) r[w_rd] <= w_d[l];
    assign v1[l] = r[rs1];
    assign v2[l] = r[rs2];
  end

  // ---- c2: operate --------------------------------------------------------------
  logic [7:0]  mask;                     // active lanes
  logic [7:0]  stack [0:3];
  logic [2:0]  sp;                       // masks on the stack
  wire  [7:0]  top = stack[sp[1:0] - 2'd1];
  logic [31:0] y [0:7];
  logic [7:0]  lt;
  always_comb for (int l = 0; l < 8; l++) begin
    automatic logic [3:0] src = 4'(l) + {1'b0, q_x2[2:0]};
    lt[l] = $signed(a[l]) < $signed(q_x2);
    case (q_f7)
      7'h10:   y[l] = a[l] + b[l];
      7'h11:   y[l] = a[l] - b[l];
      7'h12:   y[l] = a[l] & b[l];
      7'h13:   y[l] = a[l] | b[l];
      7'h14:   y[l] = a[l] ^ b[l];
      7'h15:   y[l] = a[l] << b[l][4:0];
      7'h22:   y[l] = src[3] ? a[l] : a[src[2:0]];
      default: y[l] = q_x1;              // VBCAST, VLANEW
    endcase
  end
  wire lane_op = q_f7 == 7'h01 || (q_f7 >= 7'h10 && q_f7 <= 7'h15) || q_f7 == 7'h22;   // written by the active lanes in c2
  wire [7:0] we2 = lane_op ? mask : q_f7 == 7'h02 ? 8'd1 << q_x2[2:0] : 8'd0;

  // ---- c3: product, sum -----------------------------------------------------------
  logic [31:0] prod [0:7], part [0:3];
  function automatic logic [31:0] on(input logic m, input logic [31:0] x); on = m ? x : 32'd0; endfunction

  wire c2 = (u == U_C2), c3 = (u == U_C3);
  assign trap   = c2 && q_ill;
  assign done   = (c2 && (q_ill || !q_two)) || c3;
  assign rd_we  = c2 ? !q_ill && !q_two && (we2[0] || q_f7 == 7'h21 || q_f7 == 7'h30) : c3 && (q_f7 == 7'h20 || mask[0]);
  assign rd_val = c3 ? (q_f7 == 7'h20 ? (part[0] + part[1]) + (part[2] + part[3]) : prod[0]) :
                  q_f7 == 7'h21 ? a[q_x2[2:0]] : q_f7 == 7'h30 ? {24'd0, mask & lt} : y[0];

  always_ff @(posedge clk) begin
    if (rst) begin
      u <= U_IDLE; w_we <= 8'd0; mask <= 8'd0; sp <= 3'd0;
      for (int i = 0; i < 4; i++) stack[i] <= 8'd0;
    end else begin
      w_we <= 8'd0;
      case (u)
        U_IDLE: if (active) u <= U_C2;
        U_C2: begin
          u <= (q_two && !q_ill) ? U_C3 : U_IDLE;
          if (!q_ill) begin
            w_we <= we2;
            case (q_f7)
              7'h00: mask <= q_x1[7:0];
              7'h30, 7'h31: begin
                if (!sp[2]) begin stack[sp[1:0]] <= mask; sp <= sp + 3'd1; end
                mask <= q_f7[0] ? q_x1[7:0] : mask & lt;
              end
              7'h32: if (sp != 3'd0) mask <= top & ~mask;
              7'h33: if (sp != 3'd0) begin mask <= top; sp <= sp - 3'd1; end
              default: ;
            endcase
          end
        end
        U_C3: begin u <= U_IDLE; if (q_f7 == 7'h16) w_we <= mask; end
        default: u <= U_IDLE;
      endcase
    end
    if (u == U_IDLE) begin
      q_f7 <= f7; q_ill <= !legal; q_two <= f7 == 7'h16 || f7 == 7'h20; q_rd <= rd; q_x1 <= rs1_val; q_x2 <= rs2_val;
      a <= v1; b <= v2;
    end
    w_rd <= q_rd;
    for (int l = 0; l < 8; l++) begin
      prod[l] <= a[l] * b[l];
      w_d[l]  <= c3 ? prod[l] : y[l];
    end
    for (int i = 0; i < 4; i++) part[i] <= on(mask[2*i], a[2*i]) + on(mask[2*i+1], a[2*i+1]);
  end
endmodule
