#!/bin/sh
# Execute the actual ordinary exec-chain fragment using a private host file.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
awk '/^reason=EXEC_REPEAT$/ {p=1} p {print} /^echo ARCHIVEQA_EXEC_OK$/ && p {p=0;n++} END {if(n!=1)exit 1}' \
    "$root/releasetools/amd64_transfer/archiveqa.sh" > "$tmp/fragment"
cd "$tmp"
printf '%s\n' 'MINIX native archive fixture' > payload
sh -eu fragment > result
grep -Fxq ARCHIVEQA_EXEC_OK result
test "$(cat payload)" = 'MINIX native archive fixture'
# Test the exact recursive command separately with wrong identity values.
# A literal dollar sign must never be treated as an actual process ID.
awk '/^code=/{p=1} p{print} /^fi.$/ && p{exit}' fragment > code-only
. ./code-only
for wrong_pid in '$' 0; do
    if /bin/sh -c "$code" "$code" "$wrong_pid" 0 3<payload; then exit 1; fi
done
printf '%s\n' 'different fixture' > payload
if sh -eu fragment > bad-result; then exit 1; fi
if grep -Fxq ARCHIVEQA_EXEC_OK bad-result; then exit 1; fi
printf '%s\n' 'MINIX native archive fixture' > payload
: > absent-exec
if sh -eu fragment > bad-result; then exit 1; fi
if grep -Fxq ARCHIVEQA_EXEC_OK bad-result; then exit 1; fi
echo 'PASS: actual ordinary exec-chain fragment requires original PID and inherited fd, failure exit, unchanged data and absent path'
