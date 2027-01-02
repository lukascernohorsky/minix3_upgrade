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
proc native_checks {media {openssl_version 4.1.1}} {
    if {$openssl_version ni {4.1.1 3.5.10}} {error "unknown OpenSSL candidate"}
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
        # zlib metadata is a real missing dependency from the prior curl
        # proof. Build the exact vendored recipe source and install its
        # static archive, public headers and recipe-rendered .pc together.
        if {$ready} {set ready [check zlib-source-id {grep -qx 'zlib_version=1.3.1' "$qa/media/ZLIB.txt"}]}
        if {$ready} {set ready [check zlib-recipe-id {grep -qx 'zlib_recipe=26353ab1a5d3ea6c843feb1b7202bbf695ea9598' "$qa/media/ZLIB.txt"}]}
        if {$ready} {set ready [check zlib-tree-id {grep -qx 'zlib_tree=9942e33600f3dd79bb47144e5731e1d7d18ef72f' "$qa/media/ZLIB.txt"}]}
        if {$ready} {set ready [check zlib-workdir {zlibqa=$(sh "$qa/media/tcl-workspace.sh" "$qa" "$prefix" zlib) && test -d "$zlibqa"}]}
        if {$ready} {set ready [check zlib-unpack {cd "$zlibqa" && tar xf "$qa/media/zlib.tar" && cd zlib}]}
        if {$ready} {
            set timeout 600
            set ready [check zlib-native-build {"$prefix/bin/bmake" CC=cc CFLAGS=-O2 libz.a}]
        }
        set timeout 60
        if {$ready} {set ready [check zlib-stage {sh "$qa/media/stage-zlib-core.sh" "$zlibqa/zlib" "$prefix"}]}
        if {$ready} {set ready [check zlib-stage-version {test "$("$prefix/bin/pkg-config" --modversion zlib)" = 1.3.1}]}
        if {$ready} {set ready [check zlib-stage-metadata-path {test "$("$prefix/bin/pkg-config" --path zlib)" = "$prefix/lib/pkgconfig/zlib.pc"}]}
        if {$ready} {set ready [check zlib-stage-libdir {test "$("$prefix/bin/pkg-config" --variable=libdir zlib)" = "$prefix/lib"}]}
        if {$ready} {set ready [check zlib-stage-includedir {test "$("$prefix/bin/pkg-config" --variable=includedir zlib)" = "$prefix/include"}]}
        if {$ready} {set ready [check zlib-sdk-source {cd "$qa/consumer" && cp "$qa/media/zlib-core-sdk.c" zlib-core-sdk.c}]}
        if {$ready} {set ready [check zlib-sdk-build {cc -I"$prefix/include" zlib-core-sdk.c "$prefix/lib/libz.a" -o zlib-core-sdk}]}
        if {$ready} {set ready [check zlib-sdk-run {test ! -e zlib-smoke.gz && ./zlib-core-sdk "$qa/consumer/zlib-smoke.gz"}]}
        if {$ready} {set ready [check zlib-pc-sdk-flags {zflags=$("$prefix/bin/pkg-config" --cflags --static --libs zlib) && test -n "$zflags"}]}
        if {$ready} {set ready [check zlib-pc-sdk-args {set -- $zflags}]}
        if {$ready} {set ready [check zlib-pc-sdk-build {cc zlib-core-sdk.c "$@" -o zlib-core-sdk-pc}]}
        if {$ready} {set ready [check zlib-pc-sdk-run {test ! -e zlib-pc-smoke.gz && ./zlib-core-sdk-pc "$qa/consumer/zlib-pc-smoke.gz"}]}
        if {$ready} {native_receipt "MINIX_ZLIB_CORE_STAGED_PREFIX_OK (not installed pkgsrc)"}
        # Inventory real TLS-toolchain executables without asserting that
        # OpenSSL 3, Perl or GNU make are present or changing their setup.
        check tls-tool-inventory {for tool in openssl perl gmake; do command -v "$tool" || echo "$tool absent"; done}
        check base-openssl-inventory {if command -v openssl >/dev/null 2>&1; then openssl version; else echo 'openssl CLI absent'; fi}
        # Independent curl core build. OpenSSL 3 is not yet a qualified
        # dependency; select the supported no-TLS profile explicitly. The
        # tests only use the private local file fixture, never the network.
        if {$ready} {set ready [check curl-source-id {grep -qx 'curl_version=8.24.0' "$qa/media/CURL.txt"}]}
        if {$ready} {set ready [check curl-recipe-id {grep -qx 'curl_recipe=40065ba7a1db15c9327b5f7d2fe9fadee7da8eca' "$qa/media/CURL.txt"}]}
        if {$ready} {set ready [check curl-workdir {curlqa=$(sh "$qa/media/tcl-workspace.sh" "$qa" "$prefix" curl) && test -d "$curlqa"}]}
        if {$ready} {
            set timeout 600
            set ready [check curl-unpack {cd "$curlqa" && tar xf "$qa/media/curl.tar" && mkdir build && cd build}]
        }
        if {$ready} {set ready [check curl-configure-core {set -- --prefix="$prefix" --disable-shared --enable-static --without-ssl}]}
        if {$ready} {set ready [check curl-configure-resolver {set -- "$@" --disable-threaded-resolver --disable-ares --with-zlib="$prefix"}]}
        if {$ready} {set ready [check curl-configure-compression {set -- "$@" --without-brotli --without-zstd --without-libpsl --without-libidn2}]}
        if {$ready} {set ready [check curl-configure-http {set -- "$@" --without-nghttp2 --without-nghttp3 --without-ngtcp2}]}
        if {$ready} {set ready [check curl-configure-optional {set -- "$@" --without-libssh --without-libssh2 --without-gssapi --without-libgsasl}]}
        if {$ready} {set ready [check curl-configure-docs {set -- "$@" --disable-ldap --disable-ldaps --without-libuv --disable-manual --disable-docs}]}
        if {$ready} {
            set timeout 900
            set ready [check curl-configure {CC=cc MAKE="$prefix/bin/bmake" PKG_CONFIG="$prefix/bin/pkg-config" sh ../curl-8.24.0/configure "$@"}]
        }
        # libtool's upstream += fast-path is optional. Probe the actual
        # shell once; supported _G_HAVE_PLUSEQ_OP selects its portable
        # assignment fallback on old sh, rather than retrying noisy probes.
        if {$ready} {set ready [check curl-libtool-shell {lt_append=no; if sh -c 'v=a; v+=" b"; test "$v" = "a b"' 2>/dev/null; then lt_append=yes; fi; echo "libtool append=$lt_append"}]}
        if {$ready} {
            set timeout 3600
            set ready [check curl-native-build {_G_HAVE_PLUSEQ_OP="$lt_append" "$prefix/bin/bmake"}]
        }
        if {$ready} {
            set timeout 600
            set ready [check curl-stage {_G_HAVE_PLUSEQ_OP="$lt_append" "$prefix/bin/bmake" install}]
        }
        set timeout 60
        if {$ready} {set ready [check curl-stage-version {cd "$qa/consumer" && test "$("$prefix/bin/curl-config" --version)" = 'libcurl 8.24.0'}]}
        if {$ready} {set ready [check curl-stage-pc-file {grep -qx 'Version: 8.24.0' "$prefix/lib/pkgconfig/libcurl.pc"}]}
        if {$ready} {set ready [check curl-cli-fixture {printf 'MINIX\000\200\377\n' > curl-smoke.bin}]}
        if {$ready} {set ready [check curl-cli-run {"$prefix/bin/curl" -q --proto '=file' --proto-redir '=file' -sS -o curl-cli.bin "file://$qa/consumer/curl-smoke.bin"}]}
        if {$ready} {set ready [check curl-cli-compare {cmp curl-smoke.bin curl-cli.bin}]}
        if {$ready} {set ready [check curl-sdk-source {cp "$qa/media/curl-core-sdk.c" curl-core-sdk.c}]}
        if {$ready} {set ready [check curl-sdk-flags {curl_libs=$("$prefix/bin/curl-config" --static-libs) && test -n "$curl_libs"}]}
        if {$ready} {set ready [check curl-sdk-args {set -- $curl_libs; test "$1" = "$prefix/lib/libcurl.a"}]}
        if {$ready} {set ready [check curl-sdk-build {cc -DCURL_STATICLIB -I"$prefix/include" -L"$prefix/lib" curl-core-sdk.c "$@" -o curl-core-sdk}]}
        if {$ready} {set ready [check curl-sdk-run {./curl-core-sdk "$qa/consumer/curl-smoke.bin"}]}
        if {$ready} {native_receipt "MINIX_CURL_CORE_STAGED_PREFIX_OK (not TLS or installed pkgsrc)"}
        # Resolve the full staged dependency closure and compile a second
        # consumer from actual pkgconf flags, not a guessed .pc file.
        if {$ready} {set ready [check curl-stage-pkgconf {test "$("$prefix/bin/pkg-config" --modversion libcurl)" = 8.24.0}]}
        if {$ready} {set ready [check curl-stage-pkgconf-path {test "$("$prefix/bin/pkg-config" --path libcurl)" = "$prefix/lib/pkgconfig/libcurl.pc"}]}
        if {$ready} {set ready [check curl-stage-pkgconf-closure {"$prefix/bin/pkg-config" --static --libs libcurl && "$prefix/bin/pkg-config" --exists 'libcurl >= 7.62'}]}
        if {$ready} {set ready [check curl-pc-sdk-flags {curl_pc_flags=$("$prefix/bin/pkg-config" --cflags --static --libs libcurl) && test -n "$curl_pc_flags"}]}
        if {$ready} {set ready [check curl-pc-sdk-args {set -- $curl_pc_flags}]}
        if {$ready} {set ready [check curl-pc-sdk-build {cc curl-core-sdk.c "$@" -o curl-core-sdk-pc}]}
        if {$ready} {set ready [check curl-pc-sdk-run {./curl-core-sdk-pc "$qa/consumer/curl-smoke.bin"}]}
        if {$ready} {native_receipt "MINIX_CURL_PKGCONF_STAGED_SDK_OK (not TLS or installed pkgsrc)"}
        # OpenSSL 3 requires GNU make and Perl. Qualify GNU make first via
        # upstream's documented configure + shell bootstrap (no existing
        # GNU make required), then install its own executable into the
        # private prefix. This is not a full package registration/test suite.
        if {$ready} {set ready [check gmake-source-id {grep -qx 'gmake_version=4.4.1' "$qa/media/GMAKE.txt"}]}
        if {$ready} {set ready [check gmake-recipe-id {grep -qx 'gmake_recipe=e5f3d0589d536f650cd0ccf2f0c0c5a7bf1f1241' "$qa/media/GMAKE.txt"}]}
        if {$ready} {set ready [check gmake-workdir {gmakeqa=$(sh "$qa/media/tcl-workspace.sh" "$qa" "$prefix" gmake) && test -d "$gmakeqa"}]}
        if {$ready} {set ready [check gmake-unpack {cd "$gmakeqa" && tar xf "$qa/media/gmake.tar" && cd make-4.4.1}]}
        # Upstream posix_spawn also needs confstr, which configure does not
        # check. Use its documented fork/exec option only after measuring
        # unavailable confstr and verifying the real fork/exec baseline.
        if {$ready} {set ready [check gmake-confstr-probe {gmake_confstr=$(sh "$qa/media/probe-gmake-confstr.sh") && case "$gmake_confstr" in yes|no) :;; *) false;; esac}]}
        if {$ready} {set ready [check gmake-configure-prefix {set -- --prefix="$prefix" --program-prefix=g --disable-nls}]}
        if {$ready} {set ready [check gmake-configure-options {set -- "$@" --without-libintl-prefix --without-libiconv-prefix --without-guile ac_cv_func_getloadavg_setgid=no}]}
        if {$ready} {set ready [check gmake-configure-spawn {case "$gmake_confstr" in no) set -- "$@" --disable-posix-spawn;; yes) :;; *) false;; esac}]}
        if {$ready} {
            set timeout 900
            set ready [check gmake-configure {CC=cc sh ./configure "$@"}]
        }
        if {$ready} {set ready [check gmake-configure-spawn-header {grep -E '^(#define USE_POSIX_SPAWN 1|/[*] #undef USE_POSIX_SPAWN [*]/)$' src/config.h}]}
        if {$ready} {set ready [check gmake-configure-fallback {test "$gmake_confstr" = yes || grep -Fx '/* #undef USE_POSIX_SPAWN */' src/config.h}]}
        if {$ready} {
            set timeout 1800
            set ready [check gmake-native-bootstrap {sh ./build.sh}]
        }
        set timeout 60
        if {$ready} {set ready [check gmake-bootstrap-version {test "$(./make --version | sed -n '1p')" = 'GNU Make 4.4.1'}]}
        if {$ready} {
            set timeout 900
            set ready [check gmake-stage {./make install-exec}]
        }
        set timeout 60
        if {$ready} {set ready [check gmake-stage-mode {test -x "$prefix/bin/gmake" && test ! -g "$prefix/bin/gmake" && test ! -u "$prefix/bin/gmake"}]}
        if {$ready} {set ready [check gmake-stage-version {test "$("$prefix/bin/gmake" --version | sed -n '1p')" = 'GNU Make 4.4.1'}]}
        if {$ready} {
            set timeout 300
            set ready [check gmake-stage-consumer {cd "$qa/consumer" && sh "$qa/media/gmake-core-smoke.sh" "$prefix"}]
        }
        set timeout 60
        if {$ready} {native_receipt "MINIX_GMAKE_CORE_STAGED_PREFIX_OK (not installed pkgsrc)"}
        # OpenSSL requires a real Perl with core modules as well as GNU
        # make. Give Perl a separate private prefix inside the larger fresh
        # scratch directory; never install into base /usr/bin or /tmp's
        # smaller shared staging prefix. Retain the distinct miniperl proof
        # if the subsequent full interpreter cannot yet complete.
        if {$ready} {set ready [check perl-source-id {grep -qx 'perl_version=5.44.0' "$qa/media/PERL.txt"}]}
        if {$ready} {set ready [check perl-recipe-id {grep -qx 'perl_recipe=6400dd17b0a0e818eb3e0e6c11792b7dac19ef3d' "$qa/media/PERL.txt"}]}
        if {$ready} {set ready [check perl-workdir {perlqa=$(sh "$qa/media/tcl-workspace.sh" "$qa" "$prefix" perl) && test -d "$perlqa"}]}
        if {$ready} {set ready [check perl-private-prefix {perlprefix="$perlqa/prefix" && mkdir "$perlprefix"}]}
        if {$ready} {
            set timeout 900
            set ready [check perl-unpack {cd "$perlqa" && tar xf "$qa/media/perl.tar" && cd perl-5.44.0}]
        }
        if {$ready} {set ready [check perl-header-portability {sh "$qa/media/patch-perl-config-header.sh" ./config_h.SH}]}
        if {$ready} {set ready [check perl-negation-portability {sh "$qa/media/patch-perl-negation.sh" ./handy.h}]}
        if {$ready} {set ready [check perl-errno-portability {sh "$qa/media/patch-perl-errno.sh" ./ext/Errno/Errno_pm.PL}]}
        if {$ready} {set ready [check perl-libc-probe-build {cc -std=c99 -Werror=implicit-function-declaration -Werror=incompatible-pointer-types "$qa/media/perl-native-libc-probe.c" -o libc-probe}]}
        if {$ready} {set ready [check perl-libc-probe-run {./libc-probe}]}
        if {$ready} {set ready [check perl-dir-probe-build {cc -std=c99 -Werror=implicit-function-declaration -Werror=incompatible-pointer-types "$qa/media/perl-native-dir-probe.c" -o dir-probe}]}
        if {$ready} {set ready [check perl-dir-probe-run {./dir-probe}]}
        if {$ready} {set ready [check perl-time-probe-build {cc -std=c99 -Werror=implicit-function-declaration -Werror=incompatible-pointer-types "$qa/media/perl-native-time-probe.c" -o time-probe}]}
        if {$ready} {set ready [check perl-time-probe-run {./time-probe}]}
        if {$ready} {set ready [check perl-configure-prefix {set -- -des -Dprefix="$perlprefix" -Dsiteprefix="$perlprefix" -Dvendorprefix="$perlprefix"}]}
        if {$ready} {set ready [check perl-configure-scripts {set -- "$@" -Dscriptdir="$perlprefix/bin" -Dsitescript="$perlprefix/bin" -Dvendorscript="$perlprefix/bin"}]}
        if {$ready} {set ready [check perl-configure-profile {set -- "$@" -Dcc=cc -Dmake="$prefix/bin/gmake" -Uuseithreads -Uuseshrplib -Uusemymalloc}]}
        if {$ready} {set ready [check perl-configure-install {set -- "$@" -Uinstallusrbinperl -Dman1dir=none -Dman3dir=none}]}
        # Match the locked recipe's MINIX library search policy without
        # overriding compiler capability detection or fabricating symbols.
        if {$ready} {set ready [check perl-configure-libraries {set -- "$@" '-Dlibswanted=m crypt c' -Dglibpth=/usr/lib}]}
        # Only the preceding real header-resolved compile/link/runtime probe enables these measured upstream cache values.
        if {$ready} {set ready [check perl-configure-libc {set -- "$@" -Dd_setenv=define -Dd_unsetenv=define -Dd_time=define -Dtimetype=time_t}]}
        if {$ready} {set ready [check perl-configure-dir {set -- "$@" -Di_dirent=define -Dd_readdir=define -Dd_seekdir=define -Dd_telldir=define -Dd_rewinddir=define}]}
        if {$ready} {set ready [check perl-configure-dirfd {set -- "$@" -Dd_closedir=define -Dd_dirfd=define -Dd_fdopendir=define}]}
        if {$ready} {set ready [check perl-configure-time {set -- "$@" -Dd_gettimeod=define -Dd_nanosleep=define -Dd_getitimer=define -Dd_setitimer=define}]}
        if {$ready} {
            set timeout 1200
            set ready [check perl-configure {PATH="$prefix/bin:$PATH" sh ./Configure "$@"}]
        }
        set timeout 60
        if {$ready} {set ready [check perl-configure-os {grep -qx "osname='minix'" config.sh}]}
        if {$ready} {set ready [check perl-configure-private {sh "$qa/media/verify-perl-prefix.sh" ./config.sh "$perlprefix"}]}
        if {$ready} {set ready [check perl-configure-header-build {cc -Werror=incompatible-pointer-types -I. "$qa/media/perl-config-header-smoke.c" -o config-header-smoke}] }
        if {$ready} {set ready [check perl-configure-header-run {./config-header-smoke}] }
        if {$ready} {set ready [check perl-negation-build {cc -std=c99 -O -DPERL_CORE -I. -Werror=uninitialized "$qa/media/perl-negation-smoke.c" -o negation-smoke}]}
        if {$ready} {set ready [check perl-negation-run {./negation-smoke}]}
        if {$ready} {
            set timeout 2400
            set ready [check perl-native-miniperl {PATH="$prefix/bin:$PATH" "$prefix/bin/gmake" -j2 miniperl}]
        }
        set timeout 60
        if {$ready} {set ready [check perl-miniperl-consumer {./miniperl -Ilib -Idist/Exporter/lib "$qa/media/perl-miniperl-smoke.pl"}]}
        if {$ready} {native_receipt "MINIX_PERL_MINIPERL_BOOTSTRAP_OK (not installed Perl)"}
        if {$ready} {
            set timeout 3600
            set ready [check perl-native-build {PATH="$prefix/bin:$PATH" "$prefix/bin/gmake" -j2}]
        }
        set timeout 60
        if {$ready} {set ready [check perl-errno-values {./time-probe errno > errno-expected.txt}] }
        if {$ready} {set ready [check perl-full-time-errno {./perl -Ilib "$qa/media/perl-time-errno-smoke.pl" ./errno-expected.txt}] }
        if {$ready} {set ready [check perl-install-private {sh "$qa/media/verify-perl-prefix.sh" ./config.sh "$perlprefix"}]}
        if {$ready} {
            set timeout 1200
            set ready [check perl-stage {PATH="$prefix/bin:$PATH" "$prefix/bin/gmake" install}]
        }
        set timeout 60
        if {$ready} {set ready [check perl-stage-mode {test -x "$perlprefix/bin/perl" && test ! -g "$perlprefix/bin/perl" && test ! -u "$perlprefix/bin/perl"}]}
        if {$ready} {set ready [check perl-stage-version {test "$("$perlprefix/bin/perl" -e 'print $^V')" = v5.44.0}]}
        if {$ready} {set ready [check perl-stage-time-path {perltimevals="$perlqa/perl-5.44.0/errno-expected.txt"}] }
        if {$ready} {set ready [check perl-stage-time-errno {cd "$qa/consumer" && unset PERL5LIB PERLLIB PERL5OPT && "$perlprefix/bin/perl" "$qa/media/perl-time-errno-smoke.pl" "$perltimevals" "$perlprefix"}] }
        if {$ready} {
            set timeout 300
            set ready [check perl-stage-consumer {cd "$qa/consumer" && unset PERL5LIB PERLLIB PERL5OPT && "$perlprefix/bin/perl" "$qa/media/perl-core-smoke.pl" "$perlprefix"}]
        }
        set timeout 60
        if {$ready} {native_receipt "MINIX_PERL_CORE_STAGED_PREFIX_OK (not installed pkgsrc or OpenSSL)"}
        # Separate upstream candidate, never the existing locked pkgsrc recipe.
        # The caller selects an exact version; all errors stop this candidate.
        if {$ready} {set ready [check openssl-select "osslver=$openssl_version"]}
        if {$ready} {set ready [check openssl-source-dir {osslmedia="$qa/media/openssl" && test -d "$osslmedia"}]}
        if {$ready} {set ready [check openssl-source-id {grep -qx "version=$osslver" "$osslmedia/OPENSSL-CANDIDATE.txt"}]}
        if {$ready} {
            set timeout 600
            set ready [check openssl-source-digest {"$perlprefix/bin/perl" "$osslmedia/verify-openssl-medium.pl" "$osslver" "$osslmedia"}]
        }
        set timeout 60
        if {$ready} {set ready [check openssl-workdir {osslqa=$(sh "$qa/media/tcl-workspace.sh" "$qa" "$prefix" openssl) && test -d "$osslqa"}]}
        if {$ready} {set ready [check openssl-private-prefix {osslp="$osslqa/prefix" && mkdir "$osslp" "$osslqa/build"}]}
        if {$ready} {
            set timeout 600
            set ready [check openssl-unpack {cd "$osslqa" && tar xf "$osslmedia/openssl.tar" && cd build}]
        }
        if {$ready} {set ready [check openssl-environment {unset PERL5LIB PERLLIB PERL5OPT OPENSSL_CONF OPENSSL_MODULES; export PATH="$perlprefix/bin:$prefix/bin:/bin:/usr/bin:/sbin:/usr/sbin"}]}
        if {$ready} {set ready [check openssl-build-environment {unset DESTDIR MAKEFLAGS MFLAGS INSTALLTOP OPENSSLDIR CC CFLAGS CPPFLAGS LDFLAGS LIBS}]}
        if {$ready} {set ready [check openssl-posix-build {cc -std=c99 -D_POSIX_C_SOURCE=200809L -D_NETBSD_SOURCE=1 -Werror=implicit-function-declaration "$osslmedia/openssl-native-posix.c" -o posix-smoke}]}
        if {$ready} {set ready [check openssl-posix-runtime {./posix-smoke}]}
        if {$ready} {set ready [check openssl-api-options {sh "$osslmedia/openssl-native-options.sh" "$osslqa/options"}]}
        if {$ready} {set ready [check openssl-configure-profile {set -- BSD-x86-elf no-shared no-asm -std=c99 -D_POSIX_C_SOURCE=200809L -D_NETBSD_SOURCE=1}]}
        if {$ready} {set ready [check openssl-configure-private {set -- "$@" --prefix="$osslp" --libdir=lib --openssldir="$osslp/ssl"}]}
        if {$ready} {set ready [check openssl-configure-optional {opts=$(cat "$osslqa/options") && set -- "$@" $opts}]}
        if {$ready} {
            set timeout 600
            set ready [check openssl-configure {PERL="$perlprefix/bin/perl" "$perlprefix/bin/perl" "../openssl-$osslver/Configure" "$@"}]
        }
        if {$ready} {set ready [check openssl-config-data {sh "$osslmedia/verify-openssl-config.sh" "$perlprefix/bin/perl" "$osslp"}]}
        if {$ready} {
            set timeout 2700
            set ready [check openssl-build {"$prefix/bin/gmake" -j2 build_libs}]
        }
        if {$ready} {set ready [check openssl-install-plan {sh "$osslmedia/verify-openssl-config.sh" "$perlprefix/bin/perl" "$osslp"}]}
        if {$ready} {
            set timeout 600
            set ready [check openssl-stage {"$prefix/bin/gmake" install_dev}]
        }
        set timeout 90
        if {$ready} {set ready [check openssl-metadata {export PKG_CONFIG_LIBDIR="$osslp/lib/pkgconfig"; unset PKG_CONFIG_PATH; test "$("$prefix/bin/pkg-config" --modversion openssl)" = "$osslver"}]}
        if {$ready} {set ready [check openssl-metadata-path {test "$("$prefix/bin/pkg-config" --path openssl)" = "$osslp/lib/pkgconfig/openssl.pc"}]}
        if {$ready} {set ready [check openssl-metadata-libdir {test "$("$prefix/bin/pkg-config" --variable=libdir openssl)" = "$osslp/lib"}]}
        if {$ready} {set ready [check openssl-static-files {test -f "$osslp/lib/libssl.a" && test -f "$osslp/lib/libcrypto.a" && test -f "$osslp/include/openssl/ssl.h"}]}
        if {$ready} {set ready [check openssl-sdk-flags {flags=$("$prefix/bin/pkg-config" --cflags --static --libs openssl) && test -n "$flags"}]}
        if {$ready} {set ready [check openssl-sdk-args {set -- $flags}]}
        if {$ready} {set ready [check openssl-sdk-build {cd "$qa/consumer" && cc -std=c99 -D_POSIX_C_SOURCE=200809L -D_NETBSD_SOURCE=1 "$osslmedia/openssl-core-smoke.c" "$@" -o openssl-sdk-smoke}]}
        if {$ready} {set ready [check openssl-sdk-run {./openssl-sdk-smoke "$osslver"}]}
        if {$ready} {set ready [check openssl-sdk-static {nm openssl-sdk-smoke | grep -E " [Tt] OpenSSL_version$" && nm openssl-sdk-smoke | grep -E " [Tt] SSL_CTX_new$"}]}
        if {$ready} {native_receipt "MINIX_OPENSSL_CORE_STAGED_PREFIX_OK $openssl_version (not TLS production or installed pkgsrc)"}
        # Return to the ordinary guest before the final liveness check. The
        # disposable SATA snapshot still discards all temporary-prefix writes.
        if {$mounted} {check bootstrap-medium-unmount {cd / && umount "$qa/media"}}
    }
    check guest-alive {test "$(id -u)" = 0}
}
