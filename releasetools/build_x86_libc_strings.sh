#!/bin/sh
# Standalone target string/radix64 archive; never an executable libc.
set -eu
exec sh "$(dirname "$0")/build_x86_libc_archive.sh" strings "$@"
