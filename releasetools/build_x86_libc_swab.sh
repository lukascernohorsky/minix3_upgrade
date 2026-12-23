#!/bin/sh
# Standalone target byte-pair conversion archive.
set -eu
exec sh "$(dirname "$0")/build_x86_libc_archive.sh" swab "$@"
