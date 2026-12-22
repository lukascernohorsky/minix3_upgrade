#!/usr/bin/env python3
"""Select a MINIX build target without confusing firmware and kernel bitness."""
import argparse
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
ALIASES = {"32": "i386", "i386": "i386", "64": "amd64",
           "amd64": "amd64", "x86_64": "amd64"}
TARGETS = {
    "i386": {"bits": 32, "machine": "i386", "machine_arch": "i386",
             "toolchain": "i586-elf32-minix", "image_prefix": "minix_x86",
             "release_enabled": True},
    "amd64": {"bits": 64, "machine": "amd64", "machine_arch": "x86_64",
              # Planned naming, never passed to an unqualified toolchain.
              "toolchain": "x86_64-elf64-minix", "image_prefix": "minix_x86_64",
              "release_enabled": False},
}


def missing_port_components(source, target):
    arch = target["machine_arch"]
    machine = target["machine"]
    required = (
        f"minix/kernel/arch/{arch}/Makefile.inc",
        f"minix/kernel/arch/{arch}/kernel.lds",
        f"minix/servers/vm/arch/{arch}/Makefile.inc",
        f"minix/servers/vm/arch/{arch}/pagetable.h",
        f"minix/include/arch/{arch}/include/ipcconst.h",
        f"minix/include/arch/{arch}/include/stackframe.h",
        f"minix/lib/libsys/arch/{arch}/Makefile.inc",
        f"minix/lib/libc/arch/{arch}/Makefile.inc",
        f"sys/arch/{machine}/include",
    )
    missing = [item for item in required if not (source / item).exists()]
    if not target["release_enabled"]:
        # Adding placeholder directories must never enable a release. The
        # qualification switch is changed only after the native ABI, kernel,
        # VM, bootloader and release/image acceptance tests exist and pass.
        missing.extend((
            "qualified ELF64 MINIX compiler/linker target and userland ABI",
            "native 64-bit IPC ABI and long-mode startup",
            "64-bit VM page tables, exception/syscall entry and services",
            "native ELF64 boot, installation and independent CI acceptance",
        ))
    return missing


def make_plan(source, build_root, requested, phase, jobs, smp):
    target = TARGETS[ALIASES[requested]]
    obj = build_root.resolve() / f"obj.{target['machine']}"
    dest = obj / f"destdir.{target['machine']}"
    release = obj / "releasedir"
    # Preserve the tooldir default under the architecture-specific objdir.
    command = [
        "sh", str(source / "build.sh"), "-O", str(obj),
        "-D", str(dest), "-R", str(release),
        "-m", target["machine"], "-a", target["machine_arch"],
        "-j", str(jobs), "-U", "-u",
        "-V", "USE_JEMALLOC=no", "-V", "HAVE_GOLD=no",
    ]
    if smp:
        command += ["-V", "CONFIG_SMP=yes", "-V", "CONFIG_MAX_CPUS=8"]
    command.append(phase)
    missing = missing_port_components(source, target)
    return dict(target, objdir=str(obj), destdir=str(dest),
                releasedir=str(release), command=command,
                ready=not missing, blockers=missing)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--arch", choices=tuple(ALIASES),
                        help="32/i386 or 64/amd64/x86_64 (default 32)")
    parser.add_argument("--phase", choices=("tools", "release"), default="release")
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--smp", action="store_true", help="enable extended SMP build")
    parser.add_argument("--build-root", type=Path, default=ROOT.parent,
                        help="parent of separate obj.i386 and obj.amd64 directories")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="check port readiness only")
    mode.add_argument("--plan", action="store_true", help="print JSON build plan only")
    args = parser.parse_args(argv)
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    requested = args.arch
    if requested is None and sys.stdin.isatty() and not (args.check or args.plan):
        requested = input("MINIX build target [32/64] (default 32): ").strip() or "32"
        if requested not in ALIASES:
            parser.error("choose 32 or 64")
    requested = requested or "32"
    plan = make_plan(ROOT, args.build_root, requested, args.phase, args.jobs, args.smp)

    if args.plan:
        print(json.dumps(plan, indent=2))
    else:
        print(f"MINIX target: {plan['machine']} / {plan['machine_arch']} "
              f"({plan['bits']} bit kernel and userland)", flush=True)
        if not plan["ready"]:
            print("Target is not ready; no build or image was started.", file=sys.stderr)
            for blocker in plan["blockers"]:
                print(f"  - {blocker}", file=sys.stderr)
        elif not args.check:
            print(shlex.join(plan["command"]), flush=True)
    if not plan["ready"]:
        return 2
    if args.plan or args.check:
        return 0
    # Invoke build.sh only after readiness has been established. No fallback
    # to i386 is possible if the user selected native 64-bit.
    return subprocess.call(plan["command"], cwd=ROOT, env=os.environ.copy())


if __name__ == "__main__":
    sys.exit(main())
