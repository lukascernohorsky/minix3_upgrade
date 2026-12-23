#!/bin/sh
# Standalone target integer quotient/remainder archive.
set -eu
exec sh "$(dirname "$0")/build_x86_libc_archive.sh" division "$@"
