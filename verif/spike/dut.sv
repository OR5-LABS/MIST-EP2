// MIST-EP2 with synchronous memories. The outputs are registered: they describe the
// instruction that finished in the previous cycle, and the state before it.
module dut #(parameter bit SECURE = 0, STALL = 0) (
  input wire clk, rst, input wire [2:0] irq,      // external, software, timer
  output logic rv, output logic [31:0] rpc, rin, output logic rwe, output logic [4:0] rrd, output logic [31:0] rval,
  output logic rtrap, rirq, output logic [2:0] rmip, rimip, rhigh,   // it trapped; an interrupt was taken before it; lines: seen by it, at the interrupt, high all the time
  output logic wv, output logic [31:0] wa, wd, output logic [3:0] wb,
  output logic [1:0] c_prv, output logic [31:0] c_mstatus, c_mie, c_mtvec, c_mscratch, c_mepc, c_mcause, c_mtval,
  output logic [2:0] c_mseccfg, output logic [63:0] c_pmpcfg, output logic [31:0] c_pmpaddr [0:7],
  output wire [31:0] c_lane [0:223], output wire [7:0] c_mask, output wire [7:0] c_stack [0:3], output wire [2:0] c_sp);   // lanes 1..7, mask, stack: now, after the instruction
  wire [31:0] ia, da, dw; wire ien, dre, dwe; wire [3:0] dbe; wire cv, cwe; wire [31:0] cpc, cin, cval; wire [4:0] crd;
  // mem is written with the delay of the reports (below), memc is the memory of the core
  logic [31:0] mem [0:65535] /*verilator public_flat_rw*/, memc [0:65535] /*verilator public_flat_rw*/;
  // STALL=1: every access waits a random number of cycles (none in half of the cases). Read data is there for one
  // cycle, in all others there is garbage. An access while the memory is busy is a protocol error and is not done.
  logic [31:0] lfsr, ir, dr, iq, dq; logic busy, ip, dp; wire stall = busy;
  always_ff @(posedge clk) lfsr <= rst ? 32'h1 : {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
  wire wait_more = STALL && lfsr[0];
  always_ff @(posedge clk) begin
    ir <= 32'hDEAD_BEEF; dr <= 32'hDEAD_BEEF;
    if (rst) begin busy <= 1'b0; ip <= 1'b0; dp <= 1'b0; end
    else if (busy) begin
      if (ien || dre || dwe) begin $display("ACCESS WHILE THE MEMORY IS BUSY"); $stop; end
      if (!wait_more) begin busy <= 1'b0; if (ip) ir <= iq; if (dp) dr <= dq; end
    end else if (ien || dre || dwe) begin
      ip <= ien; dp <= dre; iq <= memc[ia[17:2]]; dq <= memc[da[17:2]];
      if (wait_more) busy <= 1'b1;
      else begin if (ien) ir <= memc[ia[17:2]]; if (dre) dr <= memc[da[17:2]]; end
    end
  end
  wire trap = c.u_core.trap, ev = !rst && cv;
  // The lanes are written after the instruction has finished. So every report leaves the bench three cycles later;
  // no later instruction can have changed the lanes, the mask or the stack by then.
  localparam int B = 1 + 32 + 32 + 1 + 5 + 32 + 1 + 1 + 3 + 3 + 3 + 1 + 32 + 32 + 4 + 2 + 7*32;
  logic [B-1:0] d0, d1, d2; logic v0; logic [31:0] a0, w0; logic [3:0] b0;
  logic x_rv, x_rwe, x_rtrap, x_rirq, x_wv; logic [31:0] x_rpc, x_rin, x_rval, x_wa, x_wd; logic [4:0] x_rrd; logic [2:0] x_rmip, x_rimip, x_rhigh; logic [3:0] x_wb;
  logic [1:0] x_prv; logic [31:0] x_mstatus, x_mie, x_mtvec, x_mscratch, x_mepc, x_mcause, x_mtval;
  assign d0 = {x_rv, x_rpc, x_rin, x_rwe, x_rrd, x_rval, x_rtrap, x_rirq, x_rmip, x_rimip, x_rhigh, x_wv, x_wa, x_wd, x_wb, x_prv, x_mstatus, x_mie, x_mtvec, x_mscratch, x_mepc, x_mcause, x_mtval};
  always_ff @(posedge clk) begin
    d1 <= rst ? '0 : d0; d2 <= rst ? '0 : d1;
    {rv, rpc, rin, rwe, rrd, rval, rtrap, rirq, rmip, rimip, rhigh, wv, wa, wd, wb, c_prv, c_mstatus, c_mie, c_mtvec, c_mscratch, c_mepc, c_mcause, c_mtval} <= rst ? '0 : d2;
    if (d2[B-1-1-32-32-1-5-32-1-1-3-3-3]) for (int i = 0; i < 4; i++) if (d2[2 + 7*32 + i]) mem[d2[2 + 7*32 + 4 + 32 + 2 +: 16]][8*i +: 8] <= d2[2 + 7*32 + 4 + 8*i +: 8];
  end
  assign c_mseccfg = 3'd0; assign c_pmpcfg = 64'd0; for (genvar i = 0; i < 8; i++) assign c_pmpaddr[i] = 32'd0;
  logic pend; logic [2:0] pmip, high;
  always_ff @(posedge clk) begin
    if (dwe && !rst) for (int i = 0; i < 4; i++) if (dbe[i]) memc[da[17:2]][8*i +: 8] <= dw[8*i +: 8];
    x_wv <= dwe && !rst; x_wa <= da; x_wd <= dw; x_wb <= dbe; x_rv <= ev; high <= ev ? '1 : high & irq;
    if (ev) begin
      x_rpc <= cpc; x_rin <= cin; x_rwe <= cwe; x_rrd <= crd; x_rval <= cval; x_rtrap <= trap; x_rmip <= irq; x_rimip <= pmip; x_rirq <= pend; x_rhigh <= high & irq; pend <= 1'b0;
      x_prv <= c.u_core.u_csr.priv; x_mie <= c.u_core.u_csr.mie; x_mtvec <= c.u_core.u_csr.mtvec; x_mscratch <= c.u_core.u_csr.mscratch; x_mepc <= c.u_core.u_csr.mepc; x_mcause <= c.u_core.u_csr.mcause; x_mtval <= c.u_core.u_csr.mtval;
      x_mstatus <= {1'b0, c.u_core.u_csr.mstatus[30:13], 2'b11, c.u_core.u_csr.mstatus[10:0]};   // as software reads it
    end
    if (c.u_core.take_irq) begin pend <= 1'b1; pmip <= irq; end
    if (rst) begin pend <= 1'b0; x_rirq <= 1'b0; x_rv <= 1'b0; x_wv <= 1'b0; high <= '0; end
  end
  mist_ep2_core c (.clk, .rst, .imem_addr(ia), .imem_en(ien), .imem_rdata(ir), .mem_stall(stall),
    .dmem_addr(da), .dmem_re(dre), .dmem_we(dwe), .dmem_be(dbe), .dmem_wdata(dw), .dmem_rdata(dr), .irq_timer(irq[0]), .irq_soft(irq[1]), .irq_ext(irq[2]),
    .retire_valid(cv), .retire_pc(cpc), .retire_instr(cin), .retire_rd_we(cwe), .retire_rd(crd), .retire_rd_val(cval),
    .dbg_haltreq(1'b0), .dbg_resumereq(1'b0), .dbg_halted(), .dbg_ar_valid(1'b0), .dbg_ar_write(1'b0), .dbg_ar_csr(1'b0),
    .dbg_ar_regno(12'd0), .dbg_ar_wdata(32'd0), .dbg_ar_rdata(), .dbg_ar_done());
  for (genvar l = 1; l < 8; l++) for (genvar i = 0; i < 32; i++) assign c_lane[32 * (l - 1) + i] = c.u_simt.g_lane[l].r[i];
  for (genvar i = 0; i < 4; i++) assign c_stack[i] = c.u_simt.stack[i];
  assign c_mask = c.u_simt.mask; assign c_sp = c.u_simt.sp;
endmodule
