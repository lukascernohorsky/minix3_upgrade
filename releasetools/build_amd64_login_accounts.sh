#!/bin/sh
# Use a private, fresh prefix only. The caller supplies one test-only bcrypt
# verifier in a file. No password, global default, autologin or host database.
set -eu
[ "$#" -eq 3 ] || { echo "usage: $0 NBPWD_MKDB HASH_FILE NEW_DIRECTORY" >&2; exit 2; }
export LC_ALL=C
umask 077
test -x "$1"
test -f "$2"
mkdir "$3"
dest=$(cd "$3" && pwd -P)
mkdir "$dest/etc"
here=$(cd "$(dirname "$0")/.." && pwd -P)
awk -F: 'BEGIN{OFS=":"}
    /^[[:space:]]*(#|$)/ {next}
    NF!=10 || $1=="bootqa" || $3==1001 {exit 1}
    {$2="*"; print}' "$here/etc/master.passwd" > "$dest/ptmp"
awk 'NR!=1 || length!=60 || !/^\$2a\$1[2-4]\$[.\/A-Za-z0-9]+$/ {exit 1}
    {print "bootqa:" $0 ":1001:1001::0:0:Boot QA:/home/bootqa:/bin/sh"}
    END {if(NR!=1)exit 1}' "$2" >> "$dest/ptmp"
awk -F: '$1=="bootqa" || $3==1001 {exit 1} {print}' "$here/etc/group" > "$dest/etc/group"
echo 'bootqa:*:1001:' >> "$dest/etc/group"
"$1" -L -p -V 1 -d "$dest" "$dest/ptmp"
for file in master.passwd passwd pwd.db spwd.db group; do test -s "$dest/etc/$file"; done
awk -F: '$1=="bootqa" && $2=="*" && $3==1001 && $4==1001 && $7=="/bin/sh"{ok++}
    END{exit ok!=1}' "$dest/etc/passwd"
