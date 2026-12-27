.section .rodata.modules,"a",@progbits
.globl echo_begin,echo_end,console_begin,console_end
.hidden echo_begin,echo_end,console_begin,console_end
echo_begin:
.incbin "echo.bin"
echo_end:
console_begin:
.incbin "console.bin"
console_end:
.section .note.GNU-stack,"",@progbits
