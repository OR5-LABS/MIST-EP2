# mist_ep2_simt8.S — directed test for the WIDENED 8-lane MIST-EP2 SIMT datapath.
#
# Exercises the NEW deepening on top of the DISTINCT mist_ep2_core:
#   * 8 physical SIMT lanes (was 4): 8-bit lanemask + vregs[1:7][*].
#   * divergent 8-lane predication (VLT threshold split).
#   * warp-wide REDUCTION TREE across all 8 active lanes (VREDSUM).
#   * NEW warp SHUFFLE-DOWN primitive (VSHFLDN f7=0x22): per-lane
#     vregs[L][rd] <- vregs[L+delta][rs1], clamped at lane 7.
#
# custom-0 opcode = 0x0B. Encoding: .insn r 0x0B, f3, f7, rd, rs1, rs2.
#   VSETMASK f7=0x00 : lanemask <- rs1[7:0]
#   VLANEW   f7=0x02 : vregs[rs2[2:0]][rd] <- rs1   (lane0 -> x[rd])
#   VADD     f7=0x10 : per-lane vregs[L][rd] <- vregs[L][rs1] + vregs[L][rs2]
#   VREDSUM  f7=0x20 : x[rd] <- sum over ACTIVE lanes of vregs[L][rs1]
#   VLANERD  f7=0x21 : x[rd] <- vregs[rs2[2:0]][rs1]
#   VLT      f7=0x30 : divergent branch mask; x[rd] <- THEN mask
#   VSHFLDN  f7=0x22 : per-lane vregs[L][rd] <- vregs[L+rs2[2:0]][rs1] (clamp @7)
#   VBCAST   f7=0x01 : vregs[L][rd] <- rs1 on ACTIVE lanes (lane0 -> x[rd])
#
# Golden (hand-computed) for vreg1 = {1,2,3,4,5,6,7,8} (lanes 0..7):
#   redsum(vreg1) mask 0xFF        = 1+2+3+4+5+6+7+8            = 36
#   VLT threshold 5                -> lanes {0,1,2,3} (val<5)   -> mask 0x0F
#   redsum over THEN mask 0x0F     = 1+2+3+4                    = 10
#   VADD vreg2 = vreg1+vreg1       = {2,4,6,8,10,12,14,16}
#   redsum(vreg2) mask 0xFF        = 72
#   VSHFLDN delta=1 vreg3[L]=vreg1[L+1] (clamp) = {2,3,4,5,6,7,8,8}
#   redsum(vreg3) mask 0xFF        = 2+3+4+5+6+7+8+8            = 43
#   VLANERD lane7 vreg3            = 8   (clamped tail)
#   VLANERD lane6 vreg3            = 8   (vreg1[7])
#   VLANERD lane0 vreg3            = 2   (vreg1[1])
    .section .text.init, "ax"
    .globl _start
_start:
    li   sp, 0x80008000

    # ------------------------------------------------------------------
    # Build vreg1 = {1,2,3,4,5,6,7,8} across all 8 lanes via VLANEW.
    # ------------------------------------------------------------------
    li   a5, 0xFF
    .insn r 0x0B, 0, 0x00, x0, a5, x0      # VSETMASK mask = 1111_1111

    li   a0, 1
    .insn r 0x0B, 0, 0x02, x1, a0, x0      # lane0 = 1 (-> x1 scalar mirror)
    li   a0, 2
    li   a6, 1
    .insn r 0x0B, 0, 0x02, x1, a0, a6      # lane1 = 2
    li   a0, 3
    li   a6, 2
    .insn r 0x0B, 0, 0x02, x1, a0, a6      # lane2 = 3
    li   a0, 4
    li   a6, 3
    .insn r 0x0B, 0, 0x02, x1, a0, a6      # lane3 = 4
    li   a0, 5
    li   a6, 4
    .insn r 0x0B, 0, 0x02, x1, a0, a6      # lane4 = 5
    li   a0, 6
    li   a6, 5
    .insn r 0x0B, 0, 0x02, x1, a0, a6      # lane5 = 6
    li   a0, 7
    li   a6, 6
    .insn r 0x0B, 0, 0x02, x1, a0, a6      # lane6 = 7
    li   a0, 8
    li   a6, 7
    .insn r 0x0B, 0, 0x02, x1, a0, a6      # lane7 = 8

    # ------------------------------------------------------------------
    # (A) warp reduction over ALL 8 lanes -> 36
    # ------------------------------------------------------------------
    .insn r 0x0B, 0, 0x20, a0, x1, x0      # a0 = redsum(vreg1) over mask 0xFF
    li   a5, 36
    bne  a0, a5, fail

    # NEGATIVE CONTROL #1: prove lanes 4..7 REALLY contribute. If the datapath
    # were still only 4-lane (or upper lanes stuck at 0), redsum would be
    # 1+2+3+4 = 10, not 36. Assert the sum is NOT the 4-lane value.
    li   a5, 10
    beq  a0, a5, fail

    # ------------------------------------------------------------------
    # (B) 8-lane divergence: threshold 5. Lanes with value<5 -> THEN.
    #     vreg1 = {1,2,3,4,5,6,7,8}: lanes 0,1,2,3 (<5) -> THEN mask 0x0F.
    # ------------------------------------------------------------------
    li   a6, 5
    .insn r 0x0B, 0, 0x30, x10, x1, a6     # VLT: x10 <- THEN mask; lanemask=0x0F
    li   a5, 0x0F
    bne  x10, a5, fail                      # THEN mask must be 0b0000_1111

    # reduction over the THEN-active lanes only -> 1+2+3+4 = 10
    .insn r 0x0B, 0, 0x20, a0, x1, x0
    li   a5, 10
    bne  a0, a5, fail

    # reconverge back to all 8 lanes
    li   a5, 0xFF
    .insn r 0x0B, 0, 0x00, x0, a5, x0      # VSETMASK mask = 0xFF

    # ------------------------------------------------------------------
    # (C) 8-lane VADD then reduce -> 72
    # ------------------------------------------------------------------
    .insn r 0x0B, 0, 0x10, x2, x1, x1      # vreg2 = vreg1 + vreg1 (8 lanes)
    .insn r 0x0B, 0, 0x20, a0, x2, x0
    li   a5, 72
    bne  a0, a5, fail

    # ------------------------------------------------------------------
    # (D) NEW warp SHUFFLE-DOWN: vreg3[L] = vreg1[L+1] (clamp @ lane7).
    #     vreg3 = {2,3,4,5,6,7,8,8}. reduce -> 43.
    # ------------------------------------------------------------------
    li   a6, 1
    .insn r 0x0B, 0, 0x22, x3, x1, a6      # VSHFLDN delta=1: vreg3 <- shfl(vreg1)
    .insn r 0x0B, 0, 0x20, a0, x3, x0
    li   a5, 43
    bne  a0, a5, fail

    # per-lane shuffle checks
    li   a6, 0
    .insn r 0x0B, 0, 0x21, a0, x3, a6      # lane0 -> vreg1[1] = 2
    li   a5, 2
    bne  a0, a5, fail
    li   a6, 6
    .insn r 0x0B, 0, 0x21, a0, x3, a6      # lane6 -> vreg1[7] = 8
    li   a5, 8
    bne  a0, a5, fail
    li   a6, 7
    .insn r 0x0B, 0, 0x21, a0, x3, a6      # lane7 -> clamp -> vreg1[7] = 8
    li   a5, 8
    bne  a0, a5, fail

    # NEGATIVE CONTROL #2: shuffle-down MUST move data across lanes. If VSHFLDN
    # were a no-op copy (vreg3[L]==vreg1[L]), lane0 would read 1, not 2, and the
    # reduction would be 36, not 43. Both the ==43 and lane0==2 checks above are
    # the load-bearing positive assertions; here assert the sum is NOT the
    # no-shuffle value 36.
    .insn r 0x0B, 0, 0x20, a0, x3, x0      # redsum(vreg3) again
    li   a5, 36
    beq  a0, a5, fail                       # 43 != 36 -> shuffle really moved data

    # ------------------------------------------------------------------
    # (E) SHUFFLE-DOWN warp reduction TREE (classic GPU pattern):
    #     iteratively shfl-down by 4,2,1 and add; lane0 ends with the sum.
    #     vreg1 = {1,2,3,4,5,6,7,8}, total = 36.
    #   step delta=4: t = vreg1 + shfl(vreg1,4)
    #        = {1+5,2+6,3+7,4+8, 5+5,6+6,7+7,8+8} (lanes4..7 clamp to self)
    #        = {6,8,10,12, 10,12,14,16}
    #   step delta=2: t = t + shfl(t,2)
    #        lane0 = 6 + 10 = 16 ; lane1 = 8 + 12 = 20 ...
    #   step delta=1: t = t + shfl(t,1)
    #        lane0 = 16 + 20 = 36  <-- full reduction in lane0
    # ------------------------------------------------------------------
    li   a5, 0xFF
    .insn r 0x0B, 0, 0x00, x0, a5, x0      # mask = 0xFF
    li   a6, 4
    .insn r 0x0B, 0, 0x22, x4, x1, a6      # vreg4 = shfl(vreg1, 4)
    .insn r 0x0B, 0, 0x10, x4, x1, x4      # vreg4 = vreg1 + vreg4
    li   a6, 2
    .insn r 0x0B, 0, 0x22, x5, x4, a6      # vreg5 = shfl(vreg4, 2)
    .insn r 0x0B, 0, 0x10, x4, x4, x5      # vreg4 = vreg4 + vreg5
    li   a6, 1
    .insn r 0x0B, 0, 0x22, x5, x4, a6      # vreg5 = shfl(vreg4, 1)
    .insn r 0x0B, 0, 0x10, x4, x4, x5      # vreg4 = vreg4 + vreg5
    # lane0 of vreg4 now holds the full warp sum = 36
    li   a6, 0
    .insn r 0x0B, 0, 0x21, a0, x4, a6      # a0 = vreg4 lane0
    li   a5, 36
    bne  a0, a5, fail

    # ------------------------------------------------------------------
    # (F) VBCAST must honour the active mask on LANE 0 too.
    #     The ISA note for VBCAST is "vregs[all lanes][rd] <- rs1 (active
    #     lanes only; lane0 slot mirrors the scalar x[rd])". With lane 0
    #     masked off, x[rd] must keep its old value while the still-active
    #     lanes receive the broadcast; with lane 0 active it must be written.
    #     vreg20 (x20) is untouched by every earlier section.
    # ------------------------------------------------------------------
    li   x20, 0x5A5A5A5A
    li   a5, 0xFE
    .insn r 0x0B, 0, 0x00, x0, a5, x0      # VSETMASK: lane 0 INACTIVE
    li   a0, 0x12345678
    .insn r 0x0B, 0, 0x01, x20, a0, x0     # VBCAST vreg20 <- a0 (active lanes)
    li   a5, 0x5A5A5A5A
    bne  x20, a5, fail                      # lane 0 inactive -> x20 unchanged
    li   a6, 1
    .insn r 0x0B, 0, 0x21, a0, x20, a6     # VLANERD lane1 vreg20
    li   a5, 0x12345678
    bne  a0, a5, fail                       # active lane really got the value

    li   a5, 0xFF
    .insn r 0x0B, 0, 0x00, x0, a5, x0      # VSETMASK: all lanes active again
    li   a0, 0x0BADF00D
    .insn r 0x0B, 0, 0x01, x20, a0, x0     # VBCAST vreg20 <- a0
    li   a5, 0x0BADF00D
    bne  x20, a5, fail                      # lane 0 active -> x20 written

    # ------------------------------------------------------------------
    # all checks passed
    # ------------------------------------------------------------------
    li   t0, 0x20000000
    li   t1, 1
    sw   t1, 0(t0)
1:  j    1b

fail:
    li   t0, 0x20000000
    li   t1, 2
    sw   t1, 0(t0)
2:  j    2b
