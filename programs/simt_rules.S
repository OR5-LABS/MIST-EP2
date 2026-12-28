// simt_rules.S - the rules of the SIMT instructions that random programs do not name one by one, and the traps.
// tohost = 1 when all checks pass, else 2 * number of the check that failed first.
#define SIMT(f7, rd, rs1, rs2) .insn r 0x0B, 0, f7, rd, rs1, rs2
.macro CHECK n, reg, val
    li   t5, \val
    li   t6, 2 * \n
    bne  \reg, t5, fail
.endm
.macro TRAPS n, cause, tval, code:vararg         // \code traps once with \cause and \tval
    li   s5, 0
    \code
    CHECK \n, s5, 1
    CHECK \n, s6, \cause
    CHECK \n, s7, \tval
.endm
    .option norvc
    .section .text.init, "ax"
    .globl _start
_start:
    la   t0, trap
    csrw mtvec, t0
    // 1: no lane is active after reset: nothing is written, the sum is 0
    li   s2, 5
    li   a0, 77
    SIMT(0x01, s2, a0, x0)                       // VBCAST
    CHECK 1, s2, 5
    SIMT(0x20, a1, a0, x0)                       // VREDSUM
    CHECK 1, a1, 0
    // 2: lane 0 is x[r]; lane 0 of register 0 stays 0, register 0 of the other lanes is an ordinary register
    li   a5, 0xFF
    SIMT(0x00, x0, a5, x0)                       // VSETMASK
    SIMT(0x01, x0, a0, x0)
    SIMT(0x20, a1, x0, x0)
    CHECK 2, a1, 7 * 77
    // 3: nesting, four levels deep: VPUSH, VELSE, VPOP
    li   a1, 0x0F
    li   a2, 0x33
    li   a3, 0x55
    li   a4, 0x01
    SIMT(0x31, x0, a1, x0)
    SIMT(0x31, x0, a2, x0)
    SIMT(0x31, x0, a3, x0)
    SIMT(0x31, x0, a4, x0)
    SIMT(0x32, x0, x0, x0)                       // else: 0x55 without 0x01
    jal  ra, getmask
    CHECK 3, s3, 0x54                            // the stack was full: getmask has done the VPOP
    jal  ra, getmask
    CHECK 3, s3, 0x55
    SIMT(0x33, x0, x0, x0)
    SIMT(0x33, x0, x0, x0)
    jal  ra, getmask
    CHECK 3, s3, 0x0F
    SIMT(0x33, x0, x0, x0)
    jal  ra, getmask
    CHECK 3, s3, 0xFF
    // 4: VPOP and VELSE on an empty stack do nothing
    SIMT(0x00, x0, a3, x0)
    SIMT(0x33, x0, x0, x0)
    SIMT(0x32, x0, x0, x0)
    jal  ra, getmask
    CHECK 4, s3, 0x55
    // 5: a fifth push changes the mask but saves nothing
    SIMT(0x31, x0, a5, x0)
    SIMT(0x31, x0, a1, x0)
    SIMT(0x31, x0, a2, x0)
    SIMT(0x31, x0, a3, x0)
    SIMT(0x31, x0, a4, x0)
    jal  ra, getmask
    CHECK 5, s3, 0x01                            // and the VPOP in getmask
    jal  ra, getmask
    CHECK 5, s3, 0x33
    SIMT(0x33, x0, x0, x0)
    SIMT(0x33, x0, x0, x0)
    SIMT(0x33, x0, x0, x0)
    // 6: codes that do not exist trap, with the instruction in mtval, and change nothing
    SIMT(0x00, x0, a5, x0)
    li   a1, 5
    SIMT(0x01, s2, a1, x0)
    li   a0, 77
    TRAPS 6, 2, 0x2015190b, .insn r 0x0B, 1, 0x10, s2, a0, x1
    TRAPS 6, 2, 0x0005490b, .insn r 0x0B, 4, 0x00, s2, a0, x0       // would be VSETMASK 77
    TRAPS 6, 2, 0x0205290b, .insn r 0x0B, 2, 0x01, s2, a0, x0       // would be VBCAST 77
    TRAPS 6, 2, 0x0605090b, .insn r 0x0B, 0, 0x03, s2, a0, x0
    TRAPS 6, 2, 0x2e05090b, .insn r 0x0B, 0, 0x17, s2, a0, x0
    TRAPS 6, 2, 0x4605090b, .insn r 0x0B, 0, 0x23, s2, a0, x0
    TRAPS 6, 2, 0x6805090b, .insn r 0x0B, 0, 0x34, s2, a0, x0
    TRAPS 6, 2, 0x2005190b, .insn r 0x0B, 1, 0x10, s2, a0, x0
    CHECK 6, s2, 5
    SIMT(0x20, a1, s2, x0)                       // all eight lanes
    CHECK 6, a1, 40
    jal  ra, getmask
    CHECK 6, s3, 0xFF
    // 7: vector instructions and their CSRs do not exist, mstatus.VS reads 0
    TRAPS 7, 2, 0x02208357, .word 0x02208357     // vadd.vv v6, v2, v1
    TRAPS 7, 2, 0xc2002573, csrr a0, 0xC20       // vl
    li   t0, 0x600
    csrs mstatus, t0
    csrr t1, mstatus
    and  t1, t1, t0
    CHECK 7, t1, 0
    // 8: other instructions that do not exist, and misaligned atomics, trap; misaligned loads and stores work
    TRAPS 8, 2, 0x0000707f, .word 0x0000707f
    li   a1, 0x80000002
    TRAPS 8, 2, 0x5c002573, csrr a0, 0x5C0
    li   a2, 0x80000000
    li   a3, 0x11223344
    sw   a3, 0(a2)
    TRAPS 8, 6, 0x80000002, amoadd.w a0, a0, (a1)
    lw   a4, 0(a2)
    CHECK 8, a4, 0x11223344
    sw   a4, 3(a2)
    lw   a4, 3(a2)
    CHECK 8, a4, 0x11223344
    li   t6, 1
fail:
    li   t0, 0x20000000
    sw   t6, 0(t0)
1:  j    1b
getmask:                                         // s3 = active mask. VLT against the largest value takes every active lane;
    li   s11, 0x7FFFFFFF                         // with a full stack VPOP then restores another mask, so the mask is set again
    SIMT(0x30, s3, x0, s11)
    SIMT(0x33, x0, x0, x0)
    ret
    .balign 4
trap:
    addi s5, s5, 1
    csrr s6, mcause
    csrr s7, mtval
    csrr t4, mepc
    addi t4, t4, 4
    csrw mepc, t4
    mret
