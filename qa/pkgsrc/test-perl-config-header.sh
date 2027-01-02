#!/bin/sh
# Test actual upstream generator from the already verified archive. The
# wrapper models the specific MINIX sed rejection, not a native execution.
set -eu
[ "$#" -eq 1 ] || exit 2
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
case "$1" in /*) archive=$1;; *) archive=$(pwd)/$1;; esac
work=$(mktemp -d "${TMPDIR:-/tmp}/perl-header-test.XXXXXX")
trap 'rm -rf "$work"' 0
trap 'exit 1' 1 2 15
cd "$work"
tar xf "$archive" perl-5.44.0/config_h.SH
cd perl-5.44.0
mv config_h.SH original.SH
cp original.SH patched.SH
# This deliberately inert sample is for transformation equivalence only;
# actual native type values come from the real Configure probe.
printf '%s\n' "d_alarm=define" "i8type='signed char'" "i8size=1" "useperlio=define" > config.sh
CONFIG_H=reference.h sh ./original.SH
sh "$here/patch-perl-config-header.sh" patched.SH
if sh "$here/patch-perl-config-header.sh" patched.SH; then exit 1; fi
mkdir mock
REAL_SED=$(command -v sed); export REAL_SED
cat >mock/sed <<'SH'
#!/bin/sh
for arg do
    case "$arg" in *'\t'*) echo 'modeled nonportable sed tab rejection' >&2; exit 1;; esac
done
exec "$REAL_SED" "$@"
SH
chmod +x mock/sed
if PATH="$PWD/mock:$PATH" CONFIG_H=broken.h sh ./original.SH; then exit 1; fi
PATH="$PWD/mock:$PATH" CONFIG_H=portable.h sh ./patched.SH
cmp reference.h portable.h
# A genuine sed failure must terminate the sourced extraction, rather than
# continue to the next command in Configure's shell.
cat >mock/sed <<'SH'
#!/bin/sh
exit 1
SH
if PATH="$PWD/mock:$PATH" CONFIG_H=failed.h sh -c '. ./patched.SH; echo unexpected > continued'; then exit 1; fi
[ ! -e continued ]
grep -Eq '^#define[[:blank:]]+I8TYPE[[:blank:]]+signed char' portable.h
printf '%s\n' 'PERL_CONFIG_HEADER_PORTABILITY_HOST_MODEL_OK (not native Configure)'
