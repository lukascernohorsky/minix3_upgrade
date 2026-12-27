#!/bin/sh
# Run ONLY after booting a disposable, offline, digest-verified MINIX SATA guest.
# Arguments: package tree, selected component; all verifies the whole stack.
set -eu
[ "$#" -eq 2 ] || { echo 'usage: guest-qualify.sh /usr/pkgsrc libai|agent|ide|bitkeeper|all' >&2; exit 2; }
[ "${MINIX_QA_DISPOSABLE:-}" = 1 ] || { echo 'requires disposable guest, no production installation' >&2; exit 1; }
case "$(uname -s)" in Minix|MINIX) ;; *) echo 'not a native MINIX guest' >&2; exit 1;; esac
case "$(uname -m)" in i386|i486|i586|i686|i[3-6]86) ;; *) echo 'not qualified i386 target' >&2; exit 1;; esac
case "$2" in libai|agent|ide|bitkeeper|all) ;; *) exit 2;; esac
[ "$(id -u)" = 0 ] || { echo 'package install requires guest root' >&2; exit 1; }
for x in bmake pkg_add pkg_info pkg_delete cc; do command -v "$x" >/dev/null || { echo "missing native $x" >&2; exit 1; }; done
base=$(CDPATH= cd -- "$1" && pwd)
# Build a real C17 executable, verify ABI by running it. Do not silently downgrade C17.
work=$(mktemp -d /tmp/minix-pkgsrc-qa.XXXXXX); trap 'rm -rf "$work"' 0
cat > "$work/probe.c" <<'EOT'
#include <stdio.h>
#include <stdint.h>
int main(void) { if (sizeof(void *) != 4 || sizeof(uint64_t) != 8) return 1; puts("MINIX_C17_I386_OK"); return 0; }
EOT
cc -std=c17 "$work/probe.c" -o "$work/probe"; "$work/probe"
# Each lane must succeed; no fallback to host or cross build.
build_one() (
  component=$1; cd "$base/devel/$component"
  [ -f Makefile ] && [ -f distinfo ] && [ -f PLIST ] || { echo "incomplete package: $component" >&2; exit 1; }
  pkg=$(bmake show-var VARNAME=PKGNAME); prefix=$(bmake show-var VARNAME=PREFIX)
  [ -n "$pkg" ] && [ -n "$prefix" ]; case "$prefix" in /*) ;; *) exit 1;; esac
  # Re-use nothing from previous proof and pre-stage dependencies/distfiles offline.
  if pkg_info -e "$pkg" >/dev/null 2>&1; then echo "package already installed: $pkg" >&2; exit 1; fi
  bmake clean; bmake build
  if [ "$component" != bitkeeper ]; then bmake test; fi
  bmake package
  archive=$(bmake show-var VARNAME=PKGFILE); [ -s "$archive" ]; pkg_add "$archive"
  pkg_info -e "$pkg"; pkg_info -L "$pkg"
  src=$(bmake show-var VARNAME=WRKSRC); [ -d "$src" ]
  case "$component" in
    libai)
      (cd "$src" && bmake check-installed check-installed-headers check-pkgconfig INSTALLED_PREFIX="$prefix" PREFIX="$prefix" TCLSH="$prefix/bin/tclsh" PKG_CONFIG="$prefix/bin/pkg-config") ;;
    agent)
      test "$("$prefix/bin/agent" --version)" = 'agent 0.1.0-dev'
      "$prefix/bin/agent" --help > "$work/agent-help"
      grep '^Cache details:' "$work/agent-help"; grep '^Process cache summary:' "$work/agent-help"
      "$prefix/bin/tclsh" "$prefix/share/agent/terminal.tcl" --help
      "$prefix/bin/tclsh" "$prefix/share/agent/gui.tcl" --help
      (cd "$src" && "$prefix/bin/tclsh" tests/cache-fixture.tcl "$prefix/bin/tclsh" tests/cache-loopback.tcl "$prefix/bin/agent") ;;
    ide)
      "$prefix/bin/ide" --version
      for t in core project syntax search recovery process tasks terminal workspace; do
        "$prefix/bin/ide" --headless --script "$src/tests/$t.test"
      done
      # Native GUI is a separate mandatory lane for a full GUI claim. No simulated display.
      if [ "${MINIX_QA_GUI:-0}" = 1 ]; then
        [ -n "${DISPLAY:-}" ]; "$prefix/bin/ide" --script "$src/tests/gui-events.test"
        echo 'MINIX_IDE_GUI_TEST_COMPLETE'
      else echo 'MINIX_IDE_GUI_NOT_QUALIFIED'; fi ;;
    bitkeeper)
      "$prefix/bin/bk" version
      (cd "$src" && BK_NONET=YES sh scripts/smoke-installed.sh "$prefix/bin/bk" cli) ;;
  esac
  echo "$pkg" > "$work/$component.pkg"
  echo "MINIX_PKG_BUILD_INSTALL_TEST_COMPLETE $component $pkg"
)
if [ "$2" = all ]; then
  # Fail explicitly before work if any recipe is still incomplete. Individual
  # lanes remain independently usable while the BitKeeper recipe is developed.
  for p in libai agent ide bitkeeper; do test -f "$base/devel/$p/Makefile" && test -f "$base/devel/$p/distinfo" && test -f "$base/devel/$p/PLIST" || { echo "all: incomplete $p" >&2; exit 1; }; done
  for p in libai agent ide bitkeeper; do build_one "$p"; done
  for p in bitkeeper ide agent libai; do pkg=$(cat "$work/$p.pkg"); pkg_delete "$pkg"; if pkg_info -e "$pkg" >/dev/null 2>&1; then echo "remove failed: $pkg" >&2; exit 1; fi; done
  echo 'MINIX_PKG_STACK_BUILD_INSTALL_REMOVE_COMPLETE'
else
  build_one "$2"; pkg=$(cat "$work/$2.pkg"); pkg_delete "$pkg"; if pkg_info -e "$pkg" >/dev/null 2>&1; then echo "remove failed: $pkg" >&2; exit 1; fi
  echo "MINIX_PKG_REMOVE_COMPLETE $2"
fi
