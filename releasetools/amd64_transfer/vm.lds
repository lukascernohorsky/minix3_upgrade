ENTRY(_start)
PHDRS {
    rx PT_LOAD FLAGS(5);
    rw PT_LOAD FLAGS(6);
}
SECTIONS {
    . = 0x20000000;
    .text : { *(.text.start) *(.text .text.*) *(.rodata .rodata.*) } :rx
    ASSERT(SIZEOF(.text) <= 0xf000, "keep an unmapped guard before VM data")
    . = 0x20010000;
    .data : { *(.data .data.*) } :rw
    .bss : { *(.bss .bss.*) *(COMMON) } :rw
    _end = .;
}
