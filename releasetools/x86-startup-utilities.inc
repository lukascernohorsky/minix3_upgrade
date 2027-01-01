# Optional real native startup tools. Keep these separate from the
# bounded login root until their guest execution is qualified.
startup="$work/startup"
mkdir -p "$startup/lib"
# sysctl uses the native x86 common CPU constants and real imported
# networking declarations. The compact SDK takes precedence.
for h in net/route.h net/radix.h netinet/ip_var.h netinet/tcp.h; do
    if [ ! -f "$inc/$h" ]; then
        mkdir -p "$work/headers/${h%/*}"
        cp "sys/$h" "$work/headers/$h"
    fi
done
if [ "$bits" = 64 ] && [ ! -f "$inc/x86/cpu.h" ]; then
    mkdir -p "$work/headers/x86"
    cp sys/arch/x86/include/cpu.h "$work/headers/x86/cpu.h"
fi
programs="date cat mkdir rm mv chmod hostname sync id uname fmt sysctl"
if [ "$bits" = 64 ]; then programs="$programs ps printroot cut wc ramdisk mount umount readclock fsck fsck_mfs minix-service devmand"; fi
# Real install-time utilities. These are intentionally not part of the
# bounded RAM-root inventory until storage and the installer are qualified.
case "${X86_INSTALL_UTILITIES:-no}" in
    no) ;;
    yes) test "$bits" = 64
         programs="$programs devsize partition repartition gptsetup cdprobe mkfs_mfs dd cmp stat cp ln pax gzip file_mmap_probe"
         # These pure compression archives have no IPC imports. The dual-model
         # archive recipes use the compact header profile for both models;
         # scope that selection here, not to the installer or its libc.
         (export X86_IPC_PAYLOAD=56 MINIX_IPC_PAYLOAD=56 MINIX_EXPECTED_IPC_PAYLOAD=56
          sh "$root/releasetools/test_x86_native_string_manifest.sh" "$nbmake" "$startup/compression-string"
          X86_COMPRESSION_EXPORT_DIR="$startup/compression" sh "$root/releasetools/test_x86_native_compression_archives.sh" --host-model "$nbmake" "$startup/compression-string");;
    *) exit 2;;
esac
# Test-only application, exported outside the boot stage inventory.
# Its real guest execution is a later storage qualification gate.
case "${X86_AHCI_DATA_PROBE:-no}" in
    no) ;;
    yes) test "$bits" = 64; programs="$programs ahci_data_probe";;
    *) exit 2;;
esac
for app in $programs; do
    component=bin/$app
    case "$app" in id|uname|fmt|cut|wc|cmp|stat|gzip) component=usr.bin/$app;; sysctl) component=sbin/sysctl;; printroot|ramdisk|mount|umount|readclock|minix-service|devmand) component=minix/commands/$app;; fsck) component=sbin/fsck;; fsck_mfs) component=minix/commands/fsck.mfs;; devsize|partition|repartition|gptsetup|cdprobe) component=minix/commands/$app;; mkfs_mfs) component=minix/usr.sbin/mkfs.mfs/v3;; esac
    component_obj="$startup/$app"
    mkdir "$component_obj"
    component_mode=
    case "$app" in
        pax) sources="ar_io.c ar_subs.c buf_subs.c file_subs.c ftree.c gen_subs.c getoldopt.c options.c pat_rep.c pax.c sel_subs.c tables.c tar.c tty_subs.c getid.c spec.c misc.c pack_dev.c cpio.c";;
        cp) sources="cp.c utils.c";;
        dd) sources="args.c conv.c dd.c misc.c position.c conv_tab.c dd_hostops.c";;
        cmp) sources="cmp.c misc.c regular.c special.c";;
        cdprobe) sources="cdprobe.c gpt.c";;
        date) sources='date.c netdate.c';;
        fmt) sources="fmt.c head.c";;
        sysctl) sources="sysctl.c sysctl_hostops.c";;
        ps) sources="fmt.c keyword.c nlist.c print.c ps.c"; component_mode=-DMINIX_NATIVE_PS_LIVE;;
        fsck) sources="fsck.c fsutil.c preen.c";;
        fsck_mfs) sources="fsck.c";;
        mkfs_mfs) sources="mkfs.c";;
        devmand) sources="main.c usb_scan.l usb.y";;
        minix-service) sources="minix-service.c parse.c util.c";;
        *) sources="$app.c";;
    esac
    if [ "$app" = file_mmap_probe ]; then
        compile -D_NETBSD_SOURCE -D_FORTIFY_SOURCE=2 \
            -c "$root/releasetools/test_amd64_file_mmap.c" -o "$component_obj/probe.o"
        check_object "$component_obj/probe.o"
        continue
    elif [ "$app" = ahci_data_probe ]; then
        # A qualification-only source, not a production installed program.
        compile -D_NETBSD_SOURCE -D_FORTIFY_SOURCE=2 \
            -c "$root/releasetools/amd64_ahci_data_probe.c" -o "$component_obj/probe.o"
        check_object "$component_obj/probe.o"
        continue
    elif [ "$app" = minix-service ]; then
        test "$(getty_termmake -V '${SRCS.minix-service}')" = "$sources"
    else
        test "$(getty_termmake -V '${SRCS}')" = "$sources"
    fi
    if [ "$app" = ps ]; then sources="$sources minix_live_kvm.c"; fi
    if [ "$app" = gzip ]; then
        test "$(getty_termmake -V '${LDADD}')" = '-lz -lbz2 -llzma'
        component_mode="-I$root/common/dist/zlib -I$root/external/bsd/bzip2/dist -I$root/external/public-domain/xz/dist/src/liblzma/api"
    fi
    flags=$(getty_termmake -V '${CPPFLAGS}')
    if [ "$app" = devmand ]; then
        (cd "$component_obj" &&
            "$nbyacc" -d "$root/$component/usb.y" &&
            "$nblex" -t "$root/$component/usb_scan.l" > usb_scan.c)
        sources="main.c usb_scan.c y.tab.c"
        component_mode="-I$component_obj"
        if [ ! -f "$inc/minix/usb.h" ]; then
            mkdir -p "$work/headers/minix"
            cp minix/include/minix/usb.h "$work/headers/minix/"
        fi
    fi
    for file in $sources; do
        obj="$component_obj/${file%.c}.o"
        source="$component/$file"
        case "$app:$file" in
          devmand:usb_scan.c|devmand:y.tab.c) source="$component_obj/$file";;
          pax:getid.c|pax:spec.c|pax:misc.c) source="usr.sbin/mtree/$file";;
          pax:pack_dev.c) source="sbin/mknod/$file";;
        esac
        if [ "$app:$file" = fmt:head.c ]; then source=usr.bin/mail/head.c; fi
        if [ "$app:$file" = mkfs_mfs:mkfs.c ]; then source="$component/../mkfs.c"; fi
        compile -D_FORTIFY_SOURCE=2 $component_mode $flags -I"$component" -c "$source" -o "$obj"
        check_object "$obj"
    done
    if [ "$app" = ps ]; then
        # The real NetBSD libm providers use the production POSIX mode,
        # not host libm or substitute numeric implementations.
        for name in e_exp e_log e_log10 w_exp w_log w_log10 s_fabs s_scalbn \
            s_lib_version k_standard s_finite s_copysign s_matherr s_rint; do
            obj="$component_obj/$name.o"
            compile -D_NETBSD_SOURCE -D_MULTI_LIBM -D_POSIX_MODE -Ilib/libm/src \
              -c "lib/libm/src/$name.c" -o "$obj"
            check_object "$obj"
        done
        for name in isnand_ieee754 signbitd_ieee754; do
            obj="$component_obj/$name.o"
            compile -D_LIBC -D_NETBSD_SOURCE -Ilib/libc/gen \
              -c "lib/libc/gen/$name.c" -o "$obj"
            check_object "$obj"
        done
    fi
    if [ "$app" = printroot ]; then
        # Use the original MINIX filesystem identification providers,
        # not a synthetic root-device result or host libc substitute.
        for name in fsversion stderr; do
            obj="$component_obj/$name.o"
            compile -D_LIBC -D_NETBSD_SOURCE -Iminix/fs \
                -c "minix/lib/libc/gen/$name.c" -o "$obj"
            check_object "$obj"
        done
        # Preserve ordinary libc diagnostics and the actual fortified copy.
        for file in lib/libc/ssp/strcpy_chk.c; do
            name=${file##*/}
            obj="$component_obj/${name%.c}.o"
            compile -D_LIBC -D_NETBSD_SOURCE -Ilib/libc/gen -Ilib/libc/stdio \
                -c "$file" -o "$obj"
            check_object "$obj"
        done
    fi
done
# Supplement only the official installed headers absent from the compact SDK.
for h in netinet/tcp.h; do
    if [ ! -f "$inc/$h" ]; then
        mkdir -p "$work/headers/${h%/*}"
        cp "sys/$h" "$work/headers/$h"
    fi
done
for h in net/gen/in.h net/gen/tcp.h net/gen/tcp_io.h net/gen/udp.h net/gen/udp_io.h; do
    if [ ! -f "$inc/$h" ]; then
        mkdir -p "$work/headers/${h%/*}"
        cp "minix/include/$h" "$work/headers/$h"
    fi
done
# Real additional libraries selected below, using the same staged ABI.
for group in \
 'minix/lib/libc/sys adjtime settimeofday clock_settime __getlogin getsockopt setsockopt rmdir sync vfork fchmod fchown futimens rename' \
 'lib/libc/gen getlogin sethostname' \
 'lib/libc/net getservbyname getservent recv' \
 'lib/libc/stdio setbuf setvbuf rget wbuf fgetwc fputwc perror' \
 'lib/libc/string strmode' \
 'lib/libc/stdlib getopt_long abs strtouq' \
 'lib/libc/ssp strcat_chk' \
 'tools/compat lchmod'; do
    set -- $group; dir=$1; shift
    for name; do
        obj="$startup/lib/$name.o"
        compile -D_LIBC -D_NETBSD_SOURCE -D__BUILD_LEGACY -Ilib/libc/gen -c "$dir/$name.c" -o "$obj"
        check_object "$obj"
    done
done
if [ "$bits" = 64 ]; then
    for group in \
      'minix/lib/libc/sys mount minix_rs stime posix_spawn statvfs' \
      'minix/lib/libc/gen mtab fslib configfile fsversion stderr' \
      'lib/libc/gen fstab posix_spawn_fileactions posix_spawn_sched' \
      'lib/libc/string stresep' \
      'lib/libc/ssp strcpy_chk' \
      'lib/libc/stdlib system' \
      'lib/libc/stdio vprintf fscanf' \
      'lib/libutil getfsspecname opendisk'; do
        set -- $group; dir=$1; shift
        for name; do
            obj="$startup/lib/$name.o"
            compile -D_LIBC -D_NETBSD_SOURCE -Iminix/fs -Ilib/libc/gen -c "$dir/$name.c" -o "$obj"
            check_object "$obj"
        done
    done
fi
if [ "${X86_INSTALL_UTILITIES:-no}" = yes ]; then
    for group in \
      'common/lib/libc/stdlib strtoull' \
      'common/lib/libc/string strncat' \
      'lib/libc/stdlib strsuftoll strtoq' \
      'lib/libc/gen humanize_number utimens' \
      'minix/lib/libc/sys dup mkfifo symlink utimensat lutimes utimes' \
      'tools/compat lchown' \
      'lib/libutil raise_default_signal stat_flags' \
      'lib/librmt rmtlib' \
      'lib/libc/stdio fgetc puts' \
      'lib/libc/ssp memmove_chk' \
      'minix/lib/libc/sys sizeup futimes' \
      'lib/libc/gen basename'; do
        set -- $group; dir=$1; shift
        for name; do
            obj="$startup/lib/$name.o"
            compile -D_LIBC -D_NETBSD_SOURCE -Ilib/libc/gen -Ilib/libc/stdio -Icommon/lib/libc/stdlib \
                -c "$dir/$name.c" -o "$obj"
            check_object "$obj"
        done
    done
fi
startup_extra="$startup/extra.a"
"$target_ar" rcs "$startup_extra" "$startup/lib/"*.o
for part in $programs lib; do
    awk -v part="[$part]" '/^\[/{active=($0==part); next} active' \
        "$root/releasetools/x86-startup-objects.manifest" > "$startup/expected"
    if [ "$part:$bits" = lib:64 ]; then
        awk '/^\[/{active=($0=="[lib64]"); next} active' "$root/releasetools/x86-startup-objects.manifest" >> "$startup/expected"
        if [ "${X86_INSTALL_UTILITIES:-no}" = yes ]; then
            awk '/^\[/{active=($0=="[installlib64]"); next} active' \
                "$root/releasetools/x86-startup-objects.manifest" >> "$startup/expected"
        fi
        sort "$startup/expected" -o "$startup/expected"
    fi
    (cd "$startup/$part" && printf "%s\n" *.o) > "$startup/actual"
    cmp "$startup/expected" "$startup/actual"
done
"$target_ar" t "$startup_extra" > "$startup/members"
cmp "$startup/expected" "$startup/members"
for app in $programs; do
    set -- "$startup/$app/"*.o --start-group "$work/libutil-subset.a" \
      "$getty/libutil-extra.a" "$work/libcrypt.a" "$shell/libproviders.a" \
      "$getty/libc-extra.a" "$work/libc-stage3.a" "$work/libc-stage2.a" \
      "$work/libc-subset.a" "$extra" "$startup_extra"
    if [ "$app" = gzip ]; then
        for library in z bz2 lzma; do
            set -- "$@" "$startup/compression/lib$library.$bits.a"
        done
    fi
    set -- "$@" --end-group
    "$target_ld" -m "$emu" -r "$@" -o "$startup/$app.rel"
    imports "$startup/$app.rel" "$startup/$app.imports"
    echo "$app $(xargs < "$startup/$app.imports")"
    printf "_end\n" > "$startup/expected"
    cmp "$startup/expected" "$startup/$app.imports"
    elf="$startup/$app.elf"
    "$target_ld" -m "$emu" -static --no-undefined -z noexecstack --gc-sections -e _start \
        -Map="$startup/$app.map" "$csu/crt0.o" "$csu/crti.o" "$csu/crtbegin.o" \
        "$@" "$csu/crtend.o" "$csu/crtn.o" "$csu/sysident.o" -o "$elf"
    imports "$elf" "$startup/remaining"
    test ! -s "$startup/remaining"
    "${READELF:-readelf}" -hW "$elf" > "$startup/header"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$startup/header"
    grep -Eq "Type:[[:space:]]+EXEC" "$startup/header"
    grep -F "$elf_machine" "$startup/header" >/dev/null
    entry=$(awk '/Entry point address:/{print $4}' "$startup/header")
    "$nmtool" -P "$elf" > "$startup/symbols"
    if [ "$app" = ps ]; then
        for sym in kvm_getproc2 kvm_getlwps kvm_getargv2 kvm_getenvv2 exp log log10; do
            grep -Eq "^$sym [TW] " "$startup/symbols"
        done
        if grep -Eq '^kvm_(nlist|read|write) ' "$startup/symbols"; then
            echo 'Unexpected kernel-file backend in native live ps' >&2
            exit 1
        fi
    fi
    if [ "$app" = gzip ]; then
        for sym in crc32 deflate inflate BZ2_bzDecompress lzma_stream_decoder lzma_code lzma_end SHA256_Init; do
            grep -Eq "^$sym [TW] " "$startup/symbols"
        done
        for library in z bz2 lzma; do
            grep -F "$startup/compression/lib$library.$bits.a(" "$startup/$app.map" >/dev/null
        done
    fi
    if [ "$app" = devmand ]; then
        for sym in yyparse yylex yywrap; do
            grep -Eq "^$sym T " "$startup/symbols"
        done
    fi
    if [ "$app" = printroot ]; then
        # Native dirent.h maps the two calls to the versioned ABI.
        for sym in fsversion __opendir30 __readdir30; do
            grep -Eq "^$sym [TW] " "$startup/symbols"
        done
    fi
    start=$(awk '$1=="_start" && $2=="T"{print "0x"$3}' "$startup/symbols")
    test -n "$start" && test -n "$entry" || exit 1
    test "$((start))" -eq "$((entry))"
    check_static_arrays "$elf"
    check_static_segments "$elf"
    if [ -n "${X86_INIT_EXPORT_DIR:-}" ]; then
        cp "$elf" "$X86_INIT_EXPORT_DIR/"
        sed "s|$work/||g" "$startup/$app.map" > "$X86_INIT_EXPORT_DIR/$app.map"
    fi
    echo "PASS: static host-model ELF$bits startup $app IPC$MINIX_IPC_PAYLOAD (no target execution)"
done
