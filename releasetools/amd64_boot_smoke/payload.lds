/* One bounded executable segment; no relocations or writable data. */
OUTPUT_FORMAT(elf64-x86-64)
OUTPUT_ARCH(i386:x86-64)
ENTRY(payload_entry)
PHDRS { payload PT_LOAD FLAGS(5); }
SECTIONS {
    . = 0x1000;
    .text : { *(.text*) *(.rodata*) } :payload
    /DISCARD/ : { *(.note*) *(.comment*) *(.eh_frame*) }
    ASSERT(SIZEOF(.text) <= 4096, "payload exceeds one page")
}
