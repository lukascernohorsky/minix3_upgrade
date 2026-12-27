/* Loader clears the entire reservation. Only the executable prefix is RX. */
OUTPUT_FORMAT(elf64-x86-64)
OUTPUT_ARCH(i386:x86-64)
ENTRY(amd64_bootstrap_start)
PHDRS { payload PT_LOAD FLAGS(5); }
SECTIONS {
    . = 0x1000;
    .text : { *(.text*) *(.rodata*) } :payload
    .data : { *(.data*) *(.sdata*) } :payload
    .bss (ADDR(.text) + 32768) (NOLOAD) : { *(.bss*) *(COMMON) *(.usermapped) } :NONE
    /DISCARD/ : { *(.note*) *(.comment*) *(.eh_frame*) }
    ASSERT(SIZEOF(.text) <= 32768, "pair payload exceeds eight pages")
    ASSERT(SIZEOF(.data) == 0, "experimental payload has writable data")
    ASSERT(SIZEOF(.bss) <= 120 * 4096, "kernel tables exceed EFI reservation")
}
