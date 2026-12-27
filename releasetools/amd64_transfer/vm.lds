ENTRY(_start)
PHDRS {
    rx PT_LOAD FLAGS(5);
    rw PT_LOAD FLAGS(6);
}
SECTIONS {
    . = 0x20000000;
    .text : { *(.text) } :rx
    . = 0x20002000;
    .data : { *(.data) } :rw
    .bss : { *(.bss) } :rw
}
