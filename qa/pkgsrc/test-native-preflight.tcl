#!/usr/bin/env tclsh
# Inert host regression for the exact command plan sent to MINIX. Does not
# boot a guest or execute its device/mount/package commands on the host.
source [file join [file dirname [info script]] native-preflight-commands.tcl]
set commands [dict create]
set receipts {}
set count 0
set longest 0
set failName ""
proc assert {condition message} {
    if {![uplevel 1 [list expr $condition]]} {error $message}
}
proc native_receipt {message} {global receipts; lappend receipts $message}
proc check {name command} {
    global commands count longest failName
    incr count
    assert {![dict exists $commands $name]} "duplicate check $name"
    # Use the longest signed 32-bit process ID rather than the test's PID.
    set mark "MINIXPKGQA_2147483647_$count"
    set line [preflight_line $command $mark]
    set bytes [string bytelength $line]
    assert {$bytes <= 240} "overlong $name: $bytes"
    assert {[string index $line end] eq "\r"} "missing CR $name"
    set longest [expr {max($longest, $bytes)}]
    dict set commands $name [list $mark $line]
    return [expr {$name ne $failName}]
}
native_checks ""
set baselineCount $count
assert {[dict exists $commands guest-alive] && ![dict exists $commands bmake-medium]} "unexpected no-medium plan"
set commands [dict create]
set count 0
native_checks source.iso
set allCommands $commands
set fullCount $count
assert {$fullCount > $baselineCount && [llength $receipts] == 11} "missing successful complete-plan receipts"
foreach name {bmake-installed-target pkgconf-source-id pkgconf-recipe-id pkgconf-readlink-feature pkgconf-configure-prefix pkgconf-configure-system pkgconf-configure pkgconf-configure-readlink pkgconf-native-build pkgconf-stage pkgconf-fixture pkgconf-fixture-flags pkgconf-compiler-source pkgconf-compiler-flags pkgconf-relative-parent pkgconf-absolute-parent tcl-source-id tcl-recipe-id tcl-workdir tcl-unpack tcl-configure-args tcl-configure tcl-native-build tcl-stage tcl-stage-profile tcl-stage-metadata tcl-stage-interpreter tcl-sdk-source tcl-sdk-flags tcl-sdk-build tcl-sdk-run zlib-source-id zlib-recipe-id zlib-tree-id zlib-workdir zlib-unpack zlib-native-build zlib-stage zlib-stage-version zlib-stage-metadata-path zlib-stage-libdir zlib-stage-includedir zlib-sdk-source zlib-sdk-build zlib-sdk-run zlib-pc-sdk-flags zlib-pc-sdk-args zlib-pc-sdk-build zlib-pc-sdk-run tls-tool-inventory base-openssl-inventory curl-source-id curl-recipe-id curl-workdir curl-unpack curl-configure-core curl-configure-resolver curl-configure-compression curl-configure-http curl-configure-optional curl-configure-docs curl-configure curl-libtool-shell curl-native-build curl-stage curl-stage-version curl-stage-pc-file curl-cli-fixture curl-cli-run curl-cli-compare curl-sdk-source curl-sdk-flags curl-sdk-args curl-sdk-build curl-sdk-run curl-stage-pkgconf curl-stage-pkgconf-path curl-stage-pkgconf-closure curl-pc-sdk-flags curl-pc-sdk-args curl-pc-sdk-build curl-pc-sdk-run gmake-source-id gmake-recipe-id gmake-workdir gmake-unpack gmake-confstr-probe gmake-configure-prefix gmake-configure-options gmake-configure-spawn gmake-configure gmake-configure-spawn-header gmake-configure-fallback gmake-native-bootstrap gmake-bootstrap-version gmake-stage gmake-stage-mode gmake-stage-version gmake-stage-consumer perl-source-id perl-recipe-id perl-workdir perl-private-prefix perl-unpack perl-header-portability perl-negation-portability perl-errno-portability perl-libc-probe-build perl-libc-probe-run perl-dir-probe-build perl-dir-probe-run perl-time-probe-build perl-time-probe-run perl-configure-prefix perl-configure-scripts perl-configure-profile perl-configure-install perl-configure-libraries perl-configure-libc perl-configure-dir perl-configure-dirfd perl-configure-time perl-configure perl-configure-os perl-configure-private perl-configure-header-build perl-configure-header-run perl-negation-build perl-negation-run perl-native-miniperl perl-miniperl-consumer perl-native-build perl-errno-values perl-full-time-errno perl-install-private perl-stage perl-stage-mode perl-stage-version perl-stage-time-path perl-stage-time-errno perl-stage-consumer openssl-select openssl-source-dir openssl-source-id openssl-source-digest openssl-workdir openssl-private-prefix openssl-unpack openssl-environment openssl-build-environment openssl-posix-build openssl-posix-runtime openssl-api-options openssl-configure-profile openssl-configure-private openssl-configure-optional openssl-configure openssl-config-data openssl-build openssl-install-plan openssl-stage openssl-metadata openssl-metadata-path openssl-metadata-libdir openssl-static-files openssl-sdk-flags openssl-sdk-args openssl-sdk-build openssl-sdk-run openssl-sdk-static bootstrap-medium-unmount guest-alive} {
    assert {[dict exists $allCommands $name]} "missing $name"
}
# Keep the real native feature namespace consistent across mandatory probe,
# Configure and SDK compile; MINIX string.h hides strdup in POSIX-only mode.
foreach name {openssl-posix-build openssl-configure-profile openssl-sdk-build} {
    lassign [dict get $allCommands $name] marker line
    assert {[string first {-D_POSIX_C_SOURCE=200809L} $line] >= 0 && [string first {-D_NETBSD_SOURCE=1} $line] >= 0} "OpenSSL native feature namespace drift: $name"
}
# The production formatter also refuses a future regression before sending.
set mark MINIXPKGQA_2147483647_99
set overhead [string bytelength [preflight_line x $mark]]
set boundary [string repeat x [expr {241 - $overhead}]]
assert {[string bytelength [preflight_line $boundary $mark]] == 240} "incorrect boundary"
assert {[catch {preflight_line ${boundary}x $mark}]} "overlong serial line accepted"
assert {[catch {preflight_line "echo x\necho y" $mark}]} "multiline serial command accepted"
# On a configure failure, later stage/claim is omitted, but cleanup and the
# final liveness check still run; never reinterpret an absent receipt as pass.
set commands [dict create]
set receipts {}
set count 0
set failName pkgconf-configure
native_checks source.iso
assert {![dict exists $commands pkgconf-native-build] && ![dict exists $commands pkgconf-stage]} "build executed after failed configure"
assert {[dict exists $commands bootstrap-medium-unmount] && [dict exists $commands guest-alive]} "lost cleanup/liveness"
assert {[llength $receipts] == 2} "incorrect receipts after failed configure"
# Likewise a Tcl configure failure cannot claim a later core/SDK proof.
set commands [dict create]
set receipts {}
set count 0
set failName tcl-configure
native_checks source.iso
assert {![dict exists $commands tcl-native-build] && ![dict exists $commands tcl-stage] && ![dict exists $commands tcl-sdk-run]} "Tcl executed after failed configure"
assert {[dict exists $commands bootstrap-medium-unmount] && [dict exists $commands guest-alive]} "lost Tcl cleanup/liveness"
assert {[llength $receipts] == 3} "incorrect receipts after failed Tcl configure"
# Without a successfully built and staged zlib, do not claim curl closure.
set commands [dict create]
set receipts {}
set count 0
set failName zlib-native-build
native_checks source.iso
assert {![dict exists $commands zlib-stage] && ![dict exists $commands curl-configure] && ![dict exists $commands curl-pc-sdk-run]} "consumer executed after failed zlib build"
assert {[dict exists $commands bootstrap-medium-unmount] && [dict exists $commands guest-alive]} "lost zlib cleanup/liveness"
assert {[llength $receipts] == 4} "incorrect receipts after failed zlib build"
# A curl configure failure must not claim core, CLI, or SDK success.
set commands [dict create]
set receipts {}
set count 0
set failName curl-configure
native_checks source.iso
assert {![dict exists $commands curl-native-build] && ![dict exists $commands curl-stage] && ![dict exists $commands curl-sdk-run]} "curl executed after failed configure"
assert {[dict exists $commands bootstrap-medium-unmount] && [dict exists $commands guest-alive]} "lost curl cleanup/liveness"
assert {[llength $receipts] == 5} "incorrect receipts after failed curl configure"
# A missing pkgconf closure may leave the direct core receipt intact,
# but must not claim the additional pkgconf-linked SDK receipt.
set commands [dict create]
set receipts {}
set count 0
set failName curl-stage-pkgconf-closure
native_checks source.iso
assert {[dict exists $commands curl-sdk-run] && ![dict exists $commands curl-pc-sdk-build] && ![dict exists $commands curl-pc-sdk-run]} "consumer executed after failed pkgconf closure"
assert {[dict exists $commands bootstrap-medium-unmount] && [dict exists $commands guest-alive]} "lost closure cleanup/liveness"
assert {[llength $receipts] == 6} "incorrect receipts after failed pkgconf closure"
# A missing baseline/feature receipt is not a fallback selection.
set commands [dict create]
set receipts {}
set count 0
set failName gmake-confstr-probe
native_checks source.iso
assert {![dict exists $commands gmake-configure] && ![dict exists $commands gmake-native-bootstrap] && ![dict exists $commands gmake-stage-consumer]} "GNU make attempted after failed API baseline"
assert {[dict exists $commands bootstrap-medium-unmount] && [dict exists $commands guest-alive]} "lost GNU make probe cleanup/liveness"
assert {[llength $receipts] == 7} "incorrect receipts after failed GNU make API probe"
# GNU make bootstrap failure cannot claim the core build-tool receipt.
set commands [dict create]
set receipts {}
set count 0
set failName gmake-native-bootstrap
native_checks source.iso
assert {![dict exists $commands gmake-stage] && ![dict exists $commands gmake-stage-consumer]} "GNU make consumer executed after failed bootstrap"
assert {[dict exists $commands bootstrap-medium-unmount] && [dict exists $commands guest-alive]} "lost GNU make cleanup/liveness"
assert {[llength $receipts] == 7} "incorrect receipts after failed GNU make bootstrap"
# An unsafe Configure destination cannot run even the bootstrap; a later
# unsafe installation plan cannot run install or claim the full interpreter.
foreach {failed absent expected} {perl-header-portability perl-configure 8 perl-negation-portability perl-configure 8 perl-errno-portability perl-configure 8 perl-libc-probe-build perl-configure 8 perl-libc-probe-run perl-configure 8 perl-dir-probe-build perl-configure 8 perl-dir-probe-run perl-configure 8 perl-time-probe-build perl-configure 8 perl-time-probe-run perl-configure 8 perl-configure-private perl-native-miniperl 8 perl-configure-header-build perl-native-miniperl 8 perl-configure-header-run perl-native-miniperl 8 perl-negation-build perl-native-miniperl 8 perl-negation-run perl-native-miniperl 8 perl-errno-values perl-stage 9 perl-full-time-errno perl-stage 9 perl-stage-time-path perl-stage-consumer 9 perl-stage-time-errno perl-stage-consumer 9 perl-install-private perl-stage 9} {
    set commands [dict create]
    set receipts {}
    set count 0
    set failName $failed
    native_checks source.iso
    assert {![dict exists $commands $absent] && ![dict exists $commands perl-stage-consumer]} "Perl attempted after rejected install plan"
    assert {[dict exists $commands bootstrap-medium-unmount] && [dict exists $commands guest-alive]} "lost Perl cleanup/liveness"
    assert {[llength $receipts] == $expected} "incorrect receipts after rejected Perl plan"
}
foreach {failed absent} {openssl-source-digest openssl-unpack openssl-posix-runtime openssl-configure openssl-config-data openssl-build openssl-build openssl-stage openssl-install-plan openssl-stage openssl-sdk-build openssl-sdk-run} {
    set commands [dict create]; set receipts {}; set count 0; set failName $failed
    native_checks source.iso
    assert {![dict exists $commands $absent] && [llength $receipts] == 10} "OpenSSL ran after failed step $failed"
    assert {[dict exists $commands bootstrap-medium-unmount] && [dict exists $commands guest-alive]} "lost OpenSSL cleanup"
}
set commands [dict create]; set receipts {}; set count 0; set failName ""
native_checks source.iso 3.5.10
assert {[string first {osslver=3.5.10} [lindex [dict get $commands openssl-select] 1]] >= 0} "explicit LTS selection missing"
assert {[lsearch -exact $receipts {MINIX_OPENSSL_CORE_STAGED_PREFIX_OK 3.5.10 (not TLS production or installed pkgsrc)}] >= 0} "missing explicit LTS receipt"
assert {[catch {native_checks source.iso 4.0}]} "unknown candidate accepted"
# Test the exact emitted shell lines with an inert configure fixture, preserving
# positional arguments across checks and paths containing spaces. No actual
# package commands, mounts, or device paths are executed in these tests.
set tmp [exec mktemp -d /tmp/minix-serial-plan.XXXXXX]
try {
    set qa [file join $tmp {qa with spaces}]
    file mkdir [file join $qa prefix lib pkgconfig] [file join $qa media]
    set f [open [file join $qa media probe-pkgconf-readlink.sh] w]
    puts $f {printf '%s\n' no}
    close $f
    set f [open [file join $qa configure] w]
    puts $f {printf '%s\n' "MAKE=$MAKE" "readlinkat=$ac_cv_have_decl_readlinkat" "$@"}
    close $f
    set script {qa=$1; cd "$qa" || exit 1}
    append script \n
    set expected ""
    foreach name {pkgconf-readlink-feature pkgconf-prefix pkgconf-configure-prefix pkgconf-configure-system pkgconf-configure} {
        lassign [dict get $allCommands $name] marker line
        append script [string trimright $line \r] \n
        if {$name eq "pkgconf-configure"} {
            append expected "MAKE=$qa/prefix/bin/bmake\nreadlinkat=no\n--prefix=$qa/prefix\n--disable-shared\n--enable-static\n--with-pkg-config-dir=$qa/prefix/lib/pkgconfig:$qa/prefix/share/pkgconfig\n--with-system-libdir=/usr/lib\n--with-system-includedir=/usr/include\n"
        }
        append expected ${marker}_PASS \n
    }
    foreach name {pkgconf-fixture-path pkgconf-fixture pkgconf-fixture-flags pkgconf-compiler-source} {
        lassign [dict get $allCommands $name] marker line
        append script [string trimright $line \r] \n
        append expected ${marker}_PASS \n
    }
    assert {[exec sh -c $script sh $qa] eq [string trimright $expected \n]} "shell argument or receipt mismatch"
    set f [open [file join $qa prefix lib pkgconfig native-smoke.pc] r]
    set pc [read $f]; close $f
    assert {$pc eq "prefix=$qa/prefix\nName: native-smoke\nDescription: Offline native QA\nVersion: 1.2.3\nCflags: -DMINIX_PKGCONF_SMOKE=123\n"} "split .pc fixture mismatch"
    set f [open [file join $qa fixture.c] r]
    set c [read $f]; close $f
    assert {$c eq "int main(void){return MINIX_PKGCONF_SMOKE != 123;}\n"} "split compiler fixture mismatch"
    set f [open [file join $qa configure] w]
    puts $f {exit 7}
    close $f
    set script {qa=$1; cd "$qa" || exit 1}
    append script \n
    set expected ""
    foreach name {pkgconf-readlink-feature pkgconf-prefix pkgconf-configure-prefix pkgconf-configure-system pkgconf-configure} {
        lassign [dict get $allCommands $name] marker line
        append script [string trimright $line \r] \n
        if {$name eq "pkgconf-configure"} {
            append expected ${marker}_FAIL \n
        } else {
            append expected ${marker}_PASS \n
        }
    }
    assert {[exec sh -c $script sh $qa] eq [string trimright $expected \n]} "failed configure did not emit failure receipt"
    # Exercise GNU make's exact emitted option plan for both measured API
    # results. Keep configure automatic on yes; append only the documented
    # --disable-posix-spawn option after a successful no result.
    set f [open [file join $qa configure] w]
    puts $f {printf '%s\n' "CC=$CC" "$@"}
    close $f
    foreach feature {yes no} {
        set f [open [file join $qa media probe-gmake-confstr.sh] w]
        puts $f "printf '%s\\n' $feature"
        close $f
        set script {qa=$1; prefix="$qa/prefix"; cd "$qa" || exit 1}
        append script \n
        set expected ""
        foreach name {gmake-confstr-probe gmake-configure-prefix gmake-configure-options gmake-configure-spawn gmake-configure} {
            lassign [dict get $allCommands $name] marker line
            append script [string trimright $line \r] \n
            if {$name eq "gmake-configure"} {
                append expected "CC=cc\n--prefix=$qa/prefix\n--program-prefix=g\n--disable-nls\n--without-libintl-prefix\n--without-libiconv-prefix\n--without-guile\nac_cv_func_getloadavg_setgid=no\n"
                if {$feature eq "no"} {append expected "--disable-posix-spawn\n"}
            }
            append expected ${marker}_PASS \n
        }
        assert {[exec sh -c $script sh $qa] eq [string trimright $expected \n]} "GNU make feature-dependent options or receipt mismatch"
    }
    # Perl's paths and native library list remain distinct arguments in
    # the exact generated shell plan, including paths with spaces.
    set perlprefix [file join $qa {perl prefix}]
    set f [open [file join $qa Configure] w]
    puts $f {printf '%s\n' "$@"}
    close $f
    set script {qa=$1; prefix="$qa/prefix"; perlprefix="$qa/perl prefix"; cd "$qa" || exit 1}
    append script \n
    set expected ""
    foreach name {perl-configure-prefix perl-configure-scripts perl-configure-profile perl-configure-install perl-configure-libraries perl-configure-libc perl-configure-dir perl-configure-dirfd perl-configure-time perl-configure} {
        lassign [dict get $allCommands $name] marker line
        append script [string trimright $line \r] \n
        if {$name eq "perl-configure"} {
            append expected "-des\n-Dprefix=$perlprefix\n-Dsiteprefix=$perlprefix\n-Dvendorprefix=$perlprefix\n-Dscriptdir=$perlprefix/bin\n-Dsitescript=$perlprefix/bin\n-Dvendorscript=$perlprefix/bin\n-Dcc=cc\n-Dmake=$qa/prefix/bin/gmake\n-Uuseithreads\n-Uuseshrplib\n-Uusemymalloc\n-Uinstallusrbinperl\n-Dman1dir=none\n-Dman3dir=none\n-Dlibswanted=m crypt c\n-Dglibpth=/usr/lib\n-Dd_setenv=define\n-Dd_unsetenv=define\n-Dd_time=define\n-Dtimetype=time_t\n-Di_dirent=define\n-Dd_readdir=define\n-Dd_seekdir=define\n-Dd_telldir=define\n-Dd_rewinddir=define\n-Dd_closedir=define\n-Dd_dirfd=define\n-Dd_fdopendir=define\n-Dd_gettimeod=define\n-Dd_nanosleep=define\n-Dd_getitimer=define\n-Dd_setitimer=define\n"
        }
        append expected ${marker}_PASS \n
    }
    assert {[exec sh -c $script sh $qa] eq [string trimright $expected \n]} "Perl configure arguments or receipt mismatch"
    # Exact OpenSSL Configure lines with spaces and a measured optional profile.
    set osslqa [file join $qa {openssl space}]
    set osslp [file join $osslqa prefix]
    file mkdir [file join $perlprefix bin] $osslqa
    set f [open [file join $perlprefix bin perl] w]
    puts $f {#!/bin/sh}
    puts $f {printf '%s\n' "PERL=$PERL" "$@"}
    close $f
    file attributes [file join $perlprefix bin perl] -permissions 0755
    set f [open [file join $osslqa options] w]
    puts $f { no-threads no-async}
    close $f
    set script {qa=$1; perlprefix="$qa/perl prefix"; osslqa="$qa/openssl space"; osslp="$osslqa/prefix"; cd "$qa" || exit 1}
    append script \n
    set expected ""
    foreach name {openssl-select openssl-configure-profile openssl-configure-private openssl-configure-optional openssl-configure} {
        lassign [dict get $allCommands $name] marker line
        append script [string trimright $line \r] \n
        if {$name eq "openssl-configure"} {
            append expected "PERL=$perlprefix/bin/perl\n../openssl-4.1.1/Configure\nBSD-x86-elf\nno-shared\nno-asm\n-std=c99\n-D_POSIX_C_SOURCE=200809L\n-D_NETBSD_SOURCE=1\n--prefix=$osslp\n--libdir=lib\n--openssldir=$osslp/ssl\nno-threads\nno-async\n"
        }
        append expected ${marker}_PASS \n
    }
    assert {[exec sh -c $script sh $qa] eq [string trimright $expected \n]} "OpenSSL configure arguments or receipt mismatch"
} finally {
    file delete -force $tmp
}
puts "SERIAL_PLAN_HOST_PASS ($baselineCount baseline/$fullCount full commands, maximum $longest bytes, no native qualification)"
