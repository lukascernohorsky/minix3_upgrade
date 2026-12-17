/* The first 4096 bytes of MINIX's existing CP437 font are 256 8x16 glyphs. */
	.section .rodata
	.globl gop_cp437
	.type gop_cp437, @object
gop_cp437:
	.incbin "etc/fonts/cp437.fnt", 0, 4096
	.size gop_cp437, . - gop_cp437
	.section .note.GNU-stack,"",@progbits
