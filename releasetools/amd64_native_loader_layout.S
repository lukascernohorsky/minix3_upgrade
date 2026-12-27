.text
.globl amd64_native_kernel_entry
.type amd64_native_kernel_entry,@function
amd64_native_kernel_entry:
  nop
  ret
.size amd64_native_kernel_entry,.-amd64_native_kernel_entry
.section .rodata
  .asciz "native linker fixture"
.data
  .quad 0x123456789abcdef0
.bss
  .space 8192
.section .note.GNU-stack,"",@progbits
