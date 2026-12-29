# i386 PM wait and CPU accounting regression

[Czech](PM-WAIT-TEST.cs.md)

The shared process manager must distinguish a wait for any child (`-1`)
from a wait for the caller's process group (`0`), including process group
1. Immediate lookup and the deferred wait use the same normalized match.
Normal exit status is an unsigned byte; the conventional wait status
retains exit values 128 and 255 and the signal/core flag. The change
preserves i386 process record size and offsets and does not change parent
or tracer authorization, VFS cleanup, IPC layout or kernel behavior.
CPU time conversion widens the tick multiplication before division so
ordinary processes running more than 4294 ticks do not report wrapped time.

From the source root, with the matching staged MINIX i386 headers:

```sh
sh releasetools/test_i386_pm_wait.sh /path/to/i386/include
```

This compiles forkexit, signal, trace, utility and both test fixtures into
six actual ELF32 i386 objects and verifies their ELF class and machine.
The staging must correspond to the build's normal compact IPC profile.
Optionally, on a host capable of ELF64 linking, supply the matching compact
MINIX ELF64 header staging as a second argument to execute the two isolated
LP64 bookkeeping models. These exercise the actual shared PM routines:
wait selection, normal exit status, deferred matching, one-time accounting,
pending VFS bookkeeping, and CPU-time conversion, with no external system
services. The fixtures cannot stand in for native PM execution. A successful
compile or model check is not a successful installed-system or QEMU boot.

Local validation on the i386 candidate checked the six ELF32 objects,
unchanged process record layout (416 bytes), and both LP64 bookkeeping
fixtures. Native ELF32 execution was unavailable on the test host. The full
i386 CI and physical testing remain separate and were not performed.
