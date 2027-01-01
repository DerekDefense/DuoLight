#!/usr/bin/env python3
"""Who talked to whom while DuoLight was used? Reads what traffic_on_mac.sh recorded and says it in a table.

    read_traffic.py FOLDER DEVICE [WALK'S EXIT CODE]

Ends with 1 if DuoLight reached for anything but the test PC and the search on the local network, or if the recording can't be
relied on: the walk didn't get everywhere, nothing of the app was seen, or the web page opened as a proof isn't in it.
"""
import collections
import ipaddress
import os
import pathlib
import re
import sys

folder, device = pathlib.Path(sys.argv[1]), sys.argv[2]
walked = sys.argv[3] if len(sys.argv) > 3 else "0"
own = {line.strip() for line in (folder / "own-addresses").read_text().split() if line.strip()} | {"127.0.0.1", "::1", "fe80::1"}
PC_PORTS = {47984, 47989, 47998, 47999, 48000, 48002, 48010}  # what Sunshine and Moonlight agree on
GROUPS = "0.0.0.0/8 224.0.0.0/4 255.255.255.255/32 ff00::/8"


def lines(name: str) -> list[str]:
    path = folder / name
    return path.read_text(errors="replace").splitlines() if path.exists() else []


# --- whose process is it?
paths = dict(line.split(None, 1) for line in lines("processes") if len(line.split(None, 1)) == 2)


def kind(name: str, pid: str) -> str:
    path = paths.get(pid, "")
    if path.endswith("/DuoLight.app/DuoLight") or name == "DuoLight":
        return "DuoLight"
    if "sunshine" in name.lower():
        return "the test PC (Sunshine)"
    if "Walk" in name or "Walk-Runner" in path or name.startswith(("testmanagerd", "xcodebuild", "XCT")):
        return "the script that presses the buttons"
    if "/CoreSimulator/" in path or "RuntimeRoot" in path or "simruntime" in path:
        return "the simulated device's own system"
    return "the Mac itself"


# --- the packets
class Packet:
    __slots__ = ("time", "name", "pid", "for_name", "way", "source", "target", "sport", "dport", "size", "what", "proto")


HEAD = re.compile(r"^(\d+\.\d+)\s+\((.*?)\)\s+(IP6?) (?:.*?)?([0-9a-fA-F.:%a-z]+) > ([0-9a-fA-F.:%a-z]+): (.*)$")


def endpoint(text: str, six: bool) -> tuple[str, int]:
    address, dot, port = text.rpartition(".")
    if port.isdigit() and (six and ":" in address or not six and address.count(".") == 3):
        return address.split("%")[0], int(port)
    return text.split("%")[0], 0


packets, strange, no_owner = [], collections.Counter(), 0
for line in lines("packets"):
    m = HEAD.match(line)
    if not m:
        strange[re.sub(r"[0-9a-f:.]{4,}|\d+", "#", line[18:])[:70]] += 1
        continue
    p, about = Packet(), m[2]
    p.time, six = float(m[1]), m[3] == "IP6"
    p.source, p.sport = endpoint(m[4], six)
    p.target, p.dport = endpoint(m[5], six)
    owner = re.search(r"\bproc ([^,]*?):(\d+)", about)
    p.name, p.pid = (owner[1], owner[2]) if owner else ("", "")
    behalf = re.search(r"\beproc ([^,]*?):(\d+)", about)
    p.for_name = behalf[1] if behalf else ""
    p.way = "out" if re.search(r"\bout\b", about) else "in"
    size = re.search(r"length (\d+)", m[6]) or re.search(r"\((\d+)\)$", m[6])
    p.size, p.what = int(size[1]) if size else 0, m[6]
    p.proto = "TCP" if m[6].startswith("Flags") else "UDP" if p.dport else m[6].split(",")[0].split(" ")[0]
    packets.append(p)

# Now and then a packet has no owner written on it, such as the last ones of a closed connection. Its two ends tell.
ends = {}
for p in packets:
    if p.name and p.sport:
        ends[(p.proto, p.source, p.sport, p.target, p.dport, p.way)] = (p.name, p.pid)
# A complaint such as "udp port 51665 unreachable" answers a packet of some connection, and names this Mac's port in it.
by_port = {}
for p in packets:
    if p.name and p.sport:
        remote, local = (p.target, p.sport) if p.way == "out" else (p.source, p.dport)
        by_port[(p.proto, local, remote)] = (p.name, p.pid)
COMPLAINT = re.compile(r"^ICMP6?,? .*?(udp|tcp) port (\d+) unreachable")


def complained_about(p: Packet) -> tuple[str, str] | None:
    m = COMPLAINT.match(p.what)
    if not m:
        return None
    if p.way == "out":  # this Mac turned something down that came for its own port
        return by_port.get((m[1].upper(), int(m[2]), p.target))
    # the other side turned down what was sent to its port
    return next((ends[k] for k in ends if k[0] == m[1].upper() and k[3] == p.source and k[4] == int(m[2]) and k[5] == "out"), None)


borrowed = 0
for p in packets:
    if not p.name:
        known = ends.get((p.proto, p.source, p.sport, p.target, p.dport, p.way)) or ends.get((p.proto, p.target, p.dport, p.source, p.sport, "in" if p.way == "out" else "out")) or (complained_about(p) if p.proto.startswith("ICMP") else None)
        if known:
            p.name, p.pid = known
            borrowed += 1
        else:
            no_owner += 1

parts = [(float(t), name) for t, name in (line.split("\t", 1) for line in lines("parts"))]


def part(time: float) -> str:
    now = "before"
    for begins, name in parts:
        if time >= begins:
            now = name
    return now


def is_group(address: str) -> bool:
    try:
        return any(ipaddress.ip_address(address) in ipaddress.ip_network(g) for g in GROUPS.split() if ipaddress.ip_network(g).version == ipaddress.ip_address(address).version)
    except ValueError:
        return False


def place(address: str) -> str:
    if address in own:
        return "the test PC (this same Mac)"
    if is_group(address):
        return "the search on the local network"
    return address


def amount(n: int) -> str:
    return f"{n / 1e6:.1f} MB" if n >= 1e6 else f"{n / 1e3:.1f} kB" if n >= 1000 else f"{n} B"


# --- DuoLight's own traffic
problems, flows = [], {}
for p in packets:
    who = kind(p.name, p.pid) if p.name else ""
    behalf = p.for_name and kind(p.for_name, "") == "DuoLight"
    if who != "DuoLight" and not behalf:
        continue
    remote, port, local = (p.target, p.dport, p.sport) if p.way == "out" else (p.source, p.sport, p.dport)
    flow = flows.setdefault((place(remote), p.proto, port, p.name if who != "DuoLight" else "DuoLight"), dict(out=0, back=0, n=0, parts=[], addresses=set()))
    flow["out" if p.way == "out" else "back"] += p.size
    flow["n"] += 1
    flow["addresses"].add(remote)
    if part(p.time) not in flow["parts"]:
        flow["parts"].append(part(p.time))
    fine = remote in own and (port in PC_PORTS or p.proto.startswith("ICMP")) or port == 5353 and is_group(remote)
    if not fine:
        text = f"DuoLight{' (through ' + p.name + ')' if who != 'DuoLight' else ''} reached for {remote}, {p.proto} port {port}, during \"{part(p.time)}\""
        if text not in problems:
            problems.append(text)

# --- its open sockets, seen in another way
sockets = [line.split() for line in lines("sockets")]
for fields in sockets:
    ends_at = re.search(r"->\[?([^\]]*?)\]?:(\d+)$", fields[1]) if len(fields) > 1 else None
    if ends_at and not (ends_at[1] in own and int(ends_at[2]) in PC_PORTS):
        problems.append(f"A socket of DuoLight was open to {ends_at[1]}, port {ends_at[2]}")

# --- names it asked for. The Mac's name service writes down who asks; what they ask for only as a code.
asked = collections.Counter()
for line in lines("names"):
    if "DuoLight" in line and "START" in line:
        kind_of = re.search(r"(DNSService\w+|getaddrinfo\w*|mDNS_\w+)", line)
        asked[kind_of[1] if kind_of else line[-120:]] += 1
queries = collections.defaultdict(lambda: collections.Counter())
for p in packets:
    if p.dport in (53, 5353) and p.way == "out":
        for t, name in re.findall(r"\b([A-Z]{1,6})(?: \(Q[MU]\))?\? (\S+?)\.?(?= |,|$|\()", p.what):
            queries["the network's name server" if p.dport == 53 else "everyone on the local network"][(name.rstrip("."), t, p.for_name or p.name)] += 1

# --- which name belongs to an address, and who asked for it
questions, looked_up = {}, {}
for p in packets:
    if p.dport == 53 and (m := re.match(r"(\d+)\S* .*?\b(?:A|AAAA|HTTPS)\? (\S+?)\.? ", p.what)):
        questions[(m[1], p.sport)] = (m[2], p.for_name or p.name)
    elif p.sport == 53 and (m := re.match(r"(\d+)\S* ", p.what)) and (m[1], p.dport) in questions:
        for a in re.findall(r"\bA{1,4} ([0-9a-f.:]+)", p.what):
            looked_up[a] = questions[(m[1], p.dport)]

# --- the proof that the recorder records
# (Safari's networking asks for example.com's address, gets it, and then talks to that address.)
ids = {m[1] for p in packets if p.dport == 53 and (m := re.match(r"(\d+)\S* .*\? example\.com", p.what))}
pages = {a for p in packets if p.sport == 53 and (m := re.match(r"(\d+)\S* ", p.what)) and m[1] in ids for a in re.findall(r"\bA{1,4} ([0-9a-f.:]+)", p.what)}
proof = [p for p in packets if part(p.time) == "a web page in Safari" and p.name.startswith(("com.apple.WebKi", "MobileSafari")) and p.dport == 443 and p.way == "out" and p.target in pages]
if not proof:
    problems.append("The web page opened in the simulator's Safari isn't in the recording, so the recording can't be relied on.")
if not flows:
    problems.append("Nothing of DuoLight was recorded, so the recording can't be relied on.")
if not any(key[2] in (47998, 48000) for key in flows):
    problems.append("No game picture was recorded: the walk never got to a game.")
missed = [line for line in lines("missed") if line != "nothing"]
if walked != "0" or missed or not lines("missed"):
    problems.append("The walk didn't get everywhere: " + ("; ".join(missed) or f"it ended with {walked}"))
# How many packets the recorder missed, and when: it was asked every few seconds.
missed_in, last, at = collections.Counter(), 0, None
for line in lines("tcpdump.log"):
    if line.startswith("@ "):
        at = float(line[2:])
    elif m := re.match(r"(\d+) packets dropped by kernel", line):
        if int(m[1]) > last:
            missed_in[part(at) if at else "before"] += int(m[1]) - last
        last = int(m[1])
app_parts = [name for _, name in parts[1:] if name not in ("a web page in Safari", "end")]
missed_with_app = sum(n for name, n in missed_in.items() if name in app_parts)
if at is None:
    problems.append("The recorder didn't say whether it missed packets.")
elif missed_with_app:
    problems.append(f"The recorder missed {missed_with_app:,} packets while the app was open.")

# --- say it
USES = {47989: "asks what the PC is, and pairs", 47984: "the same after pairing, encrypted: games, start, stop", 48010: "agrees on picture and sound", 47998: "picture", 48000: "sound", 47999: "controller and control",
        48002: "microphone (unused)", 0: "\"nobody listens there any more\", when a game ends", 5353: "\"Is there a gaming PC here?\""}
minutes = (parts[-1][0] - parts[0][0]) / 60 if parts else 0
out = [f"## DuoLight on the simulated {device}: whom did it talk to?", "",
       "**Only the test PC and the search on the local network.**" if not problems else "**This recording doesn't pass:**\n\n" + "\n".join(f"- {p}" for p in problems), "",
       f"Everything the whole Mac sent and received was recorded for {minutes:.0f} minutes, {len(packets):,} packets, with the program each belongs to wherever the system says it. The test PC ran ordinary Sunshine. DuoLight's own:", "",
       "| With whom | For what | Port | Sent | Received | When |", "| --- | --- | --- | --- | --- | --- |"]
for (where, proto, port, via), f in sorted(flows.items(), key=lambda x: (x[0][0], x[0][2])):
    use = USES.get(port, "?") if where.startswith("the ") else "?"
    out.append(f"| {where}{'' if via == 'DuoLight' else ', through ' + via} | {use} | {proto} {port} | {amount(f['out'])} | {amount(f['back'])} | {', '.join(f['parts'])} |")
out += ["", f"Names it had looked up, by the Mac's own name service: {', '.join(f'{k} {n}×' for k, n in asked.items()) or 'none written down'}.", ""]
out += ["### Everyone else in the same recording, to tell them apart", "", "| Who | Programs | Where to | Sent | Received |", "| --- | --- | --- | --- | --- |"]
others = {}
for p in packets:
    who = kind(p.name, p.pid) if p.name else "no owner written on the packet"
    if who == "DuoLight":
        continue
    remote = p.target if p.way == "out" else p.source
    o = others.setdefault(who, dict(programs=collections.Counter(), places=collections.Counter(), out=0, back=0))
    o["programs"][p.name or "-"] += 1
    o["places"]["this Mac" if remote in own else "the local network" if is_group(remote) else remote] += 1
    o["out" if p.way == "out" else "back"] += p.size


def few(counter: collections.Counter, n: int) -> str:
    return ", ".join(k for k, _ in counter.most_common(n)) + (f" and {len(counter) - n} more" if len(counter) > n else "")


for who, o in sorted(others.items()):
    out.append(f"| {who} | {few(o['programs'], 8)} | {few(o['places'], 6)} | {amount(o['out'])} | {amount(o['back'])} |")
out += ["", f"The recorder works: the page opened in the simulator's Safari, example.com, is in it ({len(proof)} packets sent by {few(collections.Counter(p.name for p in proof), 3)} to port 443 of {few(collections.Counter(p.target for p in proof), 3)})." if proof else "",
        f"Packets the recorder missed while the app was open: {missed_with_app:,}{'' if last == missed_with_app else f'; at other times: {last - missed_with_app:,}'}. Packets without an owner written on them: {borrowed + no_owner}, of which {borrowed} belong to a connection whose owner is known."]
# Nothing stays unexplained: packets to or from elsewhere whose program isn't known, one line for each address
unknown = collections.defaultdict(lambda: dict(n=0, what=collections.Counter(), parts=[]))
for p in packets:
    remote = p.target if p.way == "out" else p.source
    if not p.name and remote not in own and not is_group(remote):
        u = unknown[remote]
        u["n"] += 1
        u["what"][re.sub(r", length \d+.*", "", p.what)[:70]] += 1
        if part(p.time) not in u["parts"]:
            u["parts"].append(part(p.time))
if unknown:
    out += ["", f"Packets from or to elsewhere whose program isn't written down and can't be worked out: {sum(u['n'] for u in unknown.values())}. The address itself tells more:", "",
            "| Address | Looked up as | By | Packets | What | When |", "| --- | --- | --- | --- | --- | --- |"]
    for address, u in sorted(unknown.items(), key=lambda x: -x[1]["n"]):
        name, by = looked_up.get(address, ("never looked up here", "-"))
        others_there = {q.name for q in packets if q.name and address in (q.source, q.target)}
        out.append(f"| {address} | {name} | {by} | {u['n']} | {u['what'].most_common(1)[0][0]} | {', '.join(u['parts'])}{'; also used by ' + ', '.join(sorted(others_there)) if others_there else ''} |")
else:
    out += ["", "Every packet from or to elsewhere belongs to a known program."]
text = "\n".join(out)
print(text)
(folder / "summary.md").write_text(text + "\n")
if os.environ.get("GITHUB_STEP_SUMMARY"):
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
        summary.write(text + "\n")

print("\n--- names asked for on the network, by whom")
for where, names in queries.items():
    for (name, t, by), n in names.most_common(60):
        print(f"{n:5}  {t:5} {name}  to {where}, by {by or '-'}")
print("\n--- DuoLight's sockets as lsof saw them")
for fields in sockets:
    print("  ", *fields)
print("\n--- packets without an owner, by address")
for (a, b, proto), n in collections.Counter((p.source if p.way == "in" else p.target, p.dport if p.way == "out" else p.sport, p.proto) for p in packets if not p.name).most_common(20):
    print(f"{n:6}  {a} {proto} {b}")
if strange:
    print("\n--- lines that are neither IPv4 nor IPv6")
    for text, n in strange.most_common(12):
        print(f"{n:6}  {text}")
sys.exit(1 if problems else 0)
