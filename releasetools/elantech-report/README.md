# Elantech offline report

This standalone developer tool uses the portable legacy Elantech core
with three fixed illustrative profiles. It has no hardware access or
input-event injection and does not infer a movement event from a pair
of independent positions. Calibration bounds and the software scale
are illustrative, not physical measurements.

```sh
make
./elantech-report old
./elantech-report new
./elantech-report scroll
make check
make clean
```

Button differences compare the two supplied snapshots even if calibrated
positions are unavailable. They do not generate or infer input events.
