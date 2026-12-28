# MIST-EP2 design notes

The scalar core is the MIST-ES core with atomics; the SIMT unit is a module of its own. The instructions are described in the
[README](../README.md).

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
| SIMT, except the two below | @@C1@@ |
| `VMUL`, `VREDSUM` | @@C2@@ |

- **Lane registers:** two copies of 32 × 32 bits for each lane, in a form that fits the memory blocks of FPGAs.
- **Multipliers:** one for each lane, low 32 bits of the product.
- **Mask and stack:** reset to no active lanes and an empty stack, so a program starts with `VSETMASK`.
- **Traps:** a code that does not exist is found before anything is written. The unit has no vector state of RVV: `mstatus.VS` reads 0,
  and vector instructions and their CSRs are illegal. `misa.X` shows the custom instructions.
- **Task switch:** software can save the lane registers with `VLANERD`, the mask with `VLT` and the stack with `VPOP`.
