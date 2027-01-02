#!/bin/sh
# Perl 5.44.0's generated config_h.SH uses nonportable sed \t. MINIX CI13
# rejected the script and Configure continued with an empty config.h. Change
# exactly the upstream command to use a literal tab and propagate sed failure.
set -eu
[ "$#" -eq 1 ] || exit 2
file=$1
[ -f "$file" ] && [ ! -L "$file" ] || exit 1
work=$(mktemp "${file}.qa.XXXXXX")
trap 'rm -f "$work"' 0
trap 'exit 1' 1 2 15
awk '
BEGIN {
    q=sprintf("%c",39); bs=sprintf("%c",92); tab=sprintf("%c",9)
    old="-e" q "s!define" bs "t!define !" q
    new="-e " q "s!define" tab "!define !" q " || exit 1"
}
{
    p=index($0,old)
    if(p){
        if($0 !~ /^sed <<!GROK!THIS! >\$CONFIG_H / || p+length(old)-1!=length($0)) exit 2
        print substr($0,1,p-1) new; count++
    } else print
}
END {if(count!=1) exit 2}
' "$file" > "$work"
# The locked upstream file has mode 0555. Replace atomically in the private tree.
chmod 555 "$work"
mv "$work" "$file"
printf '%s\n' 'PERL_CONFIG_HEADER_PORTABLE_SED_APPLIED'
