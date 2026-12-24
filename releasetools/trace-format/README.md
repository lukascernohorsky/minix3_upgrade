# Synthetic diagnostic record experiment (T01)

The original BSD-2-Clause developer-only core handles a fixed eight-byte
format: version, category, outcome, reserved zero and a little-endian
duration in microseconds. The six category/outcome buckets retain only
count, sum and minimum/maximum duration, with a fixed sample cap.

This is an isolated offline format and aggregate test. It is not linked
into MINIX, does not capture IPC or other events, and has no instrumentation,
system interface, clock or collector. No addresses, identifiers or message
payload fields exist. The production tracing feature remains absent/off.

Run `sh releasetools/test_trace_format.sh --amd64-tree ../minix-amd64`
from the repository root for the synthetic host fixtures and target object
checks. `TRACE_FORMAT_UBSAN=1` enables the optional host sanitizer.
