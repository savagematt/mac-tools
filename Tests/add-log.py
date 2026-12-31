#!/usr/bin/env python3
"""Turns a controller log into a test: Tests/add-log.py <log> <name>

Keeps only the lines that ReplayTests.swift reads, and replaces addresses and
names, as this repository is public. Read the result before committing it.
"""
import pathlib, re, sys

log, name = pathlib.Path(sys.argv[1]), sys.argv[2]
lines = log.read_text().splitlines()
started = next(l for l in lines if " Started " in l)
wanted, address = re.search(r"([^:,]+) ((?:[0-9a-f]{2}-){5}[0-9a-f]{2})$", started).groups()
wanted = wanted.strip()
TIME = r"^ *[0-9.]+  "
KEEP = re.compile(TIME + r"(State: |Step \d+: (forget|scan|pair|connect)|  Settings: (pressed|confirmed)|"
                  r"  It’s off the lists|  Still listed|  Saw: |  Not paired after|WORKED|ENDED)")
out = []
for l in lines:
    if l.endswith("--- bluetoothd") or "--- bluetoothd" in l: break
    if not KEEP.match(l): continue
    if "  Saw: " in l:
        l = re.sub(r"Saw: .*", "Saw: wanted" if address in l else "Saw: nothing", l)
    elif "WORKED" in l or "ENDED" in l:
        l = re.sub(r"(WORKED|ENDED).*", r"\1", l)
    l = l.replace(address, "00-00-00-00-00-01").replace(wanted, "Controller")
    others = set(re.findall(r"(?:[0-9a-f]{2}-){5}[0-9a-f]{2}", l)) - {"00-00-00-00-00-01"}
    if others: sys.exit(f"another device's address is in: {l}")
    out.append(l)
target = pathlib.Path(__file__).parent / "ControllersTests/Logs" / f"{name}.txt"
target.write_text("\n".join(out) + "\n")
print(f"{target}: {len(out)} lines")
