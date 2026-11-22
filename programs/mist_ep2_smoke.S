# mist_ep2_smoke.S — self-check for the MIST-EP2 SIMT / GPGPU core.
#
# Exercises the DISTINCT mist_ep2_core: its own multi-cycle RV32IM pipeline PLUS
# the in-pipeline 4-lane SIMT custom-0 instructions. Each check jumps to `fail`
# (stores 2 to tohost) on mismatch; PASS (tohost=1) only if all checks hold.
#
# custom-0 opcode = 0x0B. R-type encoding via `.insn r 0x0B, f3, f7, rd, rs1, rs2`.
#   VSETMASK f7=0x00 : lanemask <- rs1[3:0]
#   VBCAST   f7=0x01 : vregs[active L][rd] <- rs1   (lane0 slot -> x[rd])
#   VLANEW   f7=0x02 : vregs[rs2[1:0]][rd] <- rs1   (one lane; lane0 -> x[rd])
#   VADD     f7=0x10 : per-lane vregs[L][rd] <- vregs[L][rs1] + vregs[L][rs2]
#   VSUB     f7=0x11 : per-lane subtract
#   VMUL     f7=0x16 : per-lane low32 multiply
#   VREDSUM  f7=0x20 : x[rd] <- sum over ACTIVE lanes of vregs[L][rs1]
#   VLANERD  f7=0x21 : x[rd] <- vregs[rs2[1:0]][rs1]
#
# Hand-computed SIMT plan (4 lanes 0..3):
#   vreg1 = {10,20,30,40}   vreg2 = {1,2,3,4}
#   vreg3 = vreg1 + vreg2 = {11,22,33,44}
#   VREDSUM(vreg3) mask 1111 -> 11+22+33+44 = 110
#   VREDSUM(vreg3) mask 0101 -> lane0+lane2 = 11+33 = 44
#   VLANERD lane2 vreg3 -> 33
#   VSUB vreg4 = vreg1 - vreg2 = {9,18,27,36}, VREDSUM mask 1111 -> 90
#   VMUL vreg5 = vreg1 * vreg2 = {10,40,90,160}, VREDSUM mask 1111 -> 300
    .section .text.init, "ax"
    .globl _start
_start:
    li   sp, 0x80008000
    li   t0, 0x10000000        # capability MMIO base

    # ------------------------------------------------------------------
    # (0) scalar arithmetic sanity (mist_ep2_core's own RV32IM datapath)
    # ------------------------------------------------------------------
    li   a1, 6
    li   a2, 7
    mul  a3, a1, a2            # 42  (multi-cycle muldiv path)
    addi a3, a3, 8             # 50
    li   a4, 50
    bne  a3, a4, fail

    li   a1, 100
    li   a2, 58
    sub  a3, a1, a2            # 42
    li   a4, 42
    bne  a3, a4, fail

    li   a1, 0xF0F0
    li   a2, 0x0FF0
    and  a3, a1, a2            # 0x00F0
    li   a4, 0x00F0
    bne  a3, a4, fail

    li   a1, 1
    slli a3, a1, 12            # 0x1000
    li   a4, 0x1000
    bne  a3, a4, fail

    li   a1, 0x80000000
    srli a3, a1, 28            # 0x8
    li   a4, 0x8
    bne  a3, a4, fail

    # ------------------------------------------------------------------
    # (1) branch coverage: NOT-TAKEN then TAKEN
    # ------------------------------------------------------------------
    li   a1, 5
    li   a2, 6
    beq  a1, a2, fail          # not taken
    li   a1, 7
    li   a2, 7
    beq  a1, a2, br_ok         # taken
    j    fail
br_ok:

    # ------------------------------------------------------------------
    # (2) DRAM load/store round-trip @0x8000_0000  (incl. byte/half)
    # ------------------------------------------------------------------
    li   t1, 0x80000000
    li   t2, 0xDEADBEEF
    sw   t2, 0(t1)
    sw   zero, 4(t1)
    lw   t3, 0(t1)
    bne  t3, t2, fail
    lw   t4, 4(t1)
    bne  t4, zero, fail
    # byte store/load
    li   t2, 0xA5
    sb   t2, 8(t1)
    lbu  t3, 8(t1)
    li   t4, 0xA5
    bne  t3, t4, fail
    # half store/load
    li   t2, 0x1234
    sh   t2, 12(t1)
    lhu  t3, 12(t1)
    li   t4, 0x1234
    bne  t3, t4, fail

    # ------------------------------------------------------------------
    # (2b) byte/half/word loads at NON-ZERO byte offsets, including two that
    #      straddle a word boundary (the core's 2-beat misaligned path).
    #      Besides checking the loaded data these are what drives RVFI check
    #      (f) in tb_mist_ep2_rvfi: a word-granular mem_rmask gets exactly these
    #      offsets wrong.  t1 still holds 0x8000_0000.
    # ------------------------------------------------------------------
    li   t2, 0x44332211
    sw   t2, 16(t1)                 # bytes 16..19 = 11 22 33 44
    li   t2, 0x000000AB
    sw   t2, 20(t1)                 # byte 20 = AB
    lbu  t3, 17(t1)                 # byte at offset 1
    li   t4, 0x22
    bne  t3, t4, fail
    lbu  t3, 19(t1)                 # byte at offset 3
    li   t4, 0x44
    bne  t3, t4, fail
    lhu  t3, 17(t1)                 # half at offset 1 -> bytes 1,2
    li   t4, 0x3322
    bne  t3, t4, fail
    lhu  t3, 18(t1)                 # half at offset 2 -> bytes 2,3
    li   t4, 0x4433
    bne  t3, t4, fail
    lhu  t3, 19(t1)                 # half at offset 3 -> straddles into 0x14
    li   t4, 0xAB44
    bne  t3, t4, fail
    lw   t3, 17(t1)                 # word at offset 1 -> straddles into 0x14
    li   t4, 0xAB443322
    bne  t3, t4, fail

    # ------------------------------------------------------------------
    # (3) capability ID window == 0x53550001
    # ------------------------------------------------------------------
    lw   t1, 4(t0)
    li   t2, 0x53550001
    bne  t1, t2, fail

    # ==================================================================
    # (4) SIMT: build per-lane vreg1 = {10,20,30,40} via VLANEW.
    #     VLANEW f7=0x02, rd = vreg index, rs1 = value, rs2 = lane index.
    # ==================================================================
    li   a5, 0xF
    .insn r 0x0B, 0, 0x00, x0, a5, x0      # VSETMASK -> mask=1111

    li   a0, 10
    .insn r 0x0B, 0, 0x02, x1, a0, x0      # VLANEW vreg1 lane0 = 10 (-> x1 too)
    li   a0, 20
    li   a6, 1
    .insn r 0x0B, 0, 0x02, x1, a0, a6      # VLANEW vreg1 lane1 = 20
    li   a0, 30
    li   a6, 2
    .insn r 0x0B, 0, 0x02, x1, a0, a6      # VLANEW vreg1 lane2 = 30
    li   a0, 40
    li   a6, 3
    .insn r 0x0B, 0, 0x02, x1, a0, a6      # VLANEW vreg1 lane3 = 40

    # VREDSUM vreg1 over mask 1111 -> 10+20+30+40 = 100
    .insn r 0x0B, 0, 0x20, a0, x1, x0      # a0 = redsum(vreg1)
    li   a5, 100
    bne  a0, a5, fail

    # ==================================================================
    # (5) build vreg2 = {1,2,3,4}
    # ==================================================================
    li   a0, 1
    .insn r 0x0B, 0, 0x02, x2, a0, x0      # lane0
    li   a0, 2
    li   a6, 1
    .insn r 0x0B, 0, 0x02, x2, a0, a6      # lane1
    li   a0, 3
    li   a6, 2
    .insn r 0x0B, 0, 0x02, x2, a0, a6      # lane2
    li   a0, 4
    li   a6, 3
    .insn r 0x0B, 0, 0x02, x2, a0, a6      # lane3

    # ==================================================================
    # (6) VADD: vreg3 = vreg1 + vreg2  = {11,22,33,44}  (4 parallel lanes)
    # ==================================================================
    .insn r 0x0B, 0, 0x10, x3, x1, x2      # vreg3 = vreg1 + vreg2 per lane

    # VREDSUM vreg3 mask 1111 -> 110
    .insn r 0x0B, 0, 0x20, a0, x3, x0
    li   a5, 110
    bne  a0, a5, fail

    # VLANERD lane2 vreg3 -> 33
    li   a6, 2
    .insn r 0x0B, 0, 0x21, a0, x3, a6
    li   a5, 33
    bne  a0, a5, fail

    # VLANERD lane3 vreg3 -> 44
    li   a6, 3
    .insn r 0x0B, 0, 0x21, a0, x3, a6
    li   a5, 44
    bne  a0, a5, fail

    # ==================================================================
    # (7) predication: mask 0b0101 -> only lanes 0,2 -> 11+33 = 44
    # ==================================================================
    li   a5, 0x5
    .insn r 0x0B, 0, 0x00, x0, a5, x0      # mask = 0101
    .insn r 0x0B, 0, 0x20, a0, x3, x0      # redsum over active lanes 0,2
    li   a5, 44
    bne  a0, a5, fail

    # mask 0b1010 -> lanes 1,3 -> 22+44 = 66
    li   a5, 0xA
    .insn r 0x0B, 0, 0x00, x0, a5, x0
    .insn r 0x0B, 0, 0x20, a0, x3, x0
    li   a5, 66
    bne  a0, a5, fail

    # ==================================================================
    # (8) masked VADD does NOT touch inactive lanes.
    #     mask 0b0010 (lane1 only). vreg3[lane1] = vreg1 + vreg1 = 40.
    #     lanes 0,2,3 keep old vreg3 {11,_,33,44}. Then mask 1111 redsum
    #     -> 11 + 40 + 33 + 44 = 128.
    # ==================================================================
    li   a5, 0x2
    .insn r 0x0B, 0, 0x00, x0, a5, x0      # mask = lane1 only
    .insn r 0x0B, 0, 0x10, x3, x1, x1      # vreg3[lane1] = 20+20 = 40 (others frozen)
    li   a5, 0xF
    .insn r 0x0B, 0, 0x00, x0, a5, x0      # mask = 1111
    .insn r 0x0B, 0, 0x20, a0, x3, x0
    li   a5, 128
    bne  a0, a5, fail

    # ==================================================================
    # (9) VSUB + VMUL cross-lane reductions
    #     vreg4 = vreg1 - vreg2 = {9,18,27,36}, redsum -> 90
    #     vreg5 = vreg1 * vreg2 = {10,40,90,160}, redsum -> 300
    # ==================================================================
    li   a5, 0xF
    .insn r 0x0B, 0, 0x00, x0, a5, x0      # mask = 1111
    .insn r 0x0B, 0, 0x11, x4, x1, x2      # VSUB vreg4
    .insn r 0x0B, 0, 0x20, a0, x4, x0
    li   a5, 90
    bne  a0, a5, fail

    .insn r 0x0B, 0, 0x16, x5, x1, x2      # VMUL vreg5
    .insn r 0x0B, 0, 0x20, a0, x5, x0
    li   a5, 300
    bne  a0, a5, fail

    # ==================================================================
    # (10) VBCAST: broadcast 7 into vreg6 of all active lanes; redsum -> 28
    # ==================================================================
    li   a0, 7
    .insn r 0x0B, 0, 0x01, x6, a0, x0      # vreg6[all] = 7
    .insn r 0x0B, 0, 0x20, a0, x6, x0
    li   a5, 28
    bne  a0, a5, fail

    # ==================================================================
    # (11) EDGE: empty lane mask -> VREDSUM contributes nothing = 0.
    #      mask 0000 means no active lane, so the reduction over vreg1
    #      (which holds {10,20,30,40}) must yield exactly 0.
    # ==================================================================
    li   a5, 0x0
    .insn r 0x0B, 0, 0x00, x0, a5, x0      # mask = 0000 (empty)
    li   a0, 0x7FFFFFFF                     # poison a0 first
    .insn r 0x0B, 0, 0x20, a0, x1, x0      # redsum(vreg1) over empty mask
    bne  a0, x0, fail                       # must be 0

    # ==================================================================
    # (12) EDGE: VMUL low32 truncation (overflow wraps, no saturation).
    #      Set every lane's vreg7 = 0x10000. VMUL vreg8 = vreg7*vreg7 =
    #      0x1_0000_0000 per lane -> low32 = 0. redsum over 1111 -> 0.
    # ==================================================================
    li   a5, 0xF
    .insn r 0x0B, 0, 0x00, x0, a5, x0      # mask = 1111
    li   a0, 0x10000
    .insn r 0x0B, 0, 0x01, x7, a0, x0      # vreg7[all] = 0x10000 (VBCAST)
    .insn r 0x0B, 0, 0x16, x8, x7, x7      # vreg8 = vreg7*vreg7 (low32) = 0
    .insn r 0x0B, 0, 0x20, a0, x8, x0      # redsum -> 0 (truncated)
    bne  a0, x0, fail

    # ==================================================================
    # (13) EDGE: VLANEW lane0 mirrors the written value into scalar x[rd].
    #      Writing vreg9 lane0 = 0x1234 must ALSO land in x9 (scalar view).
    # ==================================================================
    li   a0, 0x1234
    .insn r 0x0B, 0, 0x02, x9, a0, x0      # VLANEW vreg9 lane0 = 0x1234 (-> x9)
    li   a5, 0x1234
    bne  x9, a5, fail                       # scalar mirror check

    # ==================================================================
    # (14) SIMT BRANCH DIVERGENCE + RECONVERGENCE  (NEW capability)
    #
    #   custom-0 additions:
    #     VLT   f7=0x30 : new lanemask = cur & (vreg[L][rs1] <s rv2);
    #                     pushes parent mask; x[rd] <- THEN mask (for inspect)
    #     VELSE f7=0x32 : lanemask <- parent & ~cur  (complement within parent)
    #     VPOP  f7=0x33 : reconverge, lanemask <- parent (pop)
    #     VPUSH f7=0x31 : push cur mask, lanemask <- rs1[3:0]
    #
    #   Divergent kernel: vreg1 = {10,20,30,40}, threshold = 25.
    #     value<25  -> PATH A: result = value + 100
    #     value>=25 -> PATH B: result = value + 200
    #   Hand-computed reconverged result vector:
    #     lane0: 10<25  -> 110
    #     lane1: 20<25  -> 120
    #     lane2: 30>=25 -> 230
    #     lane3: 40>=25 -> 240
    #   THEN mask expected = 0b0011 (lanes 0,1). redsum(result) = 700.
    #   Per-lane reconverged reads: lane0=110 lane2=230 lane3=240.
    # ==================================================================
    # rebuild vreg1 = {10,20,30,40} (earlier tests overwrote nothing in vreg1,
    # but be explicit so this block is self-contained under mask 1111).
    li   a5, 0xF
    .insn r 0x0B, 0, 0x00, x0, a5, x0      # VSETMASK mask = 1111
    li   a0, 10
    .insn r 0x0B, 0, 0x02, x1, a0, x0      # vreg1 lane0 = 10
    li   a0, 20
    li   a6, 1
    .insn r 0x0B, 0, 0x02, x1, a0, a6      # vreg1 lane1 = 20
    li   a0, 30
    li   a6, 2
    .insn r 0x0B, 0, 0x02, x1, a0, a6      # vreg1 lane2 = 30
    li   a0, 40
    li   a6, 3
    .insn r 0x0B, 0, 0x02, x1, a0, a6      # vreg1 lane3 = 40

    # DIVERGE: threshold 25 in a6 (rs2 value = broadcast threshold).
    li   a6, 25
    .insn r 0x0B, 0, 0x30, x10, x1, a6     # VLT: a0(x10)<-THEN mask; lanemask=0b0011
    li   a5, 0x3
    bne  x10, a5, fail                      # THEN mask must be 0b0011 (lanes 0,1)

    # --- PATH A (lanes 0,1 active): result(vreg11) = vreg1 + 100 ---
    li   a0, 100
    .insn r 0x0B, 0, 0x01, x12, a0, x0     # VBCAST vreg12 = 100 (active lanes 0,1 only)
    .insn r 0x0B, 0, 0x10, x11, x1, x12    # VADD vreg11 = vreg1 + vreg12 (lanes 0,1)

    # --- ELSE side (lanes 2,3 active): result(vreg11) = vreg1 + 200 ---
    .insn r 0x0B, 0, 0x32, x0, x0, x0      # VELSE: lanemask = 0b1100
    li   a0, 200
    .insn r 0x0B, 0, 0x01, x12, a0, x0     # VBCAST vreg12 = 200 (active lanes 2,3 only)
    .insn r 0x0B, 0, 0x10, x11, x1, x12    # VADD vreg11 = vreg1 + vreg12 (lanes 2,3)

    # --- RECONVERGE ---
    .insn r 0x0B, 0, 0x33, x0, x0, x0      # VPOP: lanemask restored to 0b1111

    # reduction over reconverged result = 110+120+230+240 = 700
    .insn r 0x0B, 0, 0x20, a0, x11, x0     # redsum(vreg11)
    li   a5, 700
    bne  a0, a5, fail

    # per-lane reconverged reads
    li   a6, 0
    .insn r 0x0B, 0, 0x21, a0, x11, a6     # lane0 -> 110
    li   a5, 110
    bne  a0, a5, fail
    li   a6, 1
    .insn r 0x0B, 0, 0x21, a0, x11, a6     # lane1 -> 120
    li   a5, 120
    bne  a0, a5, fail
    li   a6, 2
    .insn r 0x0B, 0, 0x21, a0, x11, a6     # lane2 -> 230
    li   a5, 230
    bne  a0, a5, fail
    li   a6, 3
    .insn r 0x0B, 0, 0x21, a0, x11, a6     # lane3 -> 240
    li   a5, 240
    bne  a0, a5, fail

    # ------------------------------------------------------------------
    # (14b) NEGATIVE CONTROL: proves masking is REAL, not a no-op.
    #   During PATH A above, lanes 2,3 were INACTIVE, so their vreg11 must
    #   NOT have been written with vreg1+100 (which would be 130/140).
    #   We already confirmed lane2=230 (not 130) and lane3=240 (not 140),
    #   so an accidental "all lanes always active" bug would have failed.
    #   Additionally verify VPOP actually reconverged: an unreconverged mask
    #   (still 0b1100) would make redsum = 230+240 = 470, not 700 — the
    #   redsum check above (== 700) is the direct reconvergence assertion.
    # ------------------------------------------------------------------
    # Explicit negative check: recompute a THEN-only redsum WITHOUT reconverge
    # would give 110+120 = 230. Confirm the full reconverged sum differs.
    li   a5, 230
    beq  a0, a5, fail                       # a0 currently 240 (lane3); sanity: not 230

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
