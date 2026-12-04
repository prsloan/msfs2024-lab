#!/usr/bin/env python3
"""Summarise a macOS `sample` file per thread: how busy each thread was, and in which module its time went.

usage: sample-threads.py <sample.txt> [top-threads] [vmmap.txt]

Busy = samples whose leaf frame is not a blocking wait. Modules come from the leaf frame's "(in <binary>)";
"<unknown binary>" frames are either Wine-loaded PE images (d3d12.dll, ntdll.dll, ...) or FEX-translated x86 code;
with a `vmmap -wide` snapshot of the same process they are told apart by address (file-backed region = that file,
anonymous executable region = JIT).
"""
import bisect
import os
import collections
import re
import sys

BLOCK = ("__psynch_cvwait", "__ulock_wait", "__ulock_wait2", "swtch_pri", "__workq_kernreturn", "__select",
         "mach_msg2_trap", "mach_msg_trap", "semaphore_timedwait_trap", "semaphore_wait_trap",
         "semaphore_wait_signal_trap", "__psynch_mutexwait", "poll", "kevent", "kevent_id", "kevent_qos",
         "__semwait_signal", "start_wqthread", "__sigsuspend", "read", "__wait4", "__recvfrom",
         "__recvmsg", "__sendmsg", "write", "__pselect", "__select_nocancel", "nanosleep", "__sleep")

GROUPS = [
    ("game (FEX JIT)", ("JIT", "<unknown binary>")),
    ("FEX", ("libarm64ecfex", "xtajit")),
    ("MoltenVK", ("libMoltenVK",)),
    ("vkd3d/dxvk", ("d3d12", "dxgi", "d3d11", "d3d10")),
    ("game image", ("FlightSimulator2024", ".exe")),
    ("Metal/AGX", ("AGX", "Metal", "IOGPU", "GPUCompiler", "MTL")),
    ("wine", (".so", ".dll", "wine")),
    ("libsystem", ("libsystem", "libdyld", "libc++", "libobjc", "dyld")),
    ("kernel", ("kernel",)),
]


def group_of(binary):
    for name, keys in GROUPS:
        if any(k in binary for k in keys):
            return name
    return "other: " + binary[:24]


def parse(path):
    lines = open(path, errors="replace").read().split("\n")
    rows = []  # (thread, depth, count, text)
    cur = None
    started = False
    for l in lines:
        if l.startswith("Call graph:"):
            started = True
            continue
        if not started:
            continue
        if l.startswith("Total number in stack") or l.startswith("Binary Images"):
            break
        m = re.match(r"^\s*(\d+)\s+(Thread_\d+.*)$", l)
        if m:
            cur = m.group(2).strip()
            rows.append((cur, None, int(m.group(1)), None))
            continue
        m = re.match(r"^([\s+!:|]*)(\d+)\s+(.*)$", l)
        if m and cur:
            rows.append((cur, len(m.group(1)), int(m.group(2)), m.group(3)))
    totals = collections.OrderedDict()
    leaves = collections.defaultdict(list)
    for i, (t, d, n, text) in enumerate(rows):
        if d is None:
            totals[t] = n
            continue
        nxt = rows[i + 1] if i + 1 < len(rows) else (None, None, None, None)
        if nxt[0] != t or nxt[1] is None or nxt[1] <= d:
            # leaf: own samples = n minus what children took (children are deeper rows; none here)
            leaves[t].append((n, text))
    return totals, leaves


REGIONS = []  # sorted (start, end, label)


def load_vmmap(path):
    for l in open(path, errors="replace"):
        m = re.search(r"\b([0-9a-f]{6,16})-([0-9a-f]{6,16})\s+\[[^\]]*\]\s+(\S{3})/(\S{3})\s+(.*)$", l)
        if not m:
            continue
        start, end, prot, rest = int(m.group(1), 16), int(m.group(2), 16), m.group(3), m.group(5)
        pm = re.search(r"(/\S.*?)\s*$", rest)
        if pm:
            label = os.path.basename(pm.group(1).strip())
        elif "x" in prot:
            label = "JIT"
        else:
            label = "anon"
        REGIONS.append((start, end, label))
    REGIONS.sort()


def region_of(addr):
    i = bisect.bisect_right(REGIONS, (addr, float("inf"), "")) - 1
    if i >= 0 and REGIONS[i][0] <= addr < REGIONS[i][1]:
        return REGIONS[i][2]
    return None


def leaf_info(text):
    sym = text.split("  (in ")[0].strip()
    m = re.search(r"\(in ([^)]+)\)", text)
    binary = m.group(1) if m else "?"
    if binary == "<unknown binary>" and REGIONS:
        a = re.search(r"\[0x([0-9a-f]+)\]", text)
        r = region_of(int(a.group(1), 16)) if a else None
        binary = r or "<unknown binary>"
    return sym, binary


def main():
    path = sys.argv[1]
    top_n = int(sys.argv[2]) if len(sys.argv) > 2 else 8
    if len(sys.argv) > 3:
        load_vmmap(sys.argv[3])
    totals, leaves = parse(path)
    out = []
    all_groups = collections.Counter()
    for t, tot in totals.items():
        busy = 0
        groups = collections.Counter()
        syms = collections.Counter()
        waits = collections.Counter()
        for n, text in leaves[t]:
            sym, binary = leaf_info(text)
            if sym.startswith(BLOCK):
                waits[sym[:30]] += n
                continue
            busy += n
            groups[group_of(binary)] += n
            syms[(sym[:50], binary[:22])] += n
        all_groups.update(groups)
        out.append((busy, tot, t, groups, syms, waits))
    out.sort(key=lambda r: -r[0])
    print(f"{'busy':>6} {'of':>6}  thread")
    for busy, tot, t, groups, syms, waits in out[:top_n]:
        pct = 100.0 * busy / tot if tot else 0
        print(f"{busy:6d} {tot:6d}  {pct:5.1f}%  {t[:90]}")
        g = ", ".join(f"{k} {100 * v / busy:.0f}%" for k, v in groups.most_common(5)) if busy else ""
        print(f"{'':16}modules: {g}")
        for (s, b), v in syms.most_common(4):
            print(f"{'':16}{v:6d}  {s}  ({b})")
        if waits:
            w = ", ".join(f"{k} {v}" for k, v in waits.most_common(2))
            print(f"{'':16}waits: {w}")
    tb = sum(all_groups.values()) or 1
    print()
    print("all busy samples by module: " + ", ".join(f"{k} {100 * v / tb:.0f}%" for k, v in all_groups.most_common(9)))


if __name__ == "__main__":
    main()
