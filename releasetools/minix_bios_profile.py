"""Opt-in N270 profiles approximating first physical Eee PC 1000H tests."""

PROFILES = {
    "reference": (512, None, None),
    "eee1000h-1g-up": (1024, "n270", 1),
    "eee1000h-2g-up": (2048, "n270", 1),
    "eee1000h-2g-ht": (2048, "n270", 2),
}


def bios_profile_args(name):
    try:
        ram, cpu, threads = PROFILES[name]
    except KeyError:
        raise ValueError(f"unknown MINIX BIOS profile: {name}") from None
    args = ["-m", str(ram)]
    if cpu is not None:
        args += ["-cpu", cpu, "-smp", f"{threads},sockets=1,cores=1,threads={threads}"]
    return args


def bios_profile_checks(name, nonce, prebuilt_hdd=False):
    # The reference job remains unchanged. The Eee test must prove CPU
    # count in the guest; QEMU topology by itself is insufficient.
    _, _, threads = PROFILES[name]
    if threads is None:
        return []
    marker = nonce + "-ncpu"
    checks = [(f'test "$(sysctl -n hw.ncpuonline)" = {threads} && echo {marker}', marker, None)]
    if prebuilt_hdd:
        # The prebuilt BIOS image is a direct-root layout, unlike the
        # legacy install's MINIX subpartition layout checked separately.
        for partition, point, label in ((0, "/", "root"), (1, "/usr", "usr"), (2, "/home", "home")):
            marker = nonce + "-" + label + "disk"
            checks.append((f"mount | grep '^/dev/c0d0p{partition} on {point} type mfs' && echo {marker}",
                           marker, None))
    return checks
