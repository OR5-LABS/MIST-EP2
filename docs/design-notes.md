# MIST-EP2 design notes

The scalar core is the MIST-ES core with atomics; the SIMT unit is a module of its own. The instructions are described at the end of
this document.

## Scalar core

`shared/mist_es/rtl/mist_es_core.sv`: one instruction at a time, a fetch and an execute cycle for most instructions. Memories are
synchronous: address in one cycle, data in the next. Interrupts are taken between instructions.

## SIMT unit

An instruction with the custom-0 opcode takes the core from its execute state to `S_VEC`, where it waits for the unit. The unit works
from registers: the instruction, `x[rs1]` and `x[rs2]`.

| Step | Work |
| :---: | :--- |
| 1 | Decode; read two registers in each of the lanes 1 to 7. Lane 0 uses the two scalar operands |
| 2 | Operate; the core gets the result of lane 0, or the trap. Products and the first sums go to registers |
| 3 | `VMUL` and `VREDSUM` only: the core gets the result |

The lanes 1 to 7 are written in the cycle after the last step, before the next instruction can read them.

| Instruction | Clock cycles |
| :--- | :---: |
| Scalar, most / load / multiply | 2 / 3 / 4 |
| SIMT, except the two below | 4 |
| `VMUL`, `VREDSUM` | 5 |

- **Lane registers:** two copies of 32 × 32 bits for each lane, in a form that fits the memory blocks of FPGAs.
- **Multipliers:** one for each lane, low 32 bits of the product.
- **Mask and stack:** reset to no active lanes and an empty stack, so a program starts with `VSETMASK`.
- **Traps:** an undefined code is found before anything is written. `mstatus.VS` reads 0,
  and RVV instructions and their CSRs are illegal instructions. `misa.X` shows the custom instructions.
- **Task switch:** software can save the lane registers with `VLANERD`, the mask with `VLT` and the stack with `VPOP`.

## SIMT instructions

R-type, opcode custom-0 (`0x0B`), `funct3` = 0. `reg[r]` is register `r` of a lane. For lane 0 that is `x[r]`; the other lanes
have 32 registers of their own, and their register 0 is an ordinary register. Only active lanes are written.

| funct7 | Instruction | Operation |
| :---: | :--- | :--- |
| `0x00` | `VSETMASK rs1` | active mask = `x[rs1][7:0]` |
| `0x01` | `VBCAST rd, rs1` | `reg[rd] = x[rs1]` |
| `0x02` | `VLANEW rd, rs1, rs2` | lane `x[rs2][2:0]`: `reg[rd] = x[rs1]`, also if that lane is not active |
| `0x10` – `0x14` | `VADD`, `VSUB`, `VAND`, `VOR`, `VXOR rd, rs1, rs2` | `reg[rd] = reg[rs1] op reg[rs2]` |
| `0x15` | `VSLL rd, rs1, rs2` | `reg[rd] = reg[rs1] << reg[rs2][4:0]` |
| `0x16` | `VMUL rd, rs1, rs2` | `reg[rd] = reg[rs1] * reg[rs2]`, low 32 bits |
| `0x20` | `VREDSUM rd, rs1` | `x[rd]` = sum of `reg[rs1]` of the active lanes |
| `0x21` | `VLANERD rd, rs1, rs2` | `x[rd] = reg[rs1]` of lane `x[rs2][2:0]` |
| `0x22` | `VSHFLDN rd, rs1, rs2` | `reg[rd] = reg[rs1]` of the lane `x[rs2][2:0]` higher; of the lane itself if there is none |
| `0x30` | `VLT rd, rs1, rs2` | push the mask; `x[rd]` and the mask = active lanes with `reg[rs1] < x[rs2]`, signed |
| `0x31` | `VPUSH rs1` | push the mask; mask = `x[rs1][7:0]` |
| `0x32` | `VELSE` | mask = top of the stack without the lanes that are active now |
| `0x33` | `VPOP` | mask = top of the stack, and remove it |

No lane is active after reset. The stack holds four masks: a fifth `VPUSH` or `VLT` changes the mask and leaves the stack as it is. `VELSE` and
`VPOP` on an empty stack leave the mask as it is. All other codes are illegal instructions. Programs use these instructions with `.insn`:
see [programs/mist_ep2_simt8.S](../programs/mist_ep2_simt8.S).

## Memory map of the test SoC

The SoC sets the addresses. The small SoC for the tests, `rtl/mist_ep2_soc.sv`, uses these:

| Address | Description |
| :--- | :--- |
| `0x0000_0000` | Program memory, 32 KB |
| `0x1000_0004` | Capability word, read-only: `0x5355_0001` |
| `0x2000_0000` | `tohost`: end of a test |
| `0x8000_0000` | Data memory, 32 KB |
