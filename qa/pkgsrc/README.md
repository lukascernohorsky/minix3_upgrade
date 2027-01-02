# MINIX consumer packages (local pkgsrc overlay)

[Česky](README.cs.md)

The supported installation **method under qualification** is pkgsrc for the four companion repositories. This is an independent i386 test candidate, not an AMD64 change and not a claim that the applications already run natively.

## Qualified system baseline

The initial reference is [MINIX i386 full CI #123](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52111467747), all 19 selected jobs successful, exact source `3375d2bb66db34dcae26431893939b9b385214eb`. Its installed-SATA image artifact is #17979420658 (expires 2026-12-30), release images #17980710490 (expires 2027-03-27). `minix-baseline.json` pins both SHA-256 digests. The real installed-SATA CI included a working compiler, compile/run, and dynamic-loader check; it did not test pkgsrc or C17.

Host `sh resolve-live-baseline.sh` uses read-only GitHub Actions metadata to inspect successful i386 runs newest first. The guard accepts the exact reviewed 19-job original, 23-job split UEFI or 25-job split UEFI and VirtIO device inventory, each with every job successful, and skips reviewed reduced matrices. Unknown names, duplicate or inconsistent job metadata are refused. After choosing the newest full run it binds the exact commit and run, one unexpired SATA and one release artifact and SHA-256 digests; missing or expired artifacts fail without falling back to an older full run. The historical #123 JSON remains a regression fixture; on 2026-12-29 the verified newest full run was [#127](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52485088138), 19/19, commit `6677cd4997a20e1d7e8da90b09ed70b63314c8cc`, SATA artifact 18134016127. A fresh qualified installed fixture is needed if the short-lived artifact expires. `restore-minix-sata.sh` verifies the outer ZIP and inner checksum and restores only the known 4 GiB disk image in a new directory. Neither check is a runtime result.

The selected upstream pkgsrc snapshot is [pkgsrc-2026Q4](https://github.com/NetBSD/pkgsrc/tree/b2f8eccced0d3f2789c4c712c88322c0c80da70d) at the exact commit/tree in `pkgsrc-lock.json`. The [upstream platform notes](https://github.com/NetBSD/pkgsrc/blob/b2f8eccced0d3f2789c4c712c88322c0c80da70d/bootstrap/README.Minix3) describe support on historical MINIX, not modern 2026Q4 on this build. Bootstrap must be verified, with a C17 compiler and complete dependency set. Do not select old binary packages blindly.

## Reproducible package inputs

`source-lock.tsv` pins the exact component commits and trees. For libai, Agent and IDE, `make-distfile.sh COMPONENT CHECKOUT DISTDIR` archives the verified Git tree (fixed mtime and gzip header); `distinfo` contains measured BLAKE2s, SHA-512 and byte count. The package recipes do not download floating source. Git archive and gzip versions must reproduce the checked distinfo; no `NO_CHECKSUM` or automatic rehash to accept changed inputs. For a newer application candidate, update its source lock, regenerate its distfile and reviewed distinfo/inventory together.

| Package | Status | Runtime qualification |
|---|---|---|
| `devel/libai` | local recipe, exact 29-file install inventory, buildlink | pending native MINIX/pkgsrc |
| `devel/agent` | local recipe, uses exact libai; 4-file inventory | pending native MINIX/pkgsrc |
| `devel/ide` | local recipe, AI optional default off; 46-file inventory; candidate Minix configure patch | pending native MINIX/pkgsrc and Tk display |
| `devel/bitkeeper` | review-only `Makefile.in`, pinned core archive and measured distinfo | blocked: native PLIST and source license inventory needed |

BitKeeper #303 uses `make dist-core` on the exact source to produce `bitkeeper-f8b8fb561873-core.tar.gz`; actual archive produced twice from the exact committed tree, byte-identical (9,312,296 bytes), SHA-256 `94306315f779fc2735aacb74d98cd75044b2a7fd5dad734f7c0958a2fa2fbe77`; the measured distinfo is checked by `verify-distfile.sh bitkeeper ARCHIVE`. The template enforces native system OpenSSL 3, Tcl, compression tools and the existing staging installation; it cannot be enabled before native PLIST and dependency/license review. No placeholder digest, dynamic PLIST or omitted test can turn the aggregate green.

## Native build and installation

Prepare an offline source/dependency bundle on the host from the exact selected pkgsrc snapshot and source locks. Verify all archives, then copy them by a read-only medium into a disposable MINIX guest with no network. Use a fresh copy of the exact restored SATA image; never a production installation. Bootstrap native pkgsrc using its documented bootstrap, keep `/usr/pkg` separate from base system, and ensure the actual `bmake`, `pkg_add`, `pkg_info`, `pkg_delete`, C17, curl, OpenSSL and Tcl/Tk dependencies are present. `native-preflight.exp` probes the actual restored guest without candidate execution and reports missing prerequisites. A positive preflight is not a package build pass.

Copy the overlay into an already verified pkgsrc tree (`sh install-overlay.sh /path/to/pkgsrc`), stage exact distfiles into its DISTDIR. It refuses to overwrite an existing package and copies only the three complete metadata recipes. Build from the MINIX guest, not a Linux sysroot. For one package use, e.g.:

```
cd /usr/pkgsrc/devel/libai
bmake build
bmake test
bmake package
```

The package can be installed from its exact `PKGFILE` with `pkg_add`; `guest-qualify.sh` automates build/test/package/install, package inventory, installed API or application smoke, then removal on a **disposable** guest. `MINIX_QA_DISPOSABLE=1 sh guest-qualify.sh /usr/pkgsrc libai` (or `agent`, `ide`, `bitkeeper`, `all`). All requires the four complete recipes; no missing package is silently skipped. Run dependencies first (libai → Agent → IDE; BitKeeper independent). IDE default AI-off and optional `PKG_OPTIONS.ide=ai` are distinct native builds; test each in a fresh guest. `MINIX_QA_GUI=1` requires an actual X/Tk display and runs the real IDE GUI regression suite; without it GUI is explicitly unqualified. BitKeeper CLI uses only offline local smoke, GUI is a separate profile.

## Evidence and limits

Linux host: exact source archives checked against digests, IDE patch applies, direct builds from the three archived sources and installed inventory comparisons passed; Agent and IDE ordinary local checks passed. This is not a pkgsrc build and not MINIX runtime evidence. Host model tests verify current-run metadata selection, wrong/missing jobs/artifacts, digest corruption and inert sparse disk restore. The workflow adds one targeted native prerequisite check against the latest qualified installed SATA artifact; no i386 system rebuild, AMD64 or macOS runner. Native package/GUI results must be recorded separately and require prepared offline dependencies plus actual guest execution. All prior OS build tests remain in place.

### Native prerequisite evidence, 2026-12-27

- Initial run [52161127212](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52161127212): verified exact SATA image and checksums; the harness left the default display console selected, so serial login timed out. Fixed by headless VGA and explicit serial menu handling.
- Corrected run [52162122808](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52162122808), job 161297262536, source `6ad04cb9c03d7837fbc6f2a1386f3edbcf65002f`: restored the exact #123 artifact, booted native MINIX i386 offline, logged in as root and verified installed SATA root and final liveness. `pkg_add`, `pkg_info`, `pkg_delete` exist in `/usr/sbin`. Actual native compiler is Clang 3.6; `-std=c17` is rejected. `bmake`, `pkg-config` and `tclsh` are not found in the tested native PATH. The curl/OpenSSL/Tcl/Tk version checks cannot yet establish availability because pkg-config is missing (not proof that all underlying libraries are absent). The intended missing-prerequisite gate returned failure; no application package compilation is claimed. [Exact log artifact](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52162122808/artifacts/17995839885).

Next gate: independently qualify pkgsrc bootstrap/bmake and pkg-config on i386, prepare a modern native C17 toolchain (do not change package standards to hide this blocker), then build pinned offline dependency set (curl, OpenSSL 3, Tcl/Tk, X11 if GUI). Finally produce BitKeeper dist-core and audited PLIST, and run build/test/package/install/removal for all four; separate AI-on/off and real GUI proofs. This work does not change the qualified operating-system master or the parallel AMD64 branch.

CI #146 (2026-12-31) qualified the exact 25-job inventory, including the two separate VirtIO RNG/SCSI/9P lanes. The archived job identity fixture is `fixtures/ci146.json`; its historical artifact expiry is advanced only in the offline test. Selection requires every exact job to succeed. The installed SATA ZIP is artifact 18337434657, commit `c69c67fec88030175d35212b39153e1acd0c0bc1`. Native consumer builds remain unqualified.

### Offline native bmake bootstrap (2027-01-02)

Full i386 CI [#169](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53228367020)
passed all 25 jobs, including installed SATA/AHCI boot. Its installed SATA
artifact is `18439043314` (SHA-256 `6bc0aff16b3f9829475a0ebab0902fc45653d9310f32ea32a3874b2f5d5bcd2d`),
commit `27a9454a4bc0cb8eaa997a782528b5be90433d5d`. This is not a native
pkgsrc qualification. The new targeted workflow resolves the latest full
baseline as before and builds a read-only ISO from the locked pkgsrc
2026Q4 Git tree, including exact bmake 20240909 and bootstrap mk-file
subtrees. Their source archives use a fixed timestamp and verified SHA-256
values; the host built the exact source without an existing make and ran
an ordinary target successfully. The offline guest must independently
mount the source medium, unpack, configure, compile, check the exact
bmake version and run a target. `MINIX_BMAKE_NATIVE_BOOTSTRAP_SMOKE_OK`
is evidence only for a temporary native bmake executable, not installed
pkgsrc. All original prerequisite checks, including C17, remain required;
no package or IDE build is certified. The guest has no NIC, no host mount,
and a disposable SATA snapshot. Host ISO checksum is rechecked afterward.

Targeted native prerequisites [CI #4](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53246011885),
job `164892097399`, source `6ffbc878a9f7096ca4c879412a44cbad475fc188`, actually
booted that i386 SATA artifact. The read-only ISO mounted, the exact bmake
20240909 sources configured and compiled under native Clang, and the version
and ordinary target returned the expected values (`MINIX_BMAKE_NATIVE_BOOTSTRAP_SMOKE_OK`).
The ISO checksum remained unchanged. The overall preflight correctly failed:
C17, installed bmake, pkg-config and tclsh were not available; curl, OpenSSL
and Tk version checks were consequently unestablished. A temporary built
binary is not a pkgsrc installation.

The next candidate stages bmake and the bootstrap mk files under a fresh
private prefix and verifies both its default `.SYSPATH` and a target from a
separate consumer directory, without `-r`. The same locked pkgsrc checkout
pins `devel/pkgconf` recipe tree `1201c72202d5a3c3bd42df65422939c7a8b33962`
(version 3.0.11). A host-only HTTPS fetch of the declared distfile must pass
its exact 628730-byte size, SHA-512 and BLAKE2s digests before decompression;
the resulting plain tar also has an exact checked SHA-256. The guest builds
pkgconf with staged bmake, installs it in the private prefix with a static
libpkgconf, creates the `pkg-config` alias, checks version and default `.pc`
lookup (including an unsatisfied version constraint), and compiles/runs a
small C program using the returned C flags. These ordinary staged-prefix
checks run independently of the original installed-prerequisite gate; they
do not invoke actual pkgsrc bootstrap or claim a native pkgsrc installation.
The host build/staged consumer path has been tested; native execution of
these new checks remains pending. The read-only ISO is unmounted and
rechecked; no guest network or host directory sharing is introduced.

Targeted [CI #5](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53252351331),
job `164912324291`, source `bee02e8f3ddd24d7ef500dfbd9db16e7f7b5768d`,
confirmed the actual native staged bmake prefix: exact version, default
`.SYSPATH`, and ordinary target from the independent consumer directory all
passed. Verified pkgconf source identification and unpacking also passed.
The pkgconf configure output reached `config.status` and its build
configuration summary, but the submitted terminal line was cut off inside
`echo MINIX...`; the expected complete receipt never arrived and the harness
timed out. This is not a native pkgconf build or install result.

The next candidate sends the configure arguments as several short checked
commands, preserving the original arguments through shell positional
parameters; the `.pc` and compiler fixture commands are likewise split.
The actual formatter refuses any multiline or over-240-byte submission
(including the two result markers and carriage return). The host regression
exercises the same entire command plan (18 baseline / 50 full checks, longest
210 bytes with a ten-digit PID), exact boundary and refusal behavior, and
actual shell success/failure receipts and argv with a path containing spaces.
A failed configure still prevents later build/stage claims and runs cleanup
and liveness checks. This repairs the test harness; native pkgconf remains
pending and installed-prerequisite checks remain mandatory.

Targeted [CI #6](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53258151424),
job `164930722097`, source `d8d0c0afe6f02ddab6e32b098b0098d19354eb3f`,
confirmed the repaired serial receipts and native bmake staged prefix.
Native pkgconf source setup and configure passed, and the compiler produced
all pkgconf objects and its static library; final linking failed at
`libpkgconf/pkg.c:102` with undefined `readlinkat`. The medium unmounted,
final guest liveness passed, and the host ISO hash remained unchanged. This
is not a successful native pkgconf build or installation.

The locked pkgconf 3.0.11 configure checks only `AC_CHECK_DECLS(readlinkat)`.
MINIX exposes that declaration in `include/unistd.h`, but its libc build
uses the native wrappers (including `minix/lib/libc/sys/readlink.c`) rather
than NetBSD's syscall assembly. The missing link symbol in CI #6 confirms
that the declaration alone does not establish availability. Upstream
`libpkgconf/pkg.c` already has an ordinary full-path `readlink` fallback,
with no change of process working directory. We preserve the upstream
archive unmodified and copy a small source-repository probe into the same
read-only ISO, recording its SHA-256 alongside the archived source. The
probe first compiles and executes an ordinary `readlink` fixture; failure
there is fatal, not an optional feature result. Only after that succeeds
can a failed compile, link or runtime check for `readlinkat` select the
upstream fallback via `ac_cv_have_decl_readlinkat=no`; a working API selects
`yes`. The emitted native config header must match that measured choice.
The real libc API remains a separate future system task, not a fake wrapper
or a disabled prerequisite.

Both upstream paths were built and installed in private prefixes on the
host using the exact bmake 20240909 and pkgconf 3.0.11 source. Version,
ordinary `.pc` queries, version bounds, compiler flag compile/run, and
relative/absolute `.pc` symlink parent resolution passed; the respective
binaries imported `readlinkat` or `readlink`. The host API probe regression
also checks actual available API, controlled optional link failure, and a
broken baseline that cannot emit a feature result. The serial plan now has
57 full checks, still at most 210 bytes including result markers. The new
native proof remains pending, as do the original installed prerequisites.

Targeted [CI #7](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53264428255),
job `164950551914`, source `7a5a55da1c9574f2f7cb5457d88a18d147702142`,
confirmed the actual native staged bmake and pkgconf proofs. Ordinary
`readlink` worked, `readlinkat` was unavailable, and the existing upstream
fallback was selected and confirmed in its config header. Native pkgconf
3.0.11 built and installed under the temporary prefix, then passed its
version, default `.pc` search, satisfied/unsatisfied version checks,
compiler flag compile/run, and both relative and absolute symlink parent
checks. The source medium unmounted, the guest remained alive, and the
host ISO hash was unchanged. The overall preflight still correctly failed:
this is not the installed pkgsrc environment and C17 and other mandatory
prerequisites remain unavailable or unverified.

The locked upstream README for MINIX describes a historical prebootstrapped
`pkg_install` in base and the use of pkgsrc via bmake; the actual current
i386 guest has `pkg_add`, `pkg_info`, and `pkg_delete`. That does not yet
establish a modern pkgsrc bootstrap or a working package database. The next
independent prerequisite is Tcl 8.6.18, as selected by the exact locked
`lang/tcl` recipe tree `03d552f96d577db05fd891bb0affd385a7506a74`.
The host fetches the official 11,816,279-byte archive; the locked SHA-512
and BLAKE2s and the exact decompressed tar SHA-256 are checked. The archive
is unchanged, and the small workspace/interpreter/SDK fixtures are recorded
in the source-media SHA-256 manifest. The offline guest checks free space
(32 MiB for the existing prefix, 128 MiB scratch in a fresh private directory)
and uses its staged bmake to configure and build the upstream **core only**
with supported `--disable-shared --disable-threads --without-tzdata` options.
It stages binaries, libraries, messages, and public headers; no recipe
patch set, bundled extension suite, Tk, or registered pkgsrc package is
qualified by this intentionally static/unthreaded prerequisite proof.

The new independent gate checks the installed profile, Tcl version through
the staged pkgconf, and an actual interpreter from an unrelated consumer
cwd without `TCL_LIBRARY` or `TCLLIBPATH`: exact script library path, TclOO,
UTF-8 conversion, zlib roundtrip, create/read/delete, and timer. It then
compiles and runs a separate C consumer using only the staged public header,
static archive and generated Tcl link libraries; `Tcl_Init`, exact patchlevel
and script library path, and evaluation must work. The exact upstream sources
and staged bmake/pkgconf/Tcl path passed these tests on the host. Native
qualification remains pending, as do the threaded/shared profile, Tk, full
package registration, and C17 gate. The serial formatter remains bounded;
the host plan covers 72 full checks, at most 210 bytes including receipts.

Targeted [CI #8](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53269128231),
job `164965406241`, source `305834f458648f9b5b4dee47c25b0e01cc1bc19a`,
confirmed the actual native Tcl 8.6.18 staged core. Configure and build,
core installation, selected static/unthreaded profile, staged pkgconf
metadata, actual independent interpreter, SDK source/flags/build/run all
passed (`MINIX_TCL_CORE_STAGED_PREFIX_OK`). The bmake and pkgconf native
checks also repeated successfully, with medium unmount and final guest
liveness. Native Tcl configure found `zlib.h` and `deflateSetHeader` in
`-lz`. The overall installed-prerequisite gate still correctly failed;
this was not Tk, full pkgsrc or C17 qualification.

The next independent core prerequisite uses curl 8.24.0 from the locked
`www/curl` recipe tree `40065ba7a1db15c9327b5f7d2fe9fadee7da8eca`.
The host fetches the exact upstream 3,043,492-byte `.tar.xz` and verifies
its locked SHA-512/BLAKE2s and the SHA-256 of the decompressed tar. The
ordinary SDK test source is also checksummed. The archive is unchanged.
Upstream curl still targets C89, so a supported core profile is tractable
with the current native compiler. The locked OpenSSL 3.6.5 recipe, in
contrast, requires GNU make and Perl; the legacy MINIX source tree still
contains the older OpenSSL 1.0.1p headers. An additional read-only executable
inventory records the actual guest OpenSSL version and Perl/GNU make
availability without confusing it with the original installed gate.

This candidate explicitly configures static curl **without TLS**, with
real system zlib, no threaded resolver and no optional external protocol
libraries. It uses the actual staged bmake and pkgconf, preserves the
scratch-space and private-prefix checks, and builds/installs the upstream
SDK and CLI. Metadata/version checks are separate from TLS or pkgsrc
qualification. The actual CLI copies a binary fixture through a `file://`
URL (only the file protocol permitted, no user curlrc), and compares exact
bytes. A separate C consumer links the exact installed static archive using
the upstream `curl-config` flags and checks the version, zlib and absence
of SSL. Its URL API and one easy handle perform full/range/full transfers
of the exact binary fixture, restricted to file URLs. No guest network
request is issued. This is deliberately not a functional HTTPS/OpenSSL 3
or complete libai prerequisite claim.

The exact host bmake/pkgconf/curl build and staged local CLI/C SDK tests
passed, also for a file path containing spaces. The staged pkgconf version
query works, but an isolated host search without `zlib.pc` could not resolve
the full static dependency closure. The native check records that closure
separately after the core receipt, without inventing a dependency metadata
file. Native curl remains pending; original installed C17, SSL, Tk, and
package prerequisites remain mandatory. The host serial regression now
covers 99 full commands, still no longer than 210 bytes including receipts.

Targeted [CI #9](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53271955171),
job `164974435253`, source `8889b944b3db9016a5d7de20112e55bd533e17d8`,
confirmed the actual native static no-TLS curl 8.24.0 core. Build, stage,
`curl-config`, `.pc` version file, exact local binary CLI comparison, and
SDK flags/build/run passed, as did the staged pkgconf version query
(`MINIX_CURL_CORE_STAGED_PREFIX_OK`). The separate dependency closure
failed specifically for missing `zlib.pc`, not failed curl compilation.
The original installed-prerequisite gate remained unqualified. The guest
inventory found no Perl or GNU make and actual base OpenSSL 1.0.1p.
Repeated `__PLUSEQ_TEST+= b: not found` during curl compilation originated
in `ltmain.sh`'s optional shell `+=` fast-path probe, not a C compilation
error: this upstream code documents `_G_HAVE_PLUSEQ_OP=yes` for supporting
shells, and any other nonempty value selects the portable assignment path.
The new test probes the actual shell once and passes the measured yes/no
to the same upstream build/install tools, leaving compiler diagnostics
and all tests enabled.

The locked `devel/zlib` recipe (tree `26353ab1a5d3ea6c843feb1b7202bbf695ea9598`)
contains its own exact zlib 1.3.1 files (`9942e33600f3dd79bb47144e5731e1d7d18ef72f`),
with empty `DISTFILES`. The host archives only those Git objects at the
fixed timestamp and checks SHA-256; no external distfile is substituted.
The isolated native stage uses the vendored Makefile `libz.a` target,
installs its actual public headers and static archive, and performs the
same prefix/version/libdir substitutions as the recipe on its genuine
`zlib.pc.in`. No fabricated `.pc` file or package registration is used.
The stage refuses existing target files and checks pkgconf's metadata path,
version and include/library directories. Two actual C consumer builds,
one with the exact installed archive and another with the staged pkgconf
flags, must each compress/decompress an exact binary payload and write/read
and remove a temporary gzip file.

Curl is then configured explicitly against that same private zlib prefix
rather than base `/usr`. Its previous local core CLI/SDK tests are retained,
now requiring zlib version 1.3.1, and its direct SDK explicitly uses the
private library directory. The new separate pkgconf closure must resolve
`libcurl >= 7.62`, report static link flags and find the staged `.pc`; a
second C consumer uses those real pkgconf flags and repeats the exact
local full/range/full transfers. The host actually built/staged the exact
bmake, pkgconf, zlib and curl sources, passed the direct and pkgconf SDKs
for both libraries and the curl CLI, and had no dynamic zlib/libcurl
imports in either CLI or second SDK; the portable shell selection yielded
no repeated `__PLUSEQ_TEST` diagnostics. The serial plan now covers 123 full
commands, still at most 210 bytes including the result markers. Native
zlib and the combined dependency closure remain pending; OpenSSL 3, TLS,
Tk, C17 and full installed pkgsrc are not certified.

Targeted [CI #10](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53276980860),
job `164990626871`, source `fbc721c2d8911f1bde55fd3cb1dfadf9794ca51d`,
confirmed the actual native vendored zlib 1.3.1 core build, stage and both
SDK compression/gzip roundtrip consumers (`MINIX_ZLIB_CORE_STAGED_PREFIX_OK`).
The rebuilt native static no-TLS curl 8.24.0 also passed the local CLI
comparison and both independent SDK full/range/full transfers with zlib
1.3.1. The real staged pkgconf dependency closure and second SDK succeeded
(`MINIX_CURL_PKGCONF_STAGED_SDK_OK`). All prior native staged core checks
remained qualified. The overall installed-consumer gate still correctly
failed; no OpenSSL 3, TLS, Tk, C17 or installed pkgsrc claim follows.
The measured portable libtool shell path yielded `libtool append=no` and
zero repeated `__PLUSEQ_TEST` diagnostics in CI #10. Three `brew: not found`
messages instead come from upstream curl's optional Homebrew lookups for
caddy, h2o and vsftpd test executables. In exact curl 8.24.0 `configure.ac`
(lines 332, 348, 364), these lookups precede their `AC_ARG_WITH(test-...)`
option handling, so the documented `--without-test-*` options cannot
prevent the initial lookup. This is not a build failure or a missing
runtime library. We do not invent a `brew` command or mask diagnostics.

The next actual OpenSSL build-tool prerequisite is GNU make 4.4.1 from the
locked `devel/gmake` recipe tree `e5f3d0589d536f650cd0ccf2f0c0c5a7bf1f1241`.
The host fetches the exact upstream archive (2,348,200 bytes), checks the
locked SHA-512/BLAKE2s and the expanded tar SHA-256, and checksums the local
consumer fixture beside it. The upstream archive remains unchanged. The
guest uses a fresh disk-space-checked workspace and the documented
`configure` + `sh build.sh` bootstrap rather than assuming a preinstalled
GNU make. The supported g prefix and no-NLS option follow the locked
recipe; Guile is disabled for this standalone core build, and the recipe's
`ac_cv_func_getloadavg_setgid=no` keeps installation nonprivileged. The
actual bootstrapped binary then runs its own `install-exec`; the staged
`gmake` must have exact version 4.4.1 and neither setuid nor setgid mode.
This is the actual executable needed by subsequent builds, not a package
registration, pkgsrc patch-set qualification or upstream full Perl-based
test suite.

From a fresh isolated consumer cwd, the staged executable must support GNU
jobserver features, shell functions, included config, wildcard/pattern
rules, order-only prerequisites, normal parallel `-j2` and recursive
`$(MAKE)`. It compiles and links two C units and runs the result, verifies
an unchanged build remains up to date even after its order-only directory
changes, then checks a changed header causes a rebuild and a different
compiled result. A deliberately failing ordinary recipe must report
failure and not execute the next line. Both actual host consumer runs
passed, including scratch cleanup, and the executable was installed with
mode 0755. The native proof remains pending; the serial plan has 136 full
commands, still max 210 bytes including result markers. The locked Perl
5.44.0 recipe has a MINIX Configure patch and extra dependency/patch
requirements; it remains a separate next prerequisite for OpenSSL 3.6.5.

Targeted [CI #11](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53280874468),
job `165003068973`, source `2fceb82b183d63f15f94dec264d90324897ab2a0`,
repeated the successful native zlib and curl staged dependency closure.
Native GNU make 4.4.1 configured successfully and its upstream bootstrap
compiled all sources under native Clang 3.6. Configure reported
`posix_spawn`, synchronous spawn failures and working `vfork`; the final
native link nevertheless failed with undefined `confstr` at
`src/job.c:2433/2437`. No native GNU make installation or consumer success
is claimed. The existing installed-prerequisite gate remains unchanged.

The locked GNU make source calls `confstr(_CS_PATH,...)` only in its
`USE_POSIX_SPAWN` branch; configure tests `posix_spawn` but does not check
`confstr` itself, so an invented `ac_cv_func_confstr` cache value would not
repair this. Upstream explicitly documents `--disable-posix-spawn`, which
selects its existing fork/exec implementation and leaves its normal
`AC_FUNC_FORK` detection in place. The new small source-media probe first
compiles and runs a real ordinary fork/exec/wait baseline; failure is a
fatal prerequisite error. Only afterward does it test the declaration,
compile, link and actual `confstr(_CS_PATH)` result. The measured `no`
appends the documented option; measured `yes` retains upstream automatic
spawn configuration. The generated `USE_POSIX_SPAWN` header is recorded
and must be undefined after a `no`. No libc symbol or upstream code is
replaced, and compiler and runtime errors stay visible.

The host regression verified the real available API, a controlled link
failure of only the optional `confstr` object, and refusal to continue
with a broken baseline. Actual GNU make was built and installed with its
normal selected spawn implementation and with the measured optional-link
failure selecting the documented fallback. Both real installed consumers
passed the same parallel/recursive, pattern/order-only, incremental C
build and failure-propagation tests. The normal host binary imported
`confstr`; the fallback binary imported neither `confstr` nor `posix_spawn`.
The real serialized configure argument plan was checked for both decisions
and a path containing spaces. The source-media checksum includes the new
probe and the upstream archive remains unchanged. The 140-command
complete serial plan remains bounded at 210 bytes including result
markers. Native proof of the fallback, Perl and OpenSSL 3 still awaits
qualification.

Targeted [CI #12](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53284849147),
job `165015763727`, source `abde876990386f1bd552f6725ca58f8e05772539`,
confirmed the actual native GNU make 4.4.1 core. The fork/exec baseline
passed, native `confstr` was unavailable at link, and the documented
upstream fallback was selected and confirmed in its generated header.
Native shell bootstrap and stage passed; the actual installed GNU make
consumer verified parallel/recursive, pattern/order-only, incremental C
rebuild and recipe failure propagation (`MINIX_GMAKE_CORE_STAGED_PREFIX_OK`).
The earlier native bmake/pkgconf/Tcl/zlib/curl closure proofs repeated
successfully. The overall installed-consumer gate still correctly failed;
this remains a staged toolchain proof, not installed pkgsrc or TLS.

The next actual OpenSSL build-tool prerequisite is Perl 5.44.0 from the
locked `lang/perl5` recipe tree `6400dd17b0a0e818eb3e0e6c11792b7dac19ef3d`.
The host fetches the exact upstream CPAN archive (21,265,451 bytes), checks
the locked SHA-512/BLAKE2s and the expanded tar SHA-256. The archive is
unmodified, and the private-prefix guard and two consumer sources are
checksummed alongside it. Upstream INSTALL requires C89 plus a minimal
C99 subset, not C17; it already includes `hints/minix.sh` and matches the
actual guest's `Minix` system name. No broad recipe patch set or unrelated
compiler overrides are applied speculatively. The native Configure selects
its supported nonthreaded, static-libperl profile; its MINIX library list
`m crypt c` and `/usr/lib` search path follow the locked recipe policy. The
separate private Perl prefix is inside a fresh, large scratch directory
with at least 768 MiB free, not in the small existing base-root staging
prefix. The measured host source/build and install consumed approximately
238 MiB and 66 MiB respectively. The actual verified staged GNU make is
on PATH during Configure, native bootstrap, build and install.

The first real host Configure revealed a particularly important default:
`installscript` was `/usr/local/scripts` despite a private `-Dprefix`.
That build was stopped before installation and its prefix stayed empty.
The corrected candidate explicitly sets script/site/vendor destinations
inside its private prefix and must pass a fail-closed check of *all*
generated install paths, the empty private prefix, no `/usr/bin/perl`
link, and the selected profile before building and again immediately
before installing. A persistent host regression refuses out-of-prefix,
traversal, system link and reused-prefix fixtures. This prevents a false
private install claim or any overwrite of the guest's base tools.

With the corrected plan, exact host Perl 5.44.0 actually built miniperl,
then the full upstream core interpreter and default supported extensions,
and installed them in the private prefix using the exact GNU make 4.4.1.
The separate miniperl test checks real version, list/hash arithmetic,
binary data and regex operations without installed modules. The installed
interpreter test verifies its private configuration and module paths,
core OpenSSL-related modules (including Config, Cwd, FindBin, File::Spec,
File::Path, File::Glob, Getopt::Std, IPC::Cmd, POSIX, Fcntl, IO and
List::Util), local binary file I/O and an actual child process. All passed
on the host. The exact locked OpenSSL 3.6.5 source was additionally configured
on the host with that installed Perl, successfully producing `Makefile`
and `configdata.pm`; no OpenSSL compilation, installation or TLS test was
performed. Native miniperl and installed build-tool receipts are independent
and pending; no full Perl test suite, pkgsrc registration, OpenSSL, TLS,
Tk or C17 is certified. The host serial regression covers 161 complete
commands, still at most 210 bytes including result markers, and all actual
native stages and the 120-minute job have bounded timeouts.

Native [CI #13](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53289340261), job `165029960913`, exact commit `f7bccd3ec87ab55fe8e543e112c4da4f96336e75`, repeated the earlier native stages but failed Perl. Configure's first fatal artifact-generation error at 11:42:26 UTC was MINIX sed rejecting `s!define\t!define !` in upstream `config_h.SH` (`RE error: trailing backslash`). Configure nevertheless proceeded and reported `Not re-extracting config.h`; miniperl then failed because I8TYPE/U32TYPE/IVTYPE/NVTYPE/Size_t/PerlIO definitions were missing. The earlier failed cross-thread getenv probe was a handled conservative result; the native installed baseline also reported `getentropy() NOT found`, not grounds to fabricate entropy. The exact upstream archive remains unchanged, and the separately checksummed patch transforms only the generated script's one exact sed argument to a POSIX literal tab and explicitly terminates on sed failure. Original script SHA-256 `364b1a671bad50bb5a18ac4462260b877b06c9eb6c2cbd4261c774d74ed50689`, patched `aa38de30cd9e95b45d77054c8ab88dec33d63dd0911387e2e428c3561e8c7d88`.

The host regression extracts the genuine script from the verified archive, reproduces the specific rejection using a controlled sed wrapper, verifies byte-identical successful transformation vs GNU sed and refuses repeated patch or failed sourced extraction. Actual host Perl 5.44.0 Configure with the patch completed, and the real generated header compiled and ran the new type/width/PerlIO C smoke. The native harness now requires this actual generated-header compile/run before miniperl. No macros, libc symbols or probe answers are fabricated. The serial model with the independent OpenSSL candidate stages covers 193 commands, at most 219 bytes including receipts. Native Perl and OpenSSL remain unqualified; the installed prerequisite gate is unchanged.

Native [CI #14](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53294383269), job `165045771504`, commit `a31a214bd3f80c864cf658fd920cd245221f09c1`: portable header extraction and the generated native header compile/run passed. Miniperl then reached native final linking and failed with `util.o: Perl_my_setenv: undefined reference to S_env_alloc`. Upstream Configure's raw symbol scan reported setenv available but unsetenv absent; the upstream helper is guarded only by missing setenv yet called whenever unsetenv is missing. The checked MINIX headers actually declare `unsetenv` as `__unsetenv13` and `time` as `__time50`. The same log shows generated `Time_t=int` used as `time_t*` (native long long), an independent dangerous width mismatch from the raw symbol scan.

The native candidate now compiles, links and runs a real header-resolved libc probe (setenv assignment/overwrite, unsetenv actual deletion, time writing a native `time_t` and localtime). Only a successful probe supplies the corresponding supported Configure cache answers and literal type name `time_t`; no unmeasured symbol, fake implementation or fallback is injected. If either interface does not work, stop before Configure, rather than falling back to an environment write with incorrect deletion semantics. The generated header must also contain HAS_SETENV/HAS_UNSETENV/HAS_TIME and compile with the actual `time_t` size and compatible pointer type. The original source archive and pkgsrc lock remain unchanged. Actual Linux host probe (time_t=8), Configure, generated header compile/run, GNU make miniperl and the expanded interpreter smoke (including environment set/delete, time/localtime, negative multiply/power) passed. 196-command serial regression, maximum 219 bytes. Other CI14 old-Clang ASSUME and syscall declaration warnings are not considered resolved by this correction; the expanded arithmetic smoke is a regression, not full interpreter certification. Native rerun required; no installed Perl/OpenSSL claim.

Native [CI #15](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53301878543), job `165069338189`, exact commit `ddd7a96582edfd94f202d4aca91718d15231d377`: real header-resolved native libc probe (`time_t=8`), generated header, native miniperl link and upstream Exporter/buildcustomize passed. The separate interpreter smoke then failed at negative arithmetic, after initial list/hash/binary/regex/environment/time checks. Native Clang 3.6 warned on `NEGATE_2IV` call sites (power, multiplication and others) that ASSUME side effects were discarded and `TARGi_iv` was uninitialized. The smoke previously combined multiply and power, so the exact failing operator was not independently known.

The locked Perl 5.44.0 `handy.h` defines ABS_IV_MIN through NEGATE_2UV, which embeds an ASSUME, and then passes that expression into NEGATE_2IV's ASSUME. The exact standalone macros reproduced failure on actual official Clang 3.6.2 Linux x86_64 (archive SHA-256 `70ff742456459ecad363462c72cba00aaa5473f699da29a2a6125ee7edfb967a` measured; not a native MINIX compiler binary). The correction changes only this constant to `((UV) -((IV_MIN) + 1) + 1U)`, preserving the same overflow-safe computation and the original NEGATE_2IV/NEGATE_2UV assumptions, debug behavior and formulas. Original `handy.h` SHA-256 `d15ace5bc70da8b8beb53cf5aef8796312338a7df8eaea0b5131ec5cb975a666`, patched `db3a44ec06e333fa82b128229d59a50d11c4dddb820f19a0466db83212c9f0c6`; archive unchanged, separate checksummed exact patch/fixture.

Actual old Clang 3.6.2 objects compiled from the upstream header before correction failed strict uninitialized/assume diagnostics; after correction the actual full generated host Perl header fixture compiled with `-Werror=uninitialized -Werror=assume`, linked with the host compiler and ran successfully. Separate 32/64-bit IV-width macro fixtures stored the signed outputs 0,-7,-8,-42,-343 and exact IV_MIN, verified roundtrip and widening. A direct unmaterialized widening of a 32-bit minimum to long long in an artificial x86_64 old-compiler model showed an independent old optimizer issue despite correct IV bits; actual stored signed values were correct. A real i386 object/static ELF was built but could not execute on this host. Therefore no general old-Clang or native i386 qualification is claimed. Modern host GCC Configure, full miniperl build and expanded interpreter smoke passed. The native harness now requires actual generated-header negation compile/run before miniperl; runtime smoke calculates multiply and power separately with exact observed/expected failure values, even power and reversed multiplication. Serial model 199 commands, maximum 219 bytes. Native CI rerun required; installed gate and independent OpenSSL candidate stages remain unchanged.

Native [CI #16](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53306937001), job `165085217775`, commit `2fd68afaa2ef122fd2acbf41886792fc52f657b3`: the corrected native negation fixture, actual miniperl build, and richer negative arithmetic/operator smoke all passed (`MINIX_PERL_MINIPERL_BOOTSTRAP_OK`). The subsequent full build failed in ExtUtils/MM_Unix.pm at line 2553 with `Unsupported directory function "opendir"`; Configure had reported `readdir() NOT found`, and Perl's actual pp_open_dir is compiled out if HAS_READDIR or Direntry_t is absent. The checked MINIX dirent.h declares `opendir` as `__opendir30`, `readdir` as `__readdir30` and `readdir_r` as `__readdir_r30`; raw unversioned symbol detection therefore cannot establish the header-resolved API. Other dir functions were found by raw scan, but not yet qualified as a complete lifecycle.

The new native C probe creates a unique disposable directory with two known files and a subdirectory, opens and enumerates exact contents without order assumptions or duplicates, checks EOF, uses an opaque telldir/seekdir cookie to repeat the next entry, rewinds, closes and reopens via fdopendir, matches dirfd/fstat directory identity and checks the transferred descriptor closes (EBADF). Cleanup is restricted to the private fixture. Only the successful real compile/link/run selects measured upstream Configure cache values for dirent, readdir, seekdir, telldir, rewinddir, closedir, dirfd and fdopendir. No unmeasured reentrant directory APIs or fallback functions are enabled. The generated header must expose the actual Direntry_t and measured feature macros, non-void closedir, and compile/run against real opendir/readdir/closedir. The interpreter smoke separately checks known entries, cookie roundtrip, rewind, EOF, close/reopen and cleanup before full build. Existing arithmetic, time and other checks remain.

Actual host proof against the locked Perl 5.44.0 source: C probe compiled with strict warnings and passed twice with no leftovers; host Configure and generated header passed; actual GNU make miniperl and complete full Perl build including extensions passed. Both actual interpreters passed the expanded directory and previous arithmetic smoke; full Perl loaded ExtUtils::MM_Unix and Digest::SHA, verified the ext directory listing and SHA-256 of `abc`. The host-only build did not use all private installation path arguments, so the existing private-install guard correctly refused `/usr/local/scripts`; no host installation was attempted or claimed. Native explicit script destinations and private-install guard remain unchanged. Exact serial model is 203 commands, maximum 219 bytes. Native full Perl, installed prefix, OpenSSL and original installed pkgsrc gate remain pending, without modifying the already-qualified unrelated cores.

Native [CI #17](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53314147381), job `165107812365`, exact commit `bd67b3b34169f798673117c7fd11a569da33e173`: the real native directory probe, miniperl and richer consumer passed; the full build advanced through dynamic modules but failed Time::HiRes Makefile.PL (`gettimeofday() NOT found` in raw Configure scan; `code=6400`, target `HiRes.so` error 2). The module trusts the existing `d_gettimeod` Configure answer and does not rescan when false. Exact MINIX headers alias gettimeofday/getitimer/setitimer to `__gettimeofday50`, `__getitimer50`, `__setitimer50`, and clock_gettime/clock_getres/nanosleep similarly; checked native libc source contains the actual implementations. The new direct public-header C probe verifies real wall-time range and advancement, realtime clock/resolution, a 50 ms nanosleep, and local process interval timer arm/query/disarm with no delivered signal or system time changes. Only successful compilation/link/runtime permits supported cache answers d_gettimeod/d_nanosleep/d_getitimer/d_setitimer; generated header must expose those measured features and real gettimeofday. No wall-time replacement or unsupported function is fabricated.

CI17 also logged nonfatal direct preprocessing of internal `sys/cdefs_elf.h` by Errno's generic dependency-header scanner at 15:45:59 UTC (missing __GNUC_PREREQ__), then the Errno target completed. The separate exact upstream generator patch for MINIX GCC-compatible preprocessing uses a real `<errno.h>` translation unit via existing `-E -dM`, not top-level internal dependency headers, and checks preprocessing exit status. Original `Errno_pm.PL` hash `97450182335f470cbcaefe6b45d78f6aefe5ece6afd86ce9ee55e79fc071134a`, patched `03641281f7fffe332c2fdf24ae22b1758728a9b08e9c882149a1eddad5ef4b02`; archive unchanged, patch/test separately checksummed. Pod::Man warned during parallel dependency staging that Pod::Simple was absent; the Pod::Simple target ran immediately afterward. It was not the terminal error, and private profile man-page installation is already disabled; both actual modules must load in the new smoke.

Actual host proof against locked Perl 5.44.0: strict C timing probe and exact C errno values passed; host model executes the actual patched Errno MINIX branch with actual host Config/CPP/headers, generated constants match C and the fixture reports no CPP error. Host Configure, miniperl and previous richer smoke, full GNU make build, private destination guard, and actual private `gmake install` using all explicit script destinations passed. Both full and installed interpreters passed Time::HiRes gettimeofday/usleep/nanosleep/clock_gettime/getres/getitimer/setitimer, exact six C errno constants, Pod::Simple/Pod::Man; installed smoke verifies these module paths under the private prefix and existing installed core modules/local child/files also passed. The native harness now requires the same full-build module smoke before installation and its installed-prefix repeat before OpenSSL. Serial model 211 complete commands, maximum 224 bytes including markers. Native full Perl/install/OpenSSL and original installed pkgsrc gate remain unqualified; no unrelated core modified.

Native [CI #18](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53323413763), job `165137171816`, exact commit `1ea48da6837629cbd9a1fd42e1b425e44fa3059b`: **native Perl 5.44.0 completed full build, private installation and installed core qualification**. The real Time::HiRes/Errno/Pod::Simple/Pod::Man tests passed both full build and installed interpreter (gettimeofday/usleep/nanosleep/clock_gettime/getres/getitimer/setitimer and exact C errno constants), private guard, installed module paths, local file/child/core tests passed (`MINIX_PERL_CORE_STAGED_PREFIX_OK`). This is not a registered pkgsrc installation. The same run continued to independently locked OpenSSL 4.1.1: official source preparation, actual native Perl Digest::SHA, and read-only source extraction passed; native strict `openssl-posix-build` failed at `strdup` declaration hidden by POSIX-only namespace. See [independent candidate notes](OPENSSL-CANDIDATES.md). The existing installed prerequisite gate still correctly fails; no OpenSSL native SDK or TLS qualification yet.
