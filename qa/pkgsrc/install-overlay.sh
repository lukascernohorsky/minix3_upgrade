#!/bin/sh
# Copy only complete candidate recipes to an explicitly chosen pkgsrc tree.
# Never overwrites existing packages; BitKeeper remains a review template.
set -eu
[ "$#" -eq 1 ] || { echo 'usage: install-overlay.sh /path/to/verified/pkgsrc' >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
base=$(CDPATH= cd -- "$1" && pwd)
[ -f "$base/mk/bsd.pkg.mk" ] && [ -d "$base/devel" ]
for p in libai agent ide; do
 [ ! -e "$base/devel/$p" ] && [ ! -L "$base/devel/$p" ] || { echo "existing package: $p" >&2; exit 1; }
 [ -f "$here/overlay/devel/$p/Makefile" ] && [ -f "$here/overlay/devel/$p/distinfo" ] && [ -f "$here/overlay/devel/$p/PLIST" ]
done
for p in libai agent ide; do cp -R "$here/overlay/devel/$p" "$base/devel/$p"; done
printf '%s\n' 'OVERLAY_COPIED libai agent ide; BitKeeper recipe incomplete'
