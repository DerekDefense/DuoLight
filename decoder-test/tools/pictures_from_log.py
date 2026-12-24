#!/usr/bin/env python3
"""Takes the pictures out of a log written by check_on_mac.sh."""
import base64, collections, pathlib, re, sys

parts = collections.defaultdict(str)
for name, data in re.findall(r"PICTURE (\S+) (\S+)", open(sys.argv[1], encoding="utf-8", errors="replace").read()):
    parts[name] += data
for name, data in parts.items():
    path = pathlib.Path(sys.argv[2]) / f"{name}.jpg"
    path.write_bytes(base64.b64decode(data))
    print(path)
