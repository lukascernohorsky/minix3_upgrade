# Shared by the actual Expect session and the host serial-plan regression.
# Limit the complete transmitted line (including both receipt markers and CR),
# with margin below the observed 255-byte guest serial input limit.
proc preflight_line {command mark} {
    set line "$command && echo ${mark}_PASS || echo ${mark}_FAIL\r"
    if {[regexp {[\r\n]} $command] || [string bytelength $line] > 240} {
        error "serial line exceeds 240 bytes or is not a single line"
    }
    return $line
}
proc native_receipt {message} {puts $message}
proc native_checks {media} {
    global timeout
    check native-os {uname -a; test "$(uname -s | tr A-Z a-z)" = minix}
    check root {test "$(id -u)" = 0}
    check installed-root {test ! -e /CD && mount | grep '^/dev/c0d0p0s0 on / '}
    check path {PATH=/usr/pkg/bin:/usr/pkg/sbin:/bin:/usr/bin:/sbin:/usr/sbin; export PATH}
    check cc {cc --version}
    check c17-source {printf '%s\n' 'int main(void){return 0;}' > /tmp/minix-pkgsrc-c17.c}
    check c17-build {cc -std=c17 /tmp/minix-pkgsrc-c17.c -o /tmp/minix-pkgsrc-c17}
    check c17-runtime {/tmp/minix-pkgsrc-c17}
    check bmake {command -v bmake && bmake -V MAKE_VERSION}
    check pkg-add {command -v pkg_add}
    check pkg-info {command -v pkg_info}
    check pkg-delete {command -v pkg_delete}
    check pkg-config {command -v pkg-config}
    check tcl {command -v tclsh}
    check curl {pkg-config --exists 'libcurl >= 7.62'}
    check openssl {pkg-config --exists 'libcrypto >= 3.0' 'libcrypto < 4.0'}
    check tk {pkg-config --exists 'tcl >= 8.6' 'tk >= 8.6'}
    # The optional offline source medium is never a substitute for installed
    # pkgsrc.  Native bmake is built and executed in a disposable snapshot only.
    if {$media ne ""} {
        set ready [check bmake-workdir {qa=$(mktemp -d /tmp/bmake-qa.XXXXXX) && mkdir "$qa/media" "$qa/build" "$qa/prefix" "$qa/prefix/bin" "$qa/prefix/share" "$qa/consumer"}]
        set mounted 0
        if {$ready} {set mounted [check bmake-medium {mount -r -t isofs /dev/c0d1 "$qa/media"}]; set ready $mounted}
        if {$ready} {set ready [check bmake-source-id {grep -qx 'pkgsrc_commit=b2f8eccced0d3f2789c4c712c88322c0c80da70d' "$qa/media/SOURCE.txt"}]}
        if {$ready} {set ready [check bmake-unpack {cd "$qa" && tar xf media/bmake.tar && tar xf media/mkfiles.tar}]}
        if {$ready} {set ready [check bmake-mk-install {mv "$qa/mkfiles" "$qa/prefix/share/mk" && test -f "$qa/prefix/share/mk/sys.mk"}]}
        if {$ready} {
            set timeout 300
            set ready [check bmake-configure {cd "$qa/build" && sh ../bmake/configure --with-default-sys-path="$qa/prefix/share/mk"}]
        }
        if {$ready} {
            set timeout 600
            set ready [check bmake-native-build {cd "$qa/build" && sh ./make-bootstrap.sh}]
        }
        set timeout 60
        if {$ready} {set ready [check bmake-native-version {test "$(./bmake -r -V MAKE_VERSION)" = 20240909}]}
        if {$ready} {set ready [check bmake-native-makefile {printf 'all:\n\t@echo BMAKE_NATIVE_SMOKE_OK\n' > smoke.mk}]}
        if {$ready} {set ready [check bmake-native-run {test "$(./bmake -r -f smoke.mk all)" = BMAKE_NATIVE_SMOKE_OK}]}
        if {$ready} {native_receipt "MINIX_BMAKE_NATIVE_BOOTSTRAP_SMOKE_OK (not installed pkgsrc)"}
        # Exercise the staged binary without -r or any build-directory paths.
        if {$ready} {set ready [check bmake-stage {cp ./bmake "$qa/prefix/bin/bmake" && test -x "$qa/prefix/bin/bmake"}]}
        if {$ready} {set ready [check bmake-installed-version {cd "$qa/consumer" && test "$("$qa/prefix/bin/bmake" -V MAKE_VERSION)" = 20240909}]}
        if {$ready} {set ready [check bmake-installed-syspath {test "$("$qa/prefix/bin/bmake" -V .SYSPATH)" = "$qa/prefix/share/mk"}]}
        if {$ready} {set ready [check bmake-installed-target {printf 'all:\n\t@echo BMAKE_INSTALLED_SMOKE_OK\n' > Makefile && test "$("$qa/prefix/bin/bmake" all)" = BMAKE_INSTALLED_SMOKE_OK}]}
        if {$ready} {native_receipt "MINIX_BMAKE_STAGED_PREFIX_OK (not installed pkgsrc)"}
        # Build the locked pkgconf source using the newly staged native bmake.
        # Static libpkgconf keeps this test independent of system library paths.
        if {$ready} {set ready [check pkgconf-source-id {grep -qx 'pkgconf_version=3.0.11' "$qa/media/PKGCONF.txt"}]}
        if {$ready} {set ready [check pkgconf-recipe-id {grep -qx 'pkgconf_recipe=1201c72202d5a3c3bd42df65422939c7a8b33962' "$qa/media/PKGCONF.txt"}]}
        if {$ready} {set ready [check pkgconf-unpack {cd "$qa" && tar xf media/pkgconf.tar && cd pkgconf-3.0.11}]}
        # Select the existing upstream readlink fallback only when ordinary
        # readlink works but readlinkat cannot compile/link/run correctly.
        if {$ready} {set ready [check pkgconf-readlink-feature {readlinkat=$(sh "$qa/media/probe-pkgconf-readlink.sh") && case "$readlinkat" in yes|no) :;; *) false;; esac}]}
        # The MINIX serial input line is bounded; keep each configure argument
        # as a shell positional parameter and preserve its quoting via "$@".
        if {$ready} {set ready [check pkgconf-prefix {prefix="$qa/prefix"; pkgdirs="$prefix/lib/pkgconfig:$prefix/share/pkgconfig"}]}
        if {$ready} {set ready [check pkgconf-configure-prefix {set -- --prefix="$prefix" --disable-shared --enable-static --with-pkg-config-dir="$pkgdirs"}]}
        if {$ready} {set ready [check pkgconf-configure-system {set -- "$@" --with-system-libdir=/usr/lib --with-system-includedir=/usr/include}]}
        if {$ready} {
            set timeout 600
            set ready [check pkgconf-configure {ac_cv_have_decl_readlinkat="$readlinkat" MAKE="$prefix/bin/bmake" sh ./configure "$@"}]
        }
        if {$ready} {set ready [check pkgconf-configure-readlink {case "$readlinkat" in yes) n=1;; no) n=0;; esac; grep -qx "#define HAVE_DECL_READLINKAT $n" libpkgconf/config.h}]}
        if {$ready} {
            set timeout 900
            set ready [check pkgconf-native-build {"$qa/prefix/bin/bmake"}]
        }
        if {$ready} {
            set timeout 300
            set ready [check pkgconf-stage {"$qa/prefix/bin/bmake" install && ln -s pkgconf "$qa/prefix/bin/pkg-config"}]
        }
        set timeout 60
        if {$ready} {set ready [check pkgconf-stage-version {cd "$qa/consumer" && test "$("$qa/prefix/bin/pkg-config" --version)" = 3.0.11}]}
        if {$ready} {set ready [check pkgconf-fixture-path {pc="$prefix/lib/pkgconfig/native-smoke.pc"}]}
        if {$ready} {set ready [check pkgconf-fixture {printf '%s\n' "prefix=$prefix" 'Name: native-smoke' 'Description: Offline native QA' 'Version: 1.2.3' > "$pc"}]}
        if {$ready} {set ready [check pkgconf-fixture-flags {printf '%s\n' 'Cflags: -DMINIX_PKGCONF_SMOKE=123' >> "$pc"}]}
        if {$ready} {set ready [check pkgconf-query {unset PKG_CONFIG_PATH PKG_CONFIG_LIBDIR; test "$("$qa/prefix/bin/pkg-config" --modversion native-smoke)" = 1.2.3}]}
        if {$ready} {set ready [check pkgconf-constraint {"$qa/prefix/bin/pkg-config" --exists 'native-smoke >= 1.2' && ! "$qa/prefix/bin/pkg-config" --exists 'native-smoke >= 2.0'}]}
        if {$ready} {set ready [check pkgconf-compiler-source {printf '%s\n' 'int main(void){return MINIX_PKGCONF_SMOKE != 123;}' > fixture.c}]}
        if {$ready} {set ready [check pkgconf-compiler-flags {cc $("$qa/prefix/bin/pkg-config" --cflags native-smoke) fixture.c -o fixture && ./fixture}]}
        # Exercise the actual upstream symlink resolver in either selected
        # feature path, comparing the file's parent rather than the link's.
        if {$ready} {set ready [check pkgconf-link-fixture {targetdir="$prefix/lib/pkgconfig/qa-target" && mkdir "$targetdir" && cp "$pc" "$targetdir/linked.pc"}]}
        if {$ready} {set ready [check pkgconf-relative-link {ln -s qa-target/linked.pc "$prefix/lib/pkgconfig/native-relative.pc"}]}
        if {$ready} {set ready [check pkgconf-absolute-link {ln -s "$targetdir/linked.pc" "$prefix/lib/pkgconfig/native-absolute.pc"}]}
        if {$ready} {set ready [check pkgconf-relative-parent {test "$("$prefix/bin/pkg-config" --variable=pcfiledir native-relative)" = "$targetdir"}]}
        if {$ready} {set ready [check pkgconf-absolute-parent {test "$("$prefix/bin/pkg-config" --variable=pcfiledir native-absolute)" = "$targetdir"}]}
        if {$ready} {native_receipt "MINIX_PKGCONF_STAGED_PREFIX_OK (not installed pkgsrc)"}
        # An independent core-only Tcl prerequisite proof using the exact
        # locked source, upstream supported static/unthreaded options, and
        # the already staged bmake/pkgconf. No package or Tk installation.
        if {$ready} {set ready [check tcl-source-id {grep -qx 'tcl_version=8.6.18' "$qa/media/TCL.txt"}]}
        if {$ready} {set ready [check tcl-recipe-id {grep -qx 'tcl_recipe=03d552f96d577db05fd891bb0affd385a7506a74' "$qa/media/TCL.txt"}]}
        if {$ready} {set ready [check tcl-workdir {tclqa=$(sh "$qa/media/tcl-workspace.sh" "$qa" "$prefix") && test -d "$tclqa"}]}
        if {$ready} {
            set timeout 600
            set ready [check tcl-unpack {cd "$tclqa" && tar xf "$qa/media/tcl.tar" && mkdir build && cd build}]
        }
        if {$ready} {set ready [check tcl-configure-args {set -- --prefix="$prefix" --disable-shared --disable-threads --without-tzdata}]}
        if {$ready} {
            set timeout 900
            set ready [check tcl-configure {CC=cc MAKE="$prefix/bin/bmake" sh ../tcl8.6.18/unix/configure "$@"}]
        }
        if {$ready} {
            set timeout 3600
            set ready [check tcl-native-build {"$prefix/bin/bmake" binaries}]
        }
        if {$ready} {
            set timeout 600
            set ready [check tcl-stage {"$prefix/bin/bmake" install-binaries install-libraries install-msgs install-headers}]
        }
        set timeout 60
        if {$ready} {set ready [check tcl-stage-profile {. "$prefix/lib/tclConfig.sh" && test "$TCL_SHARED_BUILD:$TCL_THREADS:$TCL_LIB_FILE" = '0:0:libtcl8.6.a'}]}
        if {$ready} {set ready [check tcl-stage-metadata {test "$("$prefix/bin/pkg-config" --modversion tcl)" = 8.6.18}]}
        if {$ready} {set ready [check tcl-stage-interpreter {cd "$qa/consumer" && unset TCL_LIBRARY TCLLIBPATH && "$prefix/bin/tclsh8.6" "$qa/media/tcl-core-smoke.tcl" "$prefix"}]}
        if {$ready} {set ready [check tcl-sdk-source {cp "$qa/media/tcl-core-sdk.c" tcl-core-sdk.c}]}
        if {$ready} {set ready [check tcl-sdk-flags {set -- $TCL_LIBS}]}
        if {$ready} {set ready [check tcl-sdk-build {cc -I"$prefix/include" tcl-core-sdk.c "$prefix/lib/$TCL_LIB_FILE" "$@" -o tcl-core-sdk}]}
        if {$ready} {set ready [check tcl-sdk-run {./tcl-core-sdk "$prefix/lib/tcl8.6"}]}
        if {$ready} {native_receipt "MINIX_TCL_CORE_STAGED_PREFIX_OK (not installed pkgsrc or Tk)"}
        # Return to the ordinary guest before the final liveness check. The
        # disposable SATA snapshot still discards all temporary-prefix writes.
        if {$mounted} {check bootstrap-medium-unmount {cd / && umount "$qa/media"}}
    }
    check guest-alive {test "$(id -u)" = 0}
}
