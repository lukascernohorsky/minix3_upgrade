OUTPUT_FORMAT(elf64-x86-64)
ENTRY(_start)
PHDRS { image PT_LOAD FLAGS(5); }
SECTIONS {
    . = 0x1000;
    .text : { KEEP(*(.start)) *(.text*) *(.rodata*) } :image
    .data : { *(.data*) *(.bss*) *(COMMON) } :image
    /DISCARD/ : { *(.note*) *(.comment*) *(.eh_frame*) }
    ASSERT(_start == 0x1000 && SIZEOF(.text) <= 4096, "bad user entry or size")
    ASSERT(SIZEOF(.data) == 0, "user modules must be RX only")
}
