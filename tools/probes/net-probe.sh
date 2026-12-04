#!/bin/sh
# net-probe.sh <label> [secs]: game network rate (nettop per-second deltas) + open connections. Local only.
S=/private/tmp/claude-501/-Users-philsloan-Workspace-MacGameFix/38c5c23c-ea45-4394-acac-517fc01d5949/scratchpad
pid=$(pgrep -f 'S:\\steamapps\\common\\MSFS2024\\FlightSimulator2024.exe' | head -1)
[ -n "$pid" ] || { echo "game not running"; exit 1; }
n=${2:-10}; out=$S/net-$1.txt
{ echo "pid $pid $(date)"; nettop -P -d -L $((n+1)) -s 1 -x -J bytes_in,bytes_out 2>&1 | grep "\.$pid,"
  echo "--- connections"; lsof -nP -a -p "$pid" -i 2>/dev/null | awk 'NR>1{print $8, $10}' | sort | uniq -c | sort -rn | head -30; } > "$out"
grep "\.$pid," "$out" | tail -n +2 | awk -F, '{i+=$2;o+=$3;c++; if($2>m)m=$2} END{if(c) printf "%d s: in avg %.0f KB/s (peak %.0f), out avg %.0f KB/s\n", c, i/c/1024, m/1024, o/c/1024; else print "no traffic rows"}'
echo "$out"
