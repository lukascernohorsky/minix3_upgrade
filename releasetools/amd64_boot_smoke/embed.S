/* Build embeds only the known local smoke ELF, never an external image. */
    .section .rodata.smoke_payload,"a",@progbits
    .balign 8
    .global smoke_payload_start
    .global smoke_payload_end
smoke_payload_start:
    .incbin PAYLOAD_FILE
smoke_payload_end:
    .section .note.GNU-stack,"",@progbits
