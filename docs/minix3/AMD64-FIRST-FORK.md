# Native AMD64 first fork candidate

[Česky](AMD64-FIRST-FORK.cs.md)

The normal early INIT fork uses an eager private copy of the parent's
mapped pages. VM prepares a detached tree and independently owned
region metadata, then submits a bounded manifest tied to PM's current
fork request. The kernel checks the copied page identities, permissions,
complete parent inventory, stack and IPC reply buffer. It constructs and
validates a separate inactive root before invoking the existing kernel
fork handler under VM's normal SYS_FORK authorization.

The child retains normal user privileges and the copied CPU/FPU/TLS
context. PM, VFS and SCHED must complete their usual fork transaction;
the kernel does not make the child runnable directly. The qualification
requires separate code, stack and IPC reply frames, a distinct root,
successful VFS fork, positive parent PID, zero child reply and a real
subsequent IPC request from the child. The previous detached-clone
diagnostic remains separately selectable.

This is an isolated AMD64 development candidate, not an installed
system or a completed general fork/exec implementation. Recursive
fork, COW, dynamic region changes, full exec, exit/reaping and frame
reuse remain outside this milestone. i386 and the qualified stable
branch are unchanged. Static kernel, service and firmware links are
not proof of guest execution; require the dedicated QEMU workflow.
