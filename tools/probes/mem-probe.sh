#!/bin/sh
# Memory through one launch (B-16): every 30 s the game's footprint, its graphics memory (IOAccelerator, IOSurface
# and the 'Owned physical footprint (unmapped) (graphics)' line, which run 74's version missed), and the Mac's swap and
# free memory. usage: mem-probe.sh <label>   start before or after pressing Play; stops when the game exits.
# Writes mem-<label>.tsv next to this script. Columns in MB; free_pct is memory_pressure's system-wide figure.
S=$(cd "$(dirname "$0")" && pwd); out="$S/mem-${1:-x}.tsv"
echo "waiting for the game -> $out"
while :; do P=$(pgrep -f 'S:\\steamapps\\common\\MSFS2024\\FlightSimulator2024.exe' | head -1); [ -n "$P" ] && break; sleep 1; done
t0=$(date +%s)
printf 'sec\tfootprint\tgraphics\tswap_used\tfree_pct\n' > "$out"
mb() { awk '{v=$1; u=$2; if(u=="GB")v*=1024; else if(u=="KB")v/=1024; else if(u=="B")v/=1048576; printf "%.0f", v}'; }
while kill -0 "$P" 2>/dev/null; do
	f=$(footprint -p "$P" 2>/dev/null)
	tot=$(echo "$f" | sed -n 's/.*Footprint: \([0-9.]* [KMG]*B\).*/\1/p' | head -1 | mb)
	gfx=$(echo "$f" | awk '/IOAccelerator|IOSurface|\(graphics\)/ && !seen[$0]++ {v=$1; if($2=="GB")v*=1024; else if($2=="KB")v/=1024; else if($2=="B")v/=1048576; s+=v} END{printf "%.0f", s}')
	swap=$(sysctl -n vm.swapusage | sed -n 's/.*used = \([0-9.]*\)M.*/\1/p')
	free=$(memory_pressure 2>/dev/null | sed -n 's/.*free percentage: \([0-9]*\)%.*/\1/p')
	printf '%d\t%s\t%s\t%s\t%s\n' $(( $(date +%s) - t0 )) "${tot:-}" "${gfx:-}" "${swap:-}" "${free:-}" >> "$out"
	sleep 30
done
echo "game exited; $(($(wc -l < "$out") - 1)) rows"
