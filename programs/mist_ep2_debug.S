# ============================================================================
# mist_ep2_debug.S — tiny program for the MIST-EP2 RISC-V Debug-Module testbench.
#
# The TB (tb_mist_ep2_debug.sv) drives mist_ep2_core's debug hooks directly:
#   * lets the program spin in `loop`, incrementing x5 (t0) each pass,
#   * asserts haltreq mid-run  -> core parks in debug mode (dpc inside loop),
#   * abstract-READs x5        -> confirms a sane, nonzero counter value,
#   * abstract-WRITEs a sentinel into x6 (t1),
#   * resumes                  -> the loop's exit test (x5 >= LIMIT) eventually
#     fires; the exit path STORES x6 to DRAM[0]. Because the debugger wrote x6,
#     the stored word is the debug-written sentinel, proving the written value
#     is truly in effect after resume.
#
# Register map:
#   t0 (x5)  : loop counter (0,1,2,... incrementing) — the GPR the TB READS.
#   t1 (x6)  : payload the exit path stores to DRAM[0] — the GPR the TB WRITES.
#   t2 (x7)  : loop limit.
#   t3 (x28) : DRAM base pointer (0x8000_0000).
# ============================================================================
    .section .text.init, "ax"
    .globl _start
_start:
    li   sp, 0x80008000
    li   t0, 0                  # x5  counter = 0
    li   t1, 0x11111111         # x6  default payload (overwritten by debugger)
    li   t2, 2000               # x7  loop limit (large enough to halt mid-loop)
    li   t3, 0x80000000         # x28 DRAM base

loop:
    addi t0, t0, 1              # counter++
    blt  t0, t2, loop          # spin until counter >= limit

# exit path: store the payload (t1) to DRAM[0]. The TB will have overwritten
# t1 via an abstract WRITE while halted, so the stored word is the sentinel.
    sw   t1, 0(t3)             # DRAM[0] <- x6
    li   a0, 1
    li   a1, 0x20000000        # tohost
    sw   a0, 0(a1)             # tohost <- 1 (done marker)

done:
    j    done
