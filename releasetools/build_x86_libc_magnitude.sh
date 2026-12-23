#!/bin/sh
# Standalone target integer magnitude archive.
set -eu
exec sh "$(dirname "$0")/build_x86_libc_archive.sh" magnitude "$@"
