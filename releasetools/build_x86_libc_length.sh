#!/bin/sh
# Standalone target narrow/wide bounded-length archive.
set -eu
exec sh "$(dirname "$0")/build_x86_libc_archive.sh" length "$@"
