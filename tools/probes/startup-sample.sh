#!/bin/sh
# Wait for the game to start, then take a 10 s CPU sample at 90 s and at 160 s after it appeared
# (inside the start-up fault phase, runs 71: 17-240 s). usage: startup-sample.sh <label>
S=$(cd "$(dirname "$0")" && pwd); lab=${1:-x}
echo "waiting for the game"
while :; do P=$(pgrep -f 'S:\\steamapps\\common\\MSFS2024\\FlightSimulator2024.exe' | head -1); [ -n "$P" ] && break; sleep 1; done
t0=$(date +%s); echo "game pid $P at $(date +%T)"
for at in 90 160; do
	while [ $(( $(date +%s) - t0 )) -lt $at ]; do sleep 1; done
	kill -0 "$P" 2>/dev/null || { echo "game gone"; exit 1; }
	sample "$P" 10 -f "$S/sample-$lab-startup-$at.txt" >/dev/null 2>&1
	top -l 2 -s 2 -pid "$P" -stats pid,cpu,threads,csw 2>/dev/null | grep "^$P" | tail -1 | awk -v at=$at '{print "at " at " s: cpu " $2 "% threads " $3}'
done
echo "samples written"
