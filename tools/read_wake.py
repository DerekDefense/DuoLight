#!/usr/bin/env python3
"""Did the signal that wakes a PC go out, in one piece, and to whom?   read_wake.py RECORDING MAC"""
import collections, sys

data, card = open(sys.argv[1], "rb").read(), bytes.fromhex(sys.argv[2].replace(":", ""))
signal, ways = b"\xff" * 6 + card * 16, collections.Counter()
at = data.find(signal)
while at >= 0:
    before = data[max(0, at - 700):at]     # its packet's headers stand in front, the nearest last
    found = {name: before.rfind(address) for name, address in {
        "Bonjour (IPv4)": bytes([224, 0, 0, 251, 20, 233, 20, 233]), "Bonjour (IPv6)": bytes.fromhex("ff0200000000000000000000000000fb"),
        "the PC": bytes([192, 0, 2, 1]), "everybody": bytes([255] * 4), "everybody near the PC": bytes([192, 0, 2, 255])}.items()}
    way = max(found, key=found.get)
    ways[way if found[way] >= 0 else "?"] += 1
    at = data.find(signal, at + 1)
print("CHECK wake signal:", ", ".join(f"{n} to {way}" for way, n in ways.items()) or "never went out")
