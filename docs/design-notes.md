# MIST-EP2 design notes

These notes describe what `rtl/mist_ep2_core.sv` and `rtl/mist_ep2_soc.sv` actually
implement. Where they disagree with the code, the code and the tests are
authoritative.

## Control FSM

MIST-EP2 is not pipelined. One instruction is in flight at a time and a small FSM
walks it through its beats:

| State | What happens |
|---|---|
| `S_FETCH` | latch `pc` into `pc_q`; decompress the halfword at `pc`. A 16-bit instruction is expanded and `instr_len` becomes 2; an aligned 32-bit word is taken whole with `instr_len` 4; a 32-bit instruction straddling two words goes to `S_FETCH2` |
| `S_FETCH2` | fetch the next word and assemble the high half of a straddling instruction |
| `S_EXEC` | single-cycle work (ALU, branch, aligned load/store, SIMT ops) commits here |
| `S_MEM2` | second bus beat of a misaligned load/store; commits here |
| `S_MDWAIT` | wait for `three_sipp_esr_muldiv` to raise `done`, then commit |
| `S_AMO_LD` / `S_AMO_ST` | read beat and write-back beat of `LR.W` / `SC.W` / `AMO*.W` |
| `S_DEBUG` | only under `-DRISCV_DEBUG`: parked in debug mode servicing abstract GPR accesses |

Every path funnels through one `commit()` task, which updates the PC, performs
the scalar writeback, performs the per-lane vector writes, and drives both the
retire trace and the RVFI channel. That is why exactly one instruction retires
per `rvfi_valid` and why a single in-order RVFI channel is complete.

## SIMT execute stage

`N_LANES = 8` `mist_ep2_lane` instances are purely combinational and all run the
same decoded `vop` on their own operands each cycle. Lane 0's "vector register
file" *is* the architectural `xregs`, so a broadcast moves a scalar into the
lanes and a reduction moves a vector result back into a scalar. Lanes 1..7 have
private `vregs[lane][0:31]`.

`lanemask` predicates commits: a lane writes its result only when its bit is
set. That includes lane 0 — a masked-off lane 0 must not write `x[rd]`, which
is what the `(F)` block of `programs/mist_ep2_simt8.S` checks.

Divergence uses a depth-4 mask stack. `VLT` pushes the current mask and narrows
it to the lanes below the threshold; `VELSE` activates `parent & ~current`;
`VPOP` restores the parent and pops. The stack saturates: a 5th nested push
changes the mask without saving the parent, so that nesting level cannot
reconverge correctly (see README, Known limitations).

## Memory

`mist_ep2_soc` maps IMEM at 0, a read-only capability-ID window at `0x1000_0000`,
the tohost verdict word at `0x2000_0000` and DRAM at `0x8000_0000`. The data
port can read IMEM but not write it.

Misaligned data accesses are handled in hardware. `be_win` is an 8-byte
byte-enable window shifted by the effective address offset: beat 0 drives
`be_win[3:0]` at the aligned base word, beat 1 (`S_MEM2`) drives `be_win[7:4]`
at base+4. Loads reassemble `{word1, word0} >> off*8` and then width-extract.
The same `be_win[3:0]` is what the RVFI port reports as `mem_rmask`/`mem_wmask`,
so the reported mask always names the bytes of the base word the access really
touches.

`tb/mist_ep2_isa_soc.sv` is a second, test-only SoC around the same core: one
unified read/write RAM from 0 plus the same tohost word. The official
riscv-tests keep code and data in one writable image, which `mist_ep2_soc` cannot
host.

## What is not there

No CSRs, no traps, no interrupts, no privilege levels, no MMU, no caches. The
SYSTEM opcode is decoded as a NOP, and so is any unrecognised encoding. See the
README's Known limitations for the consequences.
