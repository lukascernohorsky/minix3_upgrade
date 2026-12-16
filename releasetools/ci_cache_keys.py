#!/usr/bin/env python3
"""Conservative source identities for MINIX CI caches."""
import hashlib
import subprocess
import sys

# These three host-side harnesses are not compiled into the guest.
RUNTIME_ONLY = frozenset({
    b"releasetools/test_minix_accounts.py",
    b"releasetools/test_minix_bios.py",
    b"releasetools/test_minix_uefi.py",
})
# Previously audited target-only inputs for host tools.
TARGET_ONLY = frozenset({
    b"minix/drivers/clock/readclock/readclock.c",
    b"minix/commands/readclock/readclock.c",
    b"etc/rc.minix", b"etc/rc.cd", b"etc/rc.subr",
    b"etc/rc.d/minixrc", b"etc/usr/rc",
})


def digest(tree, exclusions):
    h = hashlib.sha256()
    for entry in tree.split(b"\0"):
        if entry:
            _, path = entry.split(b"\t", 1)
            if path not in exclusions:
                h.update(entry + b"\0")
    return h.hexdigest()


def keys(tree):
    return digest(tree, RUNTIME_ONLY | TARGET_ONLY), digest(tree, RUNTIME_ONLY)


def self_test():
    def entry(path, version):
        return b"100644 blob " + version + b"\t" + path + b"\0"
    guest = b"usr.sbin/pwd_mkdb/pwd_mkdb.c"
    runtime = b"releasetools/test_minix_accounts.py"
    target = b"etc/rc.minix"
    for path in (guest, b".github/workflows/minix-e2e.yml", b"sys/sys/types.h", b"releasetools/x86_hdimage.sh"):
        assert keys(entry(path, b"a"))[0] != keys(entry(path, b"b"))[0]
        assert keys(entry(path, b"a"))[1] != keys(entry(path, b"b"))[1]
    assert keys(entry(runtime, b"a")) == keys(entry(runtime, b"b"))
    a, b = keys(entry(target, b"a")), keys(entry(target, b"b"))
    assert a[0] == b[0] and a[1] != b[1]
    assert keys(entry(guest, b"a")) != keys(b"")
    print("Exact cache identity self-test passed")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    elif not sys.argv[1:]:
        print(*keys(subprocess.check_output(["git", "ls-tree", "-r", "-z", "HEAD"])))
    else:
        sys.exit("usage: ci_cache_keys.py [--self-test]")
