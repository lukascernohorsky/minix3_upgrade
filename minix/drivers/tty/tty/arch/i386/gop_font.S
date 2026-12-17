/*
 * TTY uses the first 4096 bytes (256 8x16 glyphs). The MINIX cross
 * assembler accepts only the filename operand of .incbin.
 */
	.section .rodata
	.globl gop_cp437
	.type gop_cp437, @object
gop_cp437:
	.incbin GOP_FONT_FILE
	.size gop_cp437, . - gop_cp437
	.section .note.GNU-stack,"",@progbits
