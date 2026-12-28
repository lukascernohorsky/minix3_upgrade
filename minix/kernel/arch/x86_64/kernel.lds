/* Native high-half AMD64 kernel. The loader allocates physical PT_LOAD
 * backing independently; p_paddr is not a request for identity mapping. */
OUTPUT_ARCH(i386:x86-64)
ENTRY(amd64_native_kernel_entry)
PHDRS {
    rx PT_LOAD FLAGS(5);
    ro PT_LOAD FLAGS(4);
    rw PT_LOAD FLAGS(6);
}
SECTIONS {
    . = 0xffffffff80000000;
    _kern_vir_base = .;
    .text ALIGN(4096) : { *(.text .text.*) } :rx
    . = ALIGN(4096);
    .rodata : { *(.rodata .rodata.* .note.*) } :ro
    . = ALIGN(4096);
    .data : { *(.data .data.* .sdata .sdata.*) } :rw
    . = ALIGN(4096);
    usermapped_start = .;
    .usermapped_glo : { KEEP(*(.usermapped_glo)) } :rw
    . = ALIGN(4096);
    usermapped_nonglo_start = .;
    .usermapped : { KEEP(*(.usermapped)) } :rw
    . = ALIGN(4096);
    usermapped_end = .;
    .bss : { *(.bss .bss.* .sbss .sbss.*) *(COMMON) } :rw
    . = ALIGN(4096);
    _end = .;
    _kern_size = _end - _kern_vir_base;
    /DISCARD/ : { *(.comment) *(.eh_frame*) }
    ASSERT(SIZEOF(.usermapped_glo) == 0, "native usermapped code is not supported")
    ASSERT(SIZEOF(.usermapped) <= 4096, "native public info exceeds one dedicated page")
    ASSERT(_kern_size <= 0x10000000, "native kernel exceeds loader window")
    ASSERT(SIZEOF(.text) > 0 && SIZEOF(.rodata) > 0 && SIZEOF(.data) + SIZEOF(.bss) > 0, "native kernel requires RX/R/RW segments")
}
