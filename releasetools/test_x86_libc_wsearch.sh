#!/bin/sh
# Target archive check in both models; ordinary host runtime smoke on amd64.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
sh releasetools/build_x86_libc_wsearch.sh both "$work"
# The object already contains the twenty-one actual public symbols and typed
# references, with no unresolved imports; host libc supplies startup only.
"${CC:-cc}" -m64 -std=gnu99 -Wall -Wextra -Werror -fno-builtin -no-pie \
    releasetools/x86_libc_wsearch_runtime.c \
    "$work/obj.amd64/consumer/libc-wsearch.64.rel" -o "$work/host-smoke"
"$work/host-smoke"
echo "PASS: native amd64 host wide string and array search, comparison, and copy/fill/move fixtures"
