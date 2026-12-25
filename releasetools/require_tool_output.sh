#!/bin/sh
# Source this helper in POSIX test runners. A successful consumer must
# never hide a failed producer, including producers emitting valid-looking
# partial output. Output is removed on failure.
capture_tool_output()
{
    output=$1
    shift
    if "$@" > "$output"; then
        return 0
    fi
    rm -f "$output"
    printf 'Required test tool failed: %s\n' "$1" >&2
    return 1
}
