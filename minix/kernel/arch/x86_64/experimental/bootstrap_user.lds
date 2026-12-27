/* One bounded executable segment; no relocations or writable data. */
OUTPUT_FORMAT(elf64-x86-64)
OUTPUT_ARCH(i386:x86-64)
ENTRY(amd64_bootstrap_start)
PHDRS { payload PT_LOAD FLAGS(5); }
SECTIONS {
    . = 0x1000;
    .text : { *(.text*) *(.rodata*) } :payload
    .data : { *(.data*) *(.sdata*) } :payload
    .bss : { *(.bss*) *(COMMON) } :payload
    /DISCARD/ : { *(.note*) *(.comment*) *(.eh_frame*) }
    ASSERT(SIZEOF(.text) <= 8192, "native user-mode payload exceeds two pages")
    ASSERT(SIZEOF(.data) == 0, "experimental payload has writable data")
    ASSERT(SIZEOF(.bss) == 0, "experimental payload has writable BSS")
}
