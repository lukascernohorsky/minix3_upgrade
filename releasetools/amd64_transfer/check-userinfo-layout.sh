#!/bin/sh
# Structural proof for the actual linked native kernel; not a mapping test.
set -eu
test "$#" -eq 1
export LC_ALL=C
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
objdump -h "$1" > "$tmp/sections"
objdump -t "$1" > "$tmp/symbols"
# The native kernel image lies in a fixed 256 MiB high-half window.
# Convert only the low 32 bits to avoid awk double rounding on ELF64 VAs.
awk '
function hex(s,  v,i,c) {
    v=0
    for(i=1;i<=length(s);i++) {
        c=index("0123456789abcdef",substr(s,i,1))-1
        if(c<0) exit 1
        v=16*v+c
    }
    return v
}
function addr(s) {
    if(length(s)!=16 || substr(s,1,8)!="ffffffff") exit 1
    return hex(substr(s,9))
}
FNR==NR {
    if($2==".usermapped") {
        if(++sections!=1) exit 1
        bytes=hex($3); start=addr($4); end=start+4096
    }
    if($1 ~ /^[0-9]+$/ && $2 ~ /^\./) {
        size[$2]=hex($3); va[$2]=$4
    }
    next
}
BEGIN {
    split("minix_kerninfo kuserinfo kclockinfo",p)
    for(i in p) public[p[i]]=1
    split("kinfo machine kmessages loadinfo arm_frclock minix_kerninfo_user",q)
    for(i in q) private[q[i]]=1
}
{
    name=$NF
    if(name=="usermapped_start" || name=="usermapped_nonglo_start") {
        if(++seen[name]!=1 || addr($1)!=start) exit 1
    } else if(name=="usermapped_end") {
        if(++seen[name]!=1 || addr($1)!=end) exit 1
    } else if(name in public) {
        n=hex($(NF-1)); a=addr($1)
        if(++seen[name]!=1 || $(NF-2)!=".usermapped" || $3!="O" ||
            n<=0 || a<start || a+n>start+bytes) exit 1
        for(k in pub_start) if(a<pub_end[k] && a+n>pub_start[k]) exit 1
        pub_start[name]=a; pub_end[name]=a+n
    } else if(name in private) {
        if(++seen[name]!=1 || $(NF-2)==".usermapped" ||
            (addr($1)<end && addr($1)+hex($(NF-1))>start)) exit 1
    } else if(NF>=4 && $(NF-2)==".usermapped" && $3=="O") {
        exit 1
    }
}
END {
    if(sections!=1 || bytes<=0 || bytes>4096 || start%4096 ||
        start<2147483648 || end>2415919104) exit 1
    for(n in public) if(seen[n]!=1) exit 1
    for(n in private) if(seen[n]!=1) exit 1
    if(seen["usermapped_start"]!=1 || seen["usermapped_nonglo_start"]!=1 ||
        seen["usermapped_end"]!=1) exit 1
    for(n in size)
        if(n!=".usermapped" && size[n] && substr(va[n],1,8)=="ffffffff") {
            a=addr(va[n])
            if(a<end && a+size[n]>start) exit 1
        }
}
' "$tmp/sections" "$tmp/symbols"
echo 'PASS: actual native kernel public information occupies one isolated page'
