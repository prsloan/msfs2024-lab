#!/bin/sh
# One snapshot of where the game's memory is (B-16). Run it while in a flight: mem-breakdown.sh <label>
# Writes memb-<label>-footprint.txt (footprint by category) and memb-<label>-vmmap.txt (vmmap --summary, then the
# 40 largest regions). vmmap pauses the game for a few seconds.
S=$(cd "$(dirname "$0")" && pwd); lab=${1:-x}
P=$(pgrep -f 'S:\\steamapps\\common\\MSFS2024\\FlightSimulator2024.exe' | head -1)
[ -n "$P" ] || { echo "the game is not running"; exit 1; }
footprint -p "$P" > "$S/memb-$lab-footprint.txt" 2>&1
{ vmmap --summary "$P" 2>&1; echo; echo "== 40 largest regions (resident) =="; vmmap -interleaved "$P" 2>/dev/null |
  awk '$0 ~ /^[A-Za-z_].* [0-9a-f]+-[0-9a-f]+ / {print}' | sort -t'[' -k2 -rh 2>/dev/null | head -40; } > "$S/memb-$lab-vmmap.txt"
head -12 "$S/memb-$lab-footprint.txt"; grep -c . "$S/memb-$lab-vmmap.txt"
