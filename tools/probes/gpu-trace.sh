#!/bin/sh
# Record a Metal System Trace of the running game: gpu-trace.sh <label> [seconds]
S=$(cd "$(dirname "$0")" && pwd)
pid=$(pgrep -f 'S:\\steamapps\\common\\MSFS2024\\FlightSimulator2024.exe' | head -1)
[ -z "$pid" ] && { echo "game not running"; exit 1; }
out="$S/trace-$1.trace"; rm -rf "$out"
echo "pid $pid -> $out"
xcrun xctrace record --template 'Metal System Trace' --attach "$pid" --time-limit "${2:-5}s" --output "$out" 2>&1 | tail -5
ls -d "$out" && du -sh "$out"
