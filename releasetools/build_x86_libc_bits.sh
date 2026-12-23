#!/bin/sh
# Original standalone libc bit-operation build entry point.
set -eu
exec sh "$(dirname "$0")/build_x86_libc_archive.sh" bits "$@"
