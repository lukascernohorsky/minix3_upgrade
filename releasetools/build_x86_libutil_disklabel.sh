#!/bin/sh
# Standalone target libutil disk-label data checksum; no disk I/O.
set -eu
exec sh "$(dirname "$0")/build_x86_libc_archive.sh" disklabel "$@"
