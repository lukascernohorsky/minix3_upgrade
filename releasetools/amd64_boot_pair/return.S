/* The single-CPU dispatcher validates the selected kernel-owned frame
 * immediately before this tail jump. No asynchronous scheduling here. */
.text
.global minix_amd64_return_checked_frame
minix_amd64_return_checked_frame:
    jmp minix_amd64_iret_frame
.section .note.GNU-stack,"",@progbits
