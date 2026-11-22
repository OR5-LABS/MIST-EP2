/* link.ld — MIST-EP2 compliance link script (OR5 Labs original, MIT).
   Everything lands contiguously from 0x0 into mist_ep2_isa_soc's single unified
   RAM, because the official riscv-tests keep their code and their data in one
   writable image and MIST-EP2 resets its PC to 0. */
OUTPUT_ARCH(riscv)
ENTRY(_start)
SECTIONS {
  . = 0x0;
  .text.init : { *(.text.init) }
  .text      : { *(.text) *(.text.*) }
  .rodata    : { *(.rodata) *(.rodata.*) *(.srodata*) }
  . = ALIGN(8);
  .data      : { *(.data) *(.data.*) *(.sdata*) *(.sdata.*) }
  .bss       : { *(.bss) *(.bss.*) *(.sbss*) *(COMMON) }
  . = ALIGN(8);
  _end = .;
}
