#!/usr/bin/env python3
"""Follow the game's log through one launch and write what happened each second.

usage: load-timeline.py <label>          start before (or just after) pressing Play; stops when the game exits
       load-timeline.py --summary <label> [<label> ...]

Writes tools/probes/timeline-<label>.tsv: seconds since the log was started, faults a second on the locked path
(faultstat:), faults answered on the fast path (faultstat-fast:), fps (hb-framestat:), failed pipeline builds.
Needs HB_FAULTSTAT=1 and HB_MVK_BARRIERSTAT=1 in the launch line for the fault and fps columns.
"""
import os, re, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
LOG = os.path.expanduser("~/Library/Application Support/notproton/launchers/2537590/notproton-wine.log")
GAME = r"S:\\steamapps\\common\\MSFS2024\\FlightSimulator2024.exe"

def running():
    return subprocess.run(["pgrep", "-f", GAME], capture_output=True).stdout.strip() != b""

def follow(label):
    out = os.path.join(HERE, f"timeline-{label}.tsv")
    start_size = os.path.getsize(LOG) if os.path.exists(LOG) else 0
    was_running = running()
    print(f"waiting for a new launch (log {'in use' if was_running else 'idle'}) -> {out}", flush=True)
    # a launch truncates the log; if the game is already up, follow from here
    pos, t0 = (start_size, time.time()) if was_running else (None, None)
    while pos is None:
        time.sleep(0.5)
        size = os.path.getsize(LOG) if os.path.exists(LOG) else 0
        if size < start_size: pos = 0            # truncated by a new launch
        elif size > start_size: pos = start_size  # appended to
        if pos is not None: t0 = time.time() - 0.5
    seen_game = was_running
    buf = b""
    with open(out, "w") as o:
        o.write("sec\tfaults_locked\tfaults_fast\tfps\tpipeline_fail\n")
        gone = 0
        while True:
            time.sleep(1.0)
            size = os.path.getsize(LOG)
            if size < pos: pos = 0
            with open(LOG, "rb") as f:
                f.seek(pos); chunk = f.read(); pos = f.tell()
            lines = (buf + chunk).split(b"\n"); buf = lines.pop()
            locked = fast = fails = 0; fps = ""
            for l in lines:
                if l.startswith(b"faultstat: "):
                    m = re.match(rb"faultstat: \S+ \((\d+) in", l)
                    if m: locked += int(m.group(1))
                elif l.startswith(b"faultstat-fast: "):
                    m = re.match(rb"faultstat-fast: (\d+)", l)
                    if m: fast += int(m.group(1))
                elif l.startswith(b"hb-framestat: "):
                    m = re.search(rb"= ([\d.]+) fps", l)
                    if m: fps = m.group(1).decode()
                elif b"Render pipeline compile failed" in l:
                    fails += 1
            o.write(f"{time.time() - t0:.0f}\t{locked}\t{fast}\t{fps}\t{fails}\n"); o.flush()
            if running(): seen_game, gone = True, 0
            elif seen_game:
                gone += 1
                if gone >= 5: break
    print("game exited; timeline written", flush=True)
    summary([label])

def summary(labels):
    for label in labels:
        rows = [l.rstrip("\n").split("\t") for l in open(os.path.join(HERE, f"timeline-{label}.tsv"))][1:]
        if not rows: print(label, "empty"); continue
        sec = [int(r[0]) for r in rows]; flt = [int(r[1]) + int(r[2]) for r in rows]
        fps = [float(r[3]) if r[3] else None for r in rows]; fail = [int(r[4]) for r in rows]
        first_frame = next((s for s, f in zip(sec, fps) if f), None)
        busy = [s for s, f in zip(sec, flt) if f >= 5000]
        failsec = [s for s, f in zip(sec, fail) if f]
        print(f"{label}: {sec[-1]} s followed, {sum(flt)} faults ({sum(int(r[2]) for r in rows)} fast), {sum(fail)} failed pipelines")
        print(f"  first frame at {first_frame} s")
        if busy: print(f"  heavy faulting (>=5000/s): {busy[0]} s to {busy[-1]} s, {len(busy)} such seconds")
        if failsec: print(f"  failed pipeline builds: {failsec[0]} s to {failsec[-1]} s")

if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "--summary": summary(sys.argv[2:])
    elif len(sys.argv) == 2: follow(sys.argv[1])
    else: print(__doc__)
