/* Low ELF envelope converted to ELF32/EM_386 only after its native
 * 64-bit code has been linked. The Multiboot entry stays below 2 MiB. */
OUTPUT_ARCH(i386:x86-64)
ENTRY(amd64_bios_start)
PHDRS {
    text PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
}
SECTIONS {
    . = 0x100000;
    __bios_code_base = .;
    .text : { KEEP(*(.multiboot)) *(.text.boot) *(.text .text.*) *(.rodata .rodata.*) } :text
    . = ALIGN(4096);
    __bios_code_end = .;
    __bios_data_base = .;
    .data : { *(.data .data.*) } :data
    . = ALIGN(4096);
    __bios_bss_start = .;
    .bss : { *(.bss .bss.*) *(COMMON) } :data
    . = ALIGN(4096);
    __bios_bss_end = .;
    __bios_data_end = .;
    /DISCARD/ : { *(.eh_frame*) *(.note*) *(.comment*) }
    ASSERT(__bios_code_end <= 0x200000, "BIOS shim text outside its temporary 4 KiB permissions")
    ASSERT(__bios_data_end < 0x10000000, "BIOS shim exceeds low memory window")
}
