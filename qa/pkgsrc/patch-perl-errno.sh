#!/bin/sh
# Errno's generic GCC path preprocesses each discovered dependency header as
# top level; MINIX internal cdefs_elf.h requires public cdefs.h. Scan one
# real public errno translation unit using the existing GCC -dM path instead.
set -eu
[ "$#" -eq 1 ] || exit 2
file=$1
[ -f "$file" ] && [ ! -L "$file" ] || exit 1
work=$(mktemp "${file}.qa.XXXXXX")
trap 'rm -f "$work"' 0
trap 'exit 1' 1 2 15
awk '
BEGIN {q=sprintf("%c",39); tab=sprintf("%c",9); bs=sprintf("%c",92)}
$0=="    } elsif ($^O eq " q "haiku" q ") {" {
    print "    } elsif ($^O eq " q "minix" q " && $Config{gccversion} ne " q q ") {"
    print "        open(CPPI, " q ">" q ", " q "errno.c" q ") or die " q "Cannot open errno.c" q ";"
    print "        print CPPI " "\"#include <errno.h>" bs "n\";"
    print "        close(CPPI) or die " q "Cannot close errno.c" q ";"
    print "        push(@file, " q "errno.c" q ");"
    inserted++
}
$0=="    close(FH);" {
    print "    if ($^O eq " q "minix" q " && $file eq " q "errno.c" q ") {"
    print "        close(FH) or die " q "Cannot preprocess public errno.h" q ";"
    print "    } else { close(FH); }"
    closed++; next
}
$0==tab "close(CPPO);" {
    print tab "if ($^O eq " q "minix" q ") { close(CPPO) or die " q "Cannot preprocess errno values" q "; }"
    print tab "else { close(CPPO); }"
    expanded++; next
}
{print}
END {if(inserted!=1 || closed!=1 || expanded!=2) exit 2}
' "$file" > "$work"
chmod 444 "$work"
mv "$work" "$file"
printf '%s\n' 'PERL_ERRNO_PUBLIC_HEADER_APPLIED'
