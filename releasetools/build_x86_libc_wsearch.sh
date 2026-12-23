#!/bin/sh
# Standalone target wide-character search archive.
set -eu
exec sh "$(dirname "$0")/build_x86_libc_archive.sh" wsearch "$@"
