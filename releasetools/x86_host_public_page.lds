/* Host-only executable layout for the actual native public objects.
 * Mirror the production linker's page isolation, without high-half VMAs. */
SECTIONS {
    .usermapped ALIGN(4096) : {
        usermapped_nonglo_start = .;
        KEEP(*(.usermapped))
        . = ALIGN(4096);
        usermapped_end = .;
    }
}
INSERT AFTER .data;
ASSERT(usermapped_end - usermapped_nonglo_start == 4096,
    "host public info must occupy one page")
