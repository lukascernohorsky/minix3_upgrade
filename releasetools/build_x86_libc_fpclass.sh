#!/bin/sh
# Standalone target floating classification archive; no runtime.
set -eu
exec sh "$(dirname "$0")/build_x86_libc_archive.sh" fpclass "$@"
