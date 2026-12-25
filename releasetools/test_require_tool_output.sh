#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. releasetools/require_tool_output.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Ordinary fixture: successful output, real empty output, a failure
# without output and a failure after emitting otherwise matching data.
capture_tool_output "$work/out" printf '%s\n' expected
grep -Fx expected "$work/out"
capture_tool_output "$work/out" true
test ! -s "$work/out"
if capture_tool_output "$work/out" false; then exit 1; fi
test ! -e "$work/out"
if capture_tool_output "$work/out" sh -c 'printf "%s\n" expected; exit 7'; then exit 1; fi
test ! -e "$work/out"
echo 'PASS: required tool exit checked; zero/partial output cannot hide failed producers'
