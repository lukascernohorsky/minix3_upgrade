# Native AMD64 static exec staging

[Česky](AMD64-EXEC-STAGE.cs.md)

The first fork candidate is extended with the inherited, independently
copied initial heap reserve and request-scoped signal action and exec
input transfers. VFS retains normal pathname and execute-permission
checks, then grants read-only access to the exact static executable file
and the already copied caller frame. The native VM loader validates the
64-bit ELF, argument/environment vector, ps_strings, static auxiliary
area and memory bounds before allocating an entirely detached image.
Code is RX, readonly data is R/NX, data and stack are RW/NX. Short reads,
invalid frames and failed allocations are errors, never partial success.

The dedicated exec-stage profile requires the actual child IPC request,
VFS forwarding, VM stage and returned ENOTSUP, with the old kernel root
still admitted and unchanged. VM releases the staged pages; this is
**not** successful execve. A later milestone must retain the validated
image, atomically replace the old root, preserve process identity and
valid credentials, close the requested descriptors through VFS,
complete the PM exec transaction and begin real shell execution.
Set-ID and dynamic linker cases are not qualified by this stage.

The older host fixtures link the real fork handler only when needed;
focused boot tests keep their original assertions and do not simulate
a successful guest execution.

The next candidate also adds an internal, inactive-root replacement
primitive. It validates expected old root identity and a disjoint new
root's complete manifest before publishing metadata, preserving process
registers and inhibit flags. Host tests prove rejection leaves the old
root intact and successful replacement exposes independent new leaves;
no active process or CPU root is switched by that unit test. The actual
VFS stat/read wrappers now use direct grants for VFS-owned pinned buffers,
without changing foreign-buffer grant ownership or retry behavior.
