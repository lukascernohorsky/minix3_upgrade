#!/bin/sh
# Produce a deterministic qualification-only MFS filesystem using
# actual checked-out host compatibility and mkfs.mfs code. No target execution.
set -eu
[ "$#" -eq 3 ] || [ "$#" -eq 4 ] || [ "$#" -eq 5 ] || { echo "usage: $0 NBMAKE MFS_ELF OUTPUT_DIRECTORY [USERLAND_DIRECTORY [TEST_HASH_FILE]]" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
mfs_dir=$(cd "$(dirname "$2")" && pwd -P)
mfs="$mfs_dir/$(basename "$2")"
test -f "$mfs"
out=$(cd "$3" && pwd -P)
userland=
case "${X86_STARTUP_UTILITIES:-no}" in
    no) startup_programs=; startup_bin=; startup_usr=; startup_sbin=; startup_rc=;;
    yes) test "$#" -eq 5 || exit 2
         startup_bin="date cat mkdir rm mv chmod hostname sync ps printroot ramdisk mount umount readclock"
         startup_usr="id uname fmt cut wc"
         startup_sbin="sysctl fsck fsck_mfs minix-service devmand"
         startup_rc="rc.d/DISKS"
         startup_programs="$startup_bin $startup_usr $startup_sbin";;
    *) exit 2;;
esac
hashfile=; apps="sh init getty"
if [ "$#" -eq 5 ]; then
    hashfile=$(cd "$(dirname "$5")" && pwd -P)/$(basename "$5")
    test -f "$hashfile"
    apps="$apps rcorder login sleep sysenv expr stty $startup_programs"
    umask 077
fi
if [ "$#" -eq 3 ] && [ -n "${X86_QUALIFICATION_USERLAND:-}" ]; then
    set -- "$@" "$X86_QUALIFICATION_USERLAND"
fi
if [ "$#" -ge 4 ]; then userland=$(cd "$4" && pwd -P); fi
# Extra tools are permitted only on the explicit full authenticated RAM
# root. Earlier small/shell roots in the same build remain unchanged.
archive_tools=
fixture_mode=${X86_ARCHIVE_GUEST_CHECK:-no}
case "$fixture_mode" in
    no|storage) ;;
    yes|installer) if [ -n "$hashfile" ]; then
             test -n "$startup_rc" && test -n "$userland" || exit 2
             archive_tools=$(cd "${X86_QUALIFICATION_INSTALL_TOOLS:?}" && pwd -P)
         fi;;
    *) exit 2;;
esac
# Storage executables may be staged only in their distinct authenticated
# qualification root. Preserve ordinary/archive/installer roots and
# the existing memory-service limit; do not activate any service.
storage_dir=
storage_names=
if [ -n "${X86_QUALIFICATION_STORAGE_DIR:-}" ]; then
    test "$fixture_mode" = storage && test -z "$archive_tools" &&
        test -n "$hashfile" && test -n "$startup_rc" || exit 2
    test -d "$X86_QUALIFICATION_STORAGE_DIR" &&
        test ! -L "$X86_QUALIFICATION_STORAGE_DIR" || exit 2
    storage_dir=$(cd "$X86_QUALIFICATION_STORAGE_DIR" && pwd -P)
    storage_names="acpi ahci devman pci"
    for file in acpi.elf ahci.elf devman.elf pci.elf profile SHA256SUMS; do
        test -f "$storage_dir/$file" && test ! -L "$storage_dir/$file" || exit 2
    done
    printf "ELF64 IPC%s\n" "${X86_IPC_PAYLOAD:?}" | cmp - "$storage_dir/profile"
    # Compare a fixed list rather than following arbitrary manifest paths.
    (cd "$storage_dir" && sha256sum acpi.elf ahci.elf devman.elf pci.elf profile | cmp - SHA256SUMS)
elif [ "$fixture_mode" = storage ]; then
    exit 2
fi
for name in imgrd.mfs imgrd.o; do
    if [ -e "$out/$name" ] || [ -L "$out/$name" ]; then exit 1; fi
done
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C TZ=UTC0
mkdir "$work/image"
if [ -n "$userland" ]; then
    . releasetools/amd64_shell_stage_inventory.sh
    stage_login=no
    [ -z "$hashfile" ] || stage_login=yes
    amd64_check_stage_for_root "$userland" "${X86_STAGE_LOGIN_ROOT:-$stage_login}" \
        "${X86_STAGE_STARTUP_UTILITIES:-${X86_STARTUP_UTILITIES:-no}}" $apps
    if [ -n "$archive_tools" ]; then
        amd64_check_stage_inventory "$archive_tools" $(amd64_install_programs)
        cmp "$userland/profile" "$archive_tools/profile"
    fi
    # Check the precise copies that will be installed, not just syntax in
    # the source tree. No startup script is executed on the build host.
    for src in ttys gettytab rc rc.subr rc.conf rc.minix defaults/rc.conf rc.d/minixrc $startup_rc; do
        staged="$work/image/$(echo "$src" | tr / _)"
        cp "$root/etc/$src" "$staged"
        case "$src" in
            ttys|gettytab) ;;
            *) if ! sh -n "$staged"; then
                    echo "Invalid shell syntax in staged /etc/$src" >&2
                    exit 1
                fi ;;
        esac
    done
    echo "PASS: syntax of staged startup scripts (no execution)"
fi
hostcc=$(command -v cc)
hostar=$(command -v ar)
hostostype="$(uname -s)-$(uname -r)-$(uname -m)"
tooldir="$work/tools"
mkdir "$tooldir" "$work/compat" "$work/host-mkdep" "$work/binstall"
hostmake()
{
    directory=$1; shift
    MAKEOBJDIR="$work/$directory" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$root/tools/$directory" \
        MACHINE=i386 MACHINE_ARCH=i386 MINIX_IPC_PAYLOAD=56 MINIX_EXPECTED_IPC_PAYLOAD=56 NETBSDSRCDIR="$root" TOOLDIR="$tooldir" \
        USETOOLS=yes MAKECONF=/dev/null HOST_OSTYPE="$hostostype" HOST_CC="$hostcc" HOST_AR="$hostar" "$@"
}
run_host()
{
    if ! hostmake "$@" > "$work/host.log" 2>&1; then cat "$work/host.log"; exit 1; fi
}
run_host compat all
run_host host-mkdep all
run_host binstall COMPATOBJ="$work/compat" HOST_MKDEP_OBJ="$work/host-mkdep" all
run_host compat HOST_MKDEP_OBJ="$work/host-mkdep" INSTALL_OBJ="$work/binstall" install
cmp "$work/compat/libnbcompat.a" "$tooldir/lib/libnbcompat.a"
cmp "$work/compat/nbtool_config.h" "$tooldir/include/compat/nbtool_config.h"
if [ -n "$startup_rc" ]; then
    # Use the actual imported rcorder implementation, not a replacement.
    # Only parse staged script metadata; never execute guest scripts on host.
    "$hostcc" -isystem "$tooldir/include/compat" -isystem "$root/tools/compat" \
        -include nbtool_config.h -DMAKE_BOOTSTRAP \
        "$root/sbin/rcorder/rcorder.c" "$root/sbin/rcorder/hash.c" \
        "$tooldir/lib/libnbcompat.a" -o "$work/rcorder"
    printf "%s\n" "$work/image/rc.d_minixrc" "$work/image/rc.d_DISKS" > "$work/expected-order"
    "$work/rcorder" -s nostart "$work/image/rc.d_minixrc" \
        "$work/image/rc.d_DISKS" > "$work/actual-order" 2> "$work/order-warnings"
    cmp "$work/expected-order" "$work/actual-order"
    test ! -s "$work/order-warnings"
    "$work/rcorder" -s nostart "$work/image/rc.d_DISKS" \
        "$work/image/rc.d_minixrc" > "$work/actual-order" 2> "$work/order-warnings"
    cmp "$work/expected-order" "$work/actual-order"
    test ! -s "$work/order-warnings"
    # A missing BEFORE provider is a warning in the imported implementation
    # even when rcorder exits zero. It must not pass the graph check.
    if "$work/rcorder" -s nostart "$work/image/rc.d_minixrc" \
        > "$work/actual-order" 2> "$work/order-warnings"; then
        if cmp -s "$work/expected-order" "$work/actual-order"; then exit 1; fi
    fi
    test -s "$work/order-warnings"
    sh "$root/releasetools/test_rcorder_startup.sh" "$work/rcorder" \
        "$work/image/rc.d_minixrc" "$work/image/rc.d_DISKS"
    echo "PASS: actual rcorder startup dependency graph in both input orders"
fi
if [ -n "$hashfile" ]; then
    mkdir "$work/pwd_mkdb"
    run_host pwd_mkdb INSTALL="$work/binstall/xinstall" HOST_MKDEP="$work/host-mkdep/host-mkdep" all install
    "$hostcc" -isystem "$tooldir/include/compat" -isystem "$root/tools/compat" \
        -DHAVE_NBTOOL_CONFIG_H=1 -D_FILE_OFFSET_BITS=64 -Wall -Wextra -Werror \
        "$root/releasetools/test_amd64_login_db.c" "$tooldir/lib/libnbcompat.a" -o "$work/check-db"
fi
mkfs="$root/minix/usr.sbin/mkfs.mfs"
"$hostcc" -I"$mkfs/v3" -I"$tooldir/include/compat" -I"$root/tools/compat" \
    -DHAVE_NBTOOL_CONFIG_H=1 -O2 "$mkfs/mkfs.c" "$tooldir/lib/libnbcompat.a" -o "$work/mkfs.mfs"
 "$hostcc" -std=c11 -O2 -Wall -Wextra -Werror "$root/releasetools/test_amd64_qualification_mfs.c" -o "$work/check-mfs"
if [ -n "$startup_rc" ]; then
    # Match the existing stripped on-filesystem service convention. Keep
    # the original boot ELF, 24-block scratch reserve and admission limit.
    "$hostcc" -std=c17 -O2 -Wall -Wextra -Werror \
        "$root/releasetools/check_amd64_stripped_service.c" -o "$work/check-stripped"
    "${OBJCOPY:-objcopy}" -S "$mfs" "$work/image/mfs.elf"
    "$work/check-stripped" "$mfs" "$work/image/mfs.elf"
else
    cp "$mfs" "$work/image/mfs.elf"
fi
printf '%s\n' 'MINIX amd64 qualification only' > "$work/image/marker"
# -T and -d are mutually exclusive in mkfs; set source timestamp as well.
touch -t 202311142213.20 "$work/image/mfs.elf" "$work/image/marker"
(
    cd "$work/image"
    inodes=32; blocks=128
    services=
    config_files=
    if [ -n "$startup_rc" ]; then
        # The first MEMORY link still contains only the small recovery MFS.
        # Copy its loadable segments before the outer login image is linked.
        services="rs vm pm sched vfs ds tty memory mib pfs readclock.drv"
        for name in $services; do
            src=$name
            if [ "$name" = vm ]; then src=vm-boot; fi
            "${OBJCOPY:-objcopy}" -S "$mfs_dir/$src.elf" "$name.elf"
        done
        for name in $storage_names; do
            "${OBJCOPY:-objcopy}" -S "$storage_dir/$name.elf" "$name.elf"
            "$work/check-stripped" "$storage_dir/$name.elf" "$name.elf"
        done
        cp "$root/etc/system.conf" .
        cp "$root/etc/devmand/"usb_hub.cfg "$root/etc/devmand/"usb_storage.cfg .
        cp "$root/etc/devmand/scripts/block" "$root/etc/devmand/scripts/singlechar" .
        config_files="system.conf usb_hub.cfg usb_storage.cfg block singlechar"
    fi
    set -- imgrd.mfs mfs.elf marker
    if [ -n "$userland" ]; then
        grep -Ex 'ELF64 IPC(56|120)' "$userland/profile" >/dev/null
        if [ -n "${X86_IPC_PAYLOAD:-}" ]; then
            grep -Fx "ELF64 IPC$X86_IPC_PAYLOAD" "$userland/profile" >/dev/null
        fi
        for program in $apps; do
            cp "$userland/$program.elf" "$program.elf"
        done
        archive_apps=
        if [ -n "$archive_tools" ]; then
            case "$fixture_mode" in
            yes) archive_apps="gzip pax"; fixture_script=archiveqa.sh;;
            installer) archive_apps="mkfs_mfs cmp"; fixture_script=installerqa.sh;;
            *) exit 2;;
            esac
            for app in $archive_apps; do cp "$archive_tools/$app.elf" "$app.elf"; done
            if [ "$fixture_mode" = installer ]; then
                test -f "${X86_QUALIFICATION_FILE_MMAP:?}" && test ! -L "$X86_QUALIFICATION_FILE_MMAP"
                cp "$X86_QUALIFICATION_FILE_MMAP" file_mmap_probe.elf
                archive_apps="$archive_apps file_mmap_probe"
            fi
            cp "$root/releasetools/amd64_transfer/$fixture_script" "$fixture_script"
            sh -n "$fixture_script"
        fi
        if [ -n "$archive_tools" ] && [ "$fixture_mode" = installer ]; then
            # Reference filesystem for the actual unprivileged guest
            # formatter. Fixed ordinary payload and complete independent
            # host bytes; no block node, mount or hardware is involved.
            printf '%s\n' 'MINIX native installer fixture' > install-payload
            printf '%s\n' boot '8 16' 'd--755 1001 1001' \
                'marker ---644 1001 1001 install-payload' '$' > install-proto
            "$work/mkfs.mfs" -T 1700000000 -B 4096 install-reference.mfs install-proto
            "$work/mkfs.mfs" -T 1700000000 -B 4096 install-repeat.mfs install-proto
            cmp install-reference.mfs install-repeat.mfs
            test "$(wc -c < install-reference.mfs | tr -d ' ')" = 32768
            rm install-payload install-proto install-repeat.mfs
        fi
        for program in $apps mfs $services $storage_names $archive_apps; do
            "${READELF:-readelf}" -hW "$program.elf" > header
            grep -Eq 'Class:[[:space:]]+ELF64' header
            grep -Eq 'Type:[[:space:]]+EXEC' header
            grep -F 'Advanced Micro Devices X86-64' header >/dev/null
            "${READELF:-readelf}" -lW "$program.elf" > segments
            awk -f "$root/releasetools/x86-static-segments.awk" segments || {
                echo "Invalid static RAM-root program segment or stack flags: $program" >&2
                exit 1
            }
        done
        set -- "$@" sh.elf init.elf getty.elf ttys gettytab rc rc.subr rc.conf rc.minix defaults_rc.conf rc.d_minixrc
        # Five metadata blocks, 13 directories, 16 free blocks.
        inodes=64; blocks=34
        extras=
        if [ -n "$hashfile" ]; then
            sh "$root/releasetools/build_amd64_login_accounts.sh" "$tooldir/bin/nbpwd_mkdb" "$hashfile" "$work/accounts"
            "$work/check-db" "$work/accounts/etc/pwd.db" "$work/accounts/etc/spwd.db" "$hashfile"
            for name in passwd master.passwd pwd.db spwd.db group; do
                cp "$work/accounts/etc/$name" .
            done
            cp "$root/etc/nsswitch.conf" "$root/etc/shells" .
            : > empty
            extras="rcorder.elf login.elf sleep.elf sysenv.elf expr.elf stty.elf passwd master.passwd pwd.db spwd.db group nsswitch.conf shells"
            for app in $startup_programs; do extras="$extras $app.elf"; done
            if [ -n "$startup_rc" ]; then
                printf "%s\n" "/dev/imgrd / mfs rw 0 0" > fstab
                printf "%s\n" "/dev/imgrd on / type mfs (rw)" > mtab
                extras="$extras rc.d_DISKS fstab mtab $config_files"
                for name in $services; do extras="$extras $name.elf"; done
                blocks=$((blocks+2)) # /etc/devmand and scripts
            fi
            if [ -n "$archive_tools" ]; then
                case "$fixture_mode" in
                yes) extras="$extras gzip.elf pax.elf archiveqa.sh";;
                installer) extras="$extras mkfs_mfs.elf cmp.elf installerqa.sh install-reference.mfs file_mmap_probe.elf";;
                esac
                # Ordinary login images reserve 16 free blocks. The archive
                # fixture additionally needs scratch and restored file data;
                # retain exactly 24 free blocks (8 extra), no device I/O.
                blocks=$((blocks+1+8)) # /archiveqa directory + reserve
            fi
            # Extra storage inputs are last, after the fixed ordinary
            # arguments, so every existing independent checker index stays.
            for name in $storage_names; do extras="$extras $name.elf"; done
            set -- "$@" $extras
            blocks=$((blocks+5))
            if [ -n "$startup_usr" ]; then inodes=128; blocks=$((blocks+1)); fi
        fi
        for file in mfs.elf marker sh.elf init.elf getty.elf ttys gettytab rc rc.subr rc.conf rc.minix defaults_rc.conf rc.d_minixrc $extras; do
            touch -t 202311142213.20 "$file"
            n=$(( ($(wc -c < "$file") + 4095) / 4096 ))
            test "$n" -gt 0 && test "$n" -le 1031 || exit 1
            blocks=$((blocks+n))
            if [ "$n" -gt 7 ]; then blocks=$((blocks+1)); fi
        done
        test "$blocks" -le 4096
    fi
    printf 'boot\n%s %s\n' "$blocks" "$inodes" > proto
    cat >> proto <<'PROTO'
d--755 0 0
 service d--755 0 0
  mfs ---755 0 0 mfs.elf
 $
 marker ---644 0 0 marker
 dev d--755 0 0
  console c--600 0 0 4 0
PROTO
    if [ -n "$userland" ]; then
        cat >> proto <<'PROTO'
  null c--666 0 2 1 3
  tty c--666 0 0 5 0
  ttyc1 c--600 0 4 4 1
  ttyc2 c--600 0 4 4 2
  ttyc3 c--600 0 4 4 3
 $
 bin d--755 0 0
  sh ---755 0 0 sh.elf
 $
 sbin d--755 0 0
  init ---755 0 0 init.elf
 $
 usr d--755 0 0
  libexec d--755 0 0
   getty ---755 0 0 getty.elf
  $
 $
 etc d--755 0 0
  ttys ---644 0 0 ttys
  gettytab ---644 0 0 gettytab
  rc ---755 0 0 rc
  rc.subr ---644 0 0 rc.subr
  rc.conf ---644 0 0 rc.conf
  rc.minix ---755 0 0 rc.minix
  defaults d--755 0 0
   rc.conf ---644 0 0 defaults_rc.conf
  $
  rc.d d--755 0 0
   minixrc ---755 0 0 rc.d_minixrc
  $
 $
 var d--755 0 0
  run d--755 0 0
 $
 $
 tmp d--755 0 0
PROTO
    fi
    printf ' $\n$\n' >> proto
    if [ -n "$hashfile" ]; then
        awk -v startup="$startup_bin" -v usr_startup="$startup_usr" -v sbin_startup="$startup_sbin" '
            /^ sbin / { sbin=1 }
            /^ bin / { bin=1 }
            /^ usr / { usr=1 }
            /^ etc / { etc=1 }
            /^ var / { var=1 }
            /^ \$$/ && bin {
                print "  sleep ---755 0 0 sleep.elf"
                print "  sysenv ---755 0 0 sysenv.elf"
                print "  expr ---755 0 0 expr.elf"
                print "  stty ---755 0 0 stty.elf"
                if (startup!="") {
                    n=split(startup, names, " ")
                    for (i=1;i<=n;i++) print "  " names[i] " ---755 0 0 " names[i] ".elf"
                }
                bin=0
            }
            /^ \$$/ && sbin {
                print "  rcorder ---755 0 0 rcorder.elf"
                if (sbin_startup!="") {
                    n=split(sbin_startup, names, " ")
                    for (i=1;i<=n;i++) print "  " names[i] " ---755 0 0 " names[i] ".elf"
                }
                sbin=0
            }
            /^ \$$/ && usr {
                print "  bin d--755 0 0"
                print "   login -u-555 0 0 login.elf"
                if (usr_startup!="") {
                    n=split(usr_startup, names, " ")
                    for (i=1;i<=n;i++) print "   " names[i] " ---755 0 0 " names[i] ".elf"
                }
                print "  $"
                usr=0
            }
            /^ \$$/ && etc {
                print "  passwd ---644 0 0 passwd"
                print "  master.passwd ---600 0 0 master.passwd"
                print "  pwd.db ---644 0 0 pwd.db"
                print "  spwd.db ---600 0 0 spwd.db"
                print "  group ---644 0 0 group"
                print "  nsswitch.conf ---644 0 0 nsswitch.conf"
                print "  shells ---644 0 0 shells"
                if (startup!="") {
                    print "  fstab ---644 0 0 fstab"
                    print "  mtab ---644 0 0 mtab"
                }
                etc=0
            }
            /^ \$$/ && var && !run {
                print "   utmp ---644 0 0 empty"
                print "   utmpx ---644 0 0 empty"
                print "  $"
                print "  log d--755 0 0"
                print "   wtmp ---644 0 0 empty"
                print "   wtmpx ---644 0 0 empty"
                print "   lastlog ---644 0 0 empty"
                run=1
            }
            /^\$$/ {
                print " home d--755 0 0"
                print "  bootqa d--700 1001 1001"
                print "  $"
                print " $"
                print " root d--700 0 0"
                print " $"
            }
            {print}
        ' proto > login.proto
        if [ -n "$startup_rc" ]; then
            # VFS mounts the existing DEV_IMGRD (major 1, minor 6)
            # as root in this qualification image. No SATA target is assumed.
            awk -v services="$services $storage_names" '
                 /^  mfs ---755 / {
                     print
                     n=split(services,names," ")
                     for (i=1;i<=n;i++) print "  " names[i] " ---755 0 0 " names[i] ".elf"
                     next
                 }
                 /^  mtab ---644 / {
                     print
                     print "  system.conf ---644 0 0 system.conf"
                     print "  devmand d--755 0 0"
                     print "   usb_hub.cfg ---644 0 0 usb_hub.cfg"
                     print "   usb_storage.cfg ---644 0 0 usb_storage.cfg"
                     print "   scripts d--755 0 0"
                     print "    block ---755 0 0 block"
                     print "    singlechar ---755 0 0 singlechar"
                     print "   $"
                     print "  $"
                     next
                 }
                 /^  ttyc3 c--600 / {print; print "  imgrd b--600 0 0 1 6"; next}
                 /^   minixrc ---755 / {print; print "   DISKS ---755 0 0 rc.d_DISKS"; next}
                 {print}' login.proto > startup.proto
            mv startup.proto login.proto
        fi
        mv login.proto proto
        if [ -n "$archive_tools" ]; then
            # Append a new private fixture directory after all ordinary
            # entries; existing inode indices and paths remain unchanged.
            awk -v mode="$fixture_mode" '/^\$$/ {
                print " archiveqa d--755 0 0"
                if (mode=="yes") {
                    print "  gzip ---755 0 0 gzip.elf"; print "  pax ---755 0 0 pax.elf"
                    print "  run.sh ---644 0 0 archiveqa.sh"
                } else {
                    print "  mkfs_mfs ---755 0 0 mkfs_mfs.elf"; print "  cmp ---755 0 0 cmp.elf"
                    print "  run.sh ---644 0 0 installerqa.sh"
                    print "  reference.mfs ---644 0 0 install-reference.mfs"
                    print "  file_mmap ---755 0 0 file_mmap_probe.elf"
                }
                print " $"
            } {print}' proto > archive.proto
            mv archive.proto proto
        fi
    fi
    "$work/mkfs.mfs" -T 1700000000 -B 4096 -l imgrd.mfs proto > layout.txt
    "$work/mkfs.mfs" -T 1700000000 -B 4096 repeat.mfs proto
    cmp imgrd.mfs repeat.mfs
    test "$(wc -c < imgrd.mfs | tr -d ' ')" = "$((blocks*4096))"
    test "$(od -An -v -tx1 -j 1048 -N 2 imgrd.mfs | tr -d ' \n')" = 5a4d
    test "$(od -An -v -tx1 -j 1052 -N 2 imgrd.mfs | tr -d ' \n')" = 0010
    grep -Eq 'Inode[[:space:]]+2: service$' layout.txt
    grep -Eq 'Inode[[:space:]]+3: mfs$' layout.txt
    marker_inode=4
    for name in $services $storage_names; do marker_inode=$((marker_inode+1)); done
    grep -Eq "Inode[[:space:]]+$marker_inode: marker$" layout.txt
    "$work/check-mfs" "$@"
    if [ -n "$archive_tools" ]; then
        # Same exact input tree with the former 16-block runtime reserve
        # must fail the independent archive-specific geometry check.
        awk 'NR==2 {$1-=8} {print}' proto > undersized.proto
        "$work/mkfs.mfs" -T 1700000000 -B 4096 undersized.mfs undersized.proto
        if (shift; "$work/check-mfs" undersized.mfs "$@") >/dev/null 2>mismatch; then exit 1; fi
        grep -Fq 'qualification MFS: userland reserve' mismatch
        rm undersized.mfs undersized.proto
        echo 'PASS: archive MFS rejects old 16-block runtime reserve'
    fi
    if [ -n "$userland" ]; then
        mv sh.elf saved-sh
        cp init.elf sh.elf
        if "$work/check-mfs" "$@" >/dev/null 2>&1; then exit 1; fi
        mv saved-sh sh.elf
        for app in $startup_programs $services $storage_names $archive_apps; do
            mv "$app.elf" saved-app
            cp sh.elf "$app.elf"
            if "$work/check-mfs" "$@" >/dev/null 2>mismatch; then exit 1; fi
            grep -Fq "file content mismatch" mismatch || grep -Fq "file size mismatch" mismatch
            mv saved-app "$app.elf"
        done
        if [ -n "$archive_tools" ]; then
            mv "$fixture_script" saved-archiveqa
            printf '%s\n' 'different fixture script' > "$fixture_script"
            if "$work/check-mfs" "$@" >/dev/null 2>mismatch; then exit 1; fi
            grep -Fq "file content mismatch" mismatch || grep -Fq "file size mismatch" mismatch
            mv saved-archiveqa "$fixture_script"
            if [ "$fixture_mode" = installer ]; then
            mv install-reference.mfs saved-reference
            cp marker install-reference.mfs
            if "$work/check-mfs" "$@" >/dev/null 2>mismatch; then exit 1; fi
            grep -Fq "file content mismatch" mismatch || grep -Fq "file size mismatch" mismatch
            mv saved-reference install-reference.mfs
            fi
            echo "PASS: exact $fixture_mode fixture files verified in RAM root"
        fi
        if [ -n "$startup_programs" ]; then echo "PASS: all expanded startup file substitution controls"; fi
        if [ -n "$startup_rc" ]; then
            mv rc.d_DISKS saved-disks
            cp rc.d_minixrc rc.d_DISKS
            if "$work/check-mfs" "$@" >/dev/null 2>mismatch; then exit 1; fi
            grep -Fq "file content mismatch" mismatch || grep -Fq "file size mismatch" mismatch
            mv saved-disks rc.d_DISKS
            echo "PASS: startup dependency file substitution rejected"
            for table in fstab mtab $config_files; do
                mv "$table" "saved-$table"
                printf "%s\n" invalid > "$table"
                if "$work/check-mfs" "$@" >/dev/null 2>mismatch; then exit 1; fi
                grep -Fq "file content mismatch" mismatch || grep -Fq "file size mismatch" mismatch
                mv "saved-$table" "$table"
            done
            echo "PASS: root mount record substitutions rejected"
            # The imgrd device follows marker by eight inodes. Corrupt
            # only its minor number in this disposable image, then restore.
            dev_offset=$((16384 + (marker_inode+7)*64 + 24))
            printf "\000" | dd of=imgrd.mfs bs=1 seek="$dev_offset" conv=notrunc 2>/dev/null
            if "$work/check-mfs" "$@" >/dev/null 2>mismatch; then exit 1; fi
            grep -Fq "device identity" mismatch
            cp repeat.mfs imgrd.mfs
            echo "PASS: wrong root block device minor rejected"
        fi
    fi
    # Each added service precedes /dev/console in the inode table.
    console_offset=16704
    for name in $services $storage_names; do console_offset=$((console_offset+64)); done
    printf "\000" | dd of=imgrd.mfs bs=1 seek="$console_offset" conv=notrunc 2>/dev/null
    if "$work/check-mfs" "$@" >/dev/null 2>&1; then exit 1; fi
    mv repeat.mfs imgrd.mfs
    printf "%s\n" "different fixture value" > marker
    if "$work/check-mfs" "$@" >/dev/null 2>&1; then
        echo "MFS content check falsely accepted different marker" >&2; exit 1
    fi
)
(set -C; cat "$work/image/imgrd.mfs" > "$out/imgrd.mfs")
if [ -z "$userland" ]; then
    echo "PASS: actual host mkfs.mfs, deterministic qualification-only MFS image (524288 bytes)"
else
    echo "PASS: deterministic userland MFS ($(wc -c < "$out/imgrd.mfs") bytes, no boot)"
fi
