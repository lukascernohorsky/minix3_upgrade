#!/bin/sh
# Perl's ABS_IV_MIN is a constant. Avoid expanding NEGATE_2UV's ASSUME
# inside NEGATE_2IV's ASSUME: Clang 3.6 drops the outer initializer.
set -eu
[ "$#" -eq 1 ] || exit 2
file=$1
[ -f "$file" ] && [ ! -L "$file" ] || exit 1
work=$(mktemp "${file}.qa.XXXXXX")
trap 'rm -f "$work"' 0
trap 'exit 1' 1 2 15
awk '
$0=="#  define ABS_IV_MIN    NEGATE_2UV(IV_MIN)" {
    print "#  define ABS_IV_MIN    ((UV) -((IV_MIN) + 1) + 1U)"; count++; next
}
{print}
END {if(count!=1) exit 2}
' "$file" > "$work"
chmod 444 "$work"
mv "$work" "$file"
printf '%s\n' 'PERL_ABS_IV_MIN_CONSTANT_APPLIED'
