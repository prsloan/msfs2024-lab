#!/bin/sh
# usage: cpu-probe.sh <label> [seconds]   -- per-thread CPU of the running game: where each busy thread's time goes
# Writes sample-<label>.txt and vmmap-<label>.txt next to this script's output dir (default: $PROBE_OUT or /tmp).
lab=${1:-x}; secs=${2:-10}; here=$(cd "$(dirname "$0")" && pwd); out=${PROBE_OUT:-/tmp}
P=$(pgrep -f '^[S]:[\\]steamapps[\\]common[\\]MSFS2024[\\]FlightSimulator2024[.]exe' | head -1)
[ -n "$P" ] || { echo "game not running"; exit 1; }
echo "pid $P  $(date +%T)  ${secs}s"
top -l 2 -s 3 -pid $P -stats pid,cpu,threads 2>/dev/null | grep "^$P" | tail -1 | awk '{printf "process cpu (3 s): %s%%  threads %s\n",$2,$3}'
W=$(pgrep -x wineserver | head -1); [ -n "$W" ] && top -l 2 -s 2 -pid $W -stats pid,cpu 2>/dev/null | grep "^$W" | tail -1 | awk '{printf "wineserver cpu: %s%%\n",$2}'
vmmap -wide $P > "$out/vmmap-$lab.txt" 2>/dev/null
sample $P $secs -f "$out/sample-$lab.txt" >/dev/null 2>&1
python3 -I "$here/sample-threads.py" "$out/sample-$lab.txt" 10 "$out/vmmap-$lab.txt"
