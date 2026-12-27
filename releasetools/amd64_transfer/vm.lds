ENTRY(_start)
PHDRS {
    rx PT_LOAD FLAGS(5);
    rw PT_LOAD FLAGS(6);
}
SECTIONS {
    . = 0x20000000;
    .text : { *(.text.start) *(.text .text.*) *(.rodata .rodata.*) } :rx
    . = 0x20010000;
    .data : { *(.data .data.*) } :rw
    .bss : { *(.bss .bss.*) *(COMMON) } :rw
}
