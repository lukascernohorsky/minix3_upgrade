"""Checks for native USB root on the prebuilt four-partition UEFI HDD."""


def native_usb_checks(nonce):
    checks = [
        # The ramdisk startup script tests the presence of the parameter,
        # not its value. Reject every bootramdisk value, including 0.
        (f"command -v sysenv >/dev/null && ! sysenv bootramdisk >/dev/null 2>&1 "
         f"&& echo {nonce}-usb-no-ramroot", nonce + "-usb-no-ramroot", None),
        (f"awk '$2==\"on\"&&$3==\"/\"{{n++;if($5==\"mfs\"&&$1~/^\\/dev\\/.+p0$/)ok++}}"
         f"END{{exit !(n==1&&ok==1)}}' /proc/mounts && echo {nonce}-usb-root",
         nonce + "-usb-root", None),
    ]
    for point, partition in (("/usr", "1"), ("/home", "2")):
        label = nonce + "-usb-" + point[1:]
        checks.append((
            f"awk '$2==\"on\"{{if($3==\"/\")r=$1;if($3==\"{point}\")"
            f'{{u=$1;n++;if($5!="mfs")bad=1}}}}END{{exit !(n==1&&!bad&&'
            f'u==substr(r,1,length(r)-1)"{partition}")}}\' /proc/mounts && echo {label}',
            label, None))
    # Do not use /tmp: it can be a RAM filesystem. Exercise each actual
    # filesystem and wait for sync before checking the bytes. This is I/O
    # verification, not a power-loss durability guarantee.
    for directory, label in (("", "root"), ("/usr", "usr"), ("/home", "home")):
        marker = nonce + "-usb-io-" + label
        checks.append((
            f'd={directory}/{nonce}-usb; (umask 077; mkdir "$d" && cd "$d" && '
            f'printf %s {nonce} > a && sync && mv a b && sync && '
            f'test "$(cat b)" = {nonce} && rm b && cd / && rmdir "$d" && sync) && echo {marker}',
            marker, None))
    return checks
