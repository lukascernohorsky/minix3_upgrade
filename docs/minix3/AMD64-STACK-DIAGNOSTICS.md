# Native AMD64 bounded stack diagnostics

This continues the kernel import work in #553. It supplies the existing common
`util_stacktrace` and `proc_stacktrace` interfaces through native production
code. Both IPC payload profiles now leave 24 strong relocatable imports
instead of 26. Two are final-link script definitions, not missing functions.

The frame walker uses pointer-width words, the exclusive bounds of one
recognized stack, increasing aligned frame links, the expected address range
and a 32-frame cap. The loader stack is recorded only after the existing
trusted handoff is successfully validated and published. The native BSP also
recognizes its own ring-zero and emergency stacks. It never follows a link
into an unrelated stack. This implementation applies to the pinned native
UP bootstrap; a future retirement of the loader stack must retire its
diagnostic registration too. If a frame chain is absent because frame pointers
were omitted, the trace stops; incomplete output is explicit.

For a user process, the saved native PC and frame are used and the ordinary
checked `data_copy` path remains authoritative. No new address-space access,
grant or copy permission is introduced. In particular, if the restricted
bootstrap copy path refuses a read, the trace reports that the stack is
unavailable. The kernel does not directly dereference user frames.

Both host-model ELF64 core and actual NBMake support archive checks pass for
56/120-byte payload configurations: the 20-member archive resolves 21 of
45 imports. Existing diagnostics, timers, scheduler and process initialization
tests pass. Eleven ordinary synthetic frame-walker checks cover full-width
addresses, frame order, complete frame bounds, reader refusal and finite
trace length. The actual native pre-entry test verifies that the loader stack
is unavailable before successful handoff, published with its exact bounds
afterward, and not selected outside those bounds; both profiles pass.

No native guest execution or complete kernel link is claimed. The existing
full-link guard remains active.

Reproduce using the current SDKs and real NBMake:

    NBMAKE=/path/to/nbmake sh releasetools/test_amd64_kernel_core.sh /path/to/sdk-56
    NBMAKE=/path/to/nbmake sh releasetools/test_amd64_kernel_core.sh /path/to/sdk-120
    sh releasetools/test_x86_initial_vm_boot.sh /path/to/sdk-56
    sh releasetools/test_x86_initial_vm_boot.sh /path/to/sdk-120
