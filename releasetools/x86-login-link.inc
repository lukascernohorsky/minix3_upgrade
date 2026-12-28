session="$work/session"
mkdir -p "$session"
programs="rcorder login sleep sysenv expr stty"
for app in $programs; do
    component_obj="$session/$app"
    mkdir -p "$component_obj"
    component_mode=
    case $app in
        rcorder) component=sbin/rcorder; sources='hash.c rcorder.c';;
        login) component=usr.bin/login; sources='copyrightstr.c common.c login.c'
            getty_termmake copyrightstr.c;;
        expr) component=bin/expr; sources=expr.y; getty_termmake expr.c;;
        stty) component=bin/stty; sources="cchar.c gfmt.c key.c modes.c print.c stty.c";;
        sleep) component=bin/sleep; sources=sleep.c;;
        sysenv) component=minix/commands/sysenv; sources=sysenv.c;;
    esac
    getty_termmake -V '${SRCS}' > "$component_obj/sources"
    test "$(cat "$component_obj/sources")" = "$sources" || exit 1
    flags=$(getty_termmake -V '${CPPFLAGS}')
    for file in $sources; do
        src="$component/$file"
        if [ "$file" = expr.y ]; then file=expr.c; src="$component_obj/$file"; fi
        if [ "$file" = copyrightstr.c ];then src="$component_obj/$file";fi
        obj="$component_obj/${file%.c}.o"
        compile -D_FORTIFY_SOURCE=2 $flags -I"$component" -c "$src" -o "$obj"
        check_object "$obj"
    done
done
mkdir -p "$session/lib"
for h in net/radix.h net/route.h netinet6/in6_var.h net/if_dl.h net/if_ieee1394.h net/if_types.h netatalk/at.h;do
    mkdir -p "$work/headers/${h%/*}"
    cp "sys/$h" "$work/headers/$h"
done
case "$bits" in 32) sj=setjmp.S;;64) sj=__setjmp14.S;;esac
for group in \
 'lib/libc/termios cfmakeraw' \
 'lib/libc/compat/stdlib compat_random' \
 'common/lib/libc/stdlib random' \
 'lib/libc/regex regerror' \
 'lib/libc/isc ev_streams ev_timers assertions' \
 'lib/libc/nameser ns_name ns_netint ns_parse ns_print ns_samedomain ns_ttl' \
 'common/lib/libc/inet inet_addr' \
 'lib/libc/stdio ungetc vfscanf vsprintf sscanf vsscanf' \
 'lib/libc/inet nsap_addr inet_ntop inet_pton' \
 'lib/libc/resolv herror h_errno res_comp res_data res_debug res_init res_mkquery res_query res_send res_state mtctxres res_compat' \
 'lib/libutil login sockaddr_snprintf' \
 'minix/lib/libc/sys clock_gettime recvfrom getpeername priority setgroups svrctl' \
 'common/lib/libc/string strsep' \
 'lib/libc/gen getgroupmembership ttyslot getgrouplist getgrent initgroups setproctitle pwcache wait setprogname' \
 'lib/libc/net getifaddrs base64 getservbyname_r getaddrinfo linkaddr sethostent getnameinfo gethnamaddr getservbyport_r getservent_r if_indextoname' \
 'lib/libc/stdlib atof atol'; do
    set -- $group; dir=$1;shift
    case "$dir" in lib/libutil) defs="-DLIBC_SCCS -D_FORTIFY_SOURCE=2 -Ilib/libutil -DHAVE_UTIL_H -DHAVE_NETATALK_AT_H -DHAVE_NET_IF_DL_H";; *) defs="-D_LIBC -D_NETBSD_SOURCE -D__BUILD_LEGACY";;esac
    for name;do
        obj="$session/lib/$name.o"
        compile -DCOMPAT__RES -DUSE_SELECT -DNEED_PSELECT $defs -Ilib/libc/gen -Ilib/libc/stdlib -c "$dir/$name.c" -o "$obj"
        check_object "$obj"
    done
done
compile -D_LIBC -c "lib/libc/arch/$march/gen/$sj" -o "$session/lib/setjmp.o"
compile -c lib/libm/arch/i387/s_floor.S -o "$session/lib/s_floor.o"
extra="$session/extra.a"
"$target_ar" rcs "$extra" "$session/lib/"*.o
for part in $programs lib; do
    awk -v part="[$part]" '/^\[/{active=($0==part); next} active' \
        "$root/releasetools/x86-login-objects.manifest" > "$session/expected"
    (cd "$session/$part" && printf '%s\n' *.o) > "$session/actual"
    cmp "$session/expected" "$session/actual"
done
"$target_ar" t "$extra" > "$session/members"
cmp "$session/expected" "$session/members"
for app in $programs; do
    set -- "$session/$app/"*.o --start-group "$work/libutil-subset.a" \
        "$getty/libutil-extra.a" "$work/libcrypt.a" "$shell/libproviders.a" \
        "$getty/libc-extra.a" "$work/libc-stage3.a" "$work/libc-stage2.a" \
        "$work/libc-subset.a" "$extra" --end-group
    "$target_ld" -m "$emu" -r "$@" -o "$session/$app.rel"
    imports "$session/$app.rel" "$session/$app.imports"
    echo "$app $(xargs < "$session/$app.imports")"
    printf '_end\n' > "$session/expected"
    cmp "$session/expected" "$session/$app.imports"
    elf="$session/$app.elf"
    "$target_ld" -m "$emu" -static --no-undefined -z noexecstack --gc-sections -e _start \
        -Map="$session/$app.map" "$csu/crt0.o" "$csu/crti.o" "$csu/crtbegin.o" \
        "$@" "$csu/crtend.o" "$csu/crtn.o" "$csu/sysident.o" -o "$elf"
    imports "$elf" "$session/remaining"
    test ! -s "$session/remaining"
    "${READELF:-readelf}" -hW "$elf" > "$session/header"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$session/header"
    grep -Eq 'Type:[[:space:]]+EXEC' "$session/header"
    grep -F "$elf_machine" "$session/header" >/dev/null
    entry=$(awk '/Entry point address:/{print $4}' "$session/header")
    "$nmtool" -P "$elf" > "$session/symbols"
    start=$(awk '$1=="_start" && $2=="T"{print "0x"$3}' "$session/symbols")
    test -n "$start" && test -n "$entry" || exit 1
    test "$((start))" -eq "$((entry))"
    check_static_arrays "$elf"
    check_static_segments "$elf"
    if [ -n "${X86_INIT_EXPORT_DIR:-}" ]; then
        cp "$elf" "$X86_INIT_EXPORT_DIR/"
        sed "s|$work/||g" "$session/$app.map" > "$X86_INIT_EXPORT_DIR/$app.map"
    fi
    echo "PASS: static host-model ELF$bits $app IPC$MINIX_IPC_PAYLOAD"
done
