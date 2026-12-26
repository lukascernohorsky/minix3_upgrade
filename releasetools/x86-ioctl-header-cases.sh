# Shared compile-only include-order cases; caller provides ioctl_compile.
# Source once and call with the caller private work directory.
x86_ioctl_header_cases()
{
    for scenario in umbrella bsd-first minix-first mixed-a mixed-b umbrella-after direct-bsd direct-minix; do
        case "$scenario" in
          umbrella) includes='sys/ioctl.h'; disk=minix; file=minix;;
          bsd-first) includes='sys/dkio.h sys/filio.h sys/ioctl.h'; disk=minix; file=minix;;
          minix-first) includes='sys/ioc_disk.h sys/ioc_file.h sys/ioctl.h'; disk=bsd; file=bsd;;
          mixed-a) includes='sys/dkio.h sys/ioc_file.h sys/ioctl.h'; disk=minix; file=bsd;;
          mixed-b) includes='sys/ioc_disk.h sys/filio.h sys/ioctl.h'; disk=bsd; file=minix;;
          umbrella-after) includes='sys/ioctl.h sys/ioc_disk.h sys/dkio.h sys/ioc_file.h sys/filio.h'; disk=minix; file=minix;;
          direct-bsd) includes='sys/dkio.h sys/filio.h'; disk=bsd; file=bsd;;
          direct-minix) includes='sys/ioc_disk.h sys/ioc_file.h'; disk=minix; file=minix;;
        esac
        case "$disk" in minix) d="_IO('d', 5)";; bsd) d="_IOW('d', 112, int)";; esac
        case "$file" in minix) f="_IOR('f', 1, int)";; bsd) f="_IOR('f', 127, int)";; esac
        {
            printf '#include <sys/types.h>\n'
            for header in $includes; do printf '#include <%s>\n' "$header"; done
            printf '_Static_assert(DIOCEJECT == %s, "inherited disk request");\n' "$d"
            printf '_Static_assert(FIONREAD == %s, "inherited file request");\n' "$f"
        } > "$work/client.c"
        ioctl_compile "$work/client.c"
    done
}
