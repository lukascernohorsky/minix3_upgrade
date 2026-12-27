#!/bin/sh
set -eu
report=${1:-./usb2-power-report}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for profile in keyboard hub storage composite; do
    case "$profile" in
      keyboard) self=no; wake=yes; current=50;;
      hub) self=yes; wake=yes; current=0;;
      storage) self=no; wake=no; current=500;;
      composite) self=yes; wake=no; current=50;;
    esac
    "$report" "$profile" > "$work/got"
    cat > "$work/want" <<END
Illustrative USB2 profile: $profile
Declared self-powered: $self
Declared remote wakeup support: $wake
Declared maximum bus current (mA): $current
Synthetic descriptor metadata only; not measured current or a power decision.
END
    cmp "$work/want" "$work/got"
done
"$report" --help > "$work/got"
grep -Fx 'Usage: usb2-power-report keyboard|hub|storage|composite' "$work/got"
for args in 'unknown' 'keyboard extra'; do
    rc=0
    "$report" $args > "$work/got" 2> "$work/err" || rc=$?
    test "$rc" -eq 2
    test ! -s "$work/got"
done
echo 'PASS: four offline USB2 power profiles and CLI argument checks'
