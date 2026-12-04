#!/bin/bash
# Writes stacks/*.stack from the definitions below. Run after changing a definition; commit the output.
# A stack file lists every managed file (where it goes, and the bin/ file that goes there), then the launch line.
set -e
LAB="$(cd "$(dirname "$0")/.." && pwd)"
LO="$LAB/notes/launch-options"

common() {
	cat <<'EOF'
runner lib/wine/aarch64-windows/ntdll.dll       94da5219-ntdll.dll
runner lib/wine/aarch64-windows/xtajit64.dll    a6e116bc-xtajit64.dll
pfx    system32/xtajit64.dll                    a6e116bc-xtajit64.dll
runner lib/wine/aarch64-unix/libarm64ecfex.so   dd84f0c5-libarm64ecfex.so
runner lib/wine/aarch64-unix/win32u.so          923973cf-win32u.so
runner lib/wine/aarch64-unix/winemac.so         a48f197c-winemac.so
runner lib/wine/aarch64-windows/advapi32.dll    c3b2a458-advapi32.dll
pfx    system32/advapi32.dll                    c3b2a458-advapi32.dll
runner lib/wine/aarch64-windows/colorcnv.dll    fa942583-colorcnv.dll
pfx    system32/colorcnv.dll                    fa942583-colorcnv.dll
runner lib/wine/aarch64-windows/msvproc.dll     3ce1ee29-msvproc.dll
pfx    system32/msvproc.dll                     3ce1ee29-msvproc.dll
runner lib/wine/aarch64-windows/dxgi.dll        ba660deb-dxgi.dll
runner lib/wine/aarch64-windows/d3d11.dll       ed664a7c-d3d11.dll
runner lib/wine/aarch64-windows/d3d10core.dll   0bf40cc4-d3d10core.dll
EOF
}

write() { # name ntdll.so d3d12 d3d12core moltenvk launch-file summary
	local f="$LAB/stacks/$1.stack"
	{
		echo "# $1"
		printf '%s\n' "$7" | sed 's/^/# /'
		echo
		common
		echo "runner lib/wine/aarch64-unix/ntdll.so         $2-ntdll.so"
		echo "runner lib/wine/aarch64-windows/d3d12.dll     $3-d3d12.dll"
		echo "runner lib/wine/aarch64-windows/d3d12core.dll $4-d3d12core.dll"
		echo "runner lib/aarch64/libMoltenVK.dylib         $5-libMoltenVK.dylib"
		case "$5" in 0207b38c) fmt=hb3 ;; 6d053df0) fmt=hb4 ;; *) fmt=hb5 ;; esac
		echo "mvkcache $fmt"
		echo
		echo "launch $(cat "$LO/$6")"
	} > "$f"
	echo "wrote stacks/$1.stack"
}

write run49-msync 5df0476f 3c062a69 ef4fa1e1 0207b38c msfs2024-launch-options-perf.txt \
"First good baseline (2026-12-03). Debug registers on FEX (ntdll Highball 0027-0043 port + Highball FEX),
videos (0036, 0037), sign-in (0034), Highball renderers and MoltenVK, WINEMSYNC=1, logging off.
Measured: 59 fps at the 60 Hz VSync cap, GPU 14.6 ms (KMMH, Low preset, VSync on)."

write run51-mapjit 25bd4d61 3c062a69 ef4fa1e1 0207b38c msfs2024-launch-options-run51-mapjit.txt \
"run49 + MAP_JIT (Highball 0052 port, HB_FEX_MAPJIT=1): no W^X fault storm under FEX.
Measured: clean 765 s; 44.7 / 50.4 fps, GPU 16.4 / 19.5 ms in a heavier view (no like-for-like fps verdict)."

write run54-mvk-tail-v2 9e1b32ec 0b681129 b122bde0 dad143c3 msfs2024-launch-options-run53-mvk-tail.txt \
"run51 + MoltenVK argument-buffer tail arrays v2 (hb5, HB_MVK_AB_TAIL_ARRAY_LIMIT=65536): no Metal IAB
reflection stalls; vkd3d-proton negative cache for failing pipeline variants. ntdll.so carries HB_FAULTSTAT (off).
Measured: clean 671 s; 59.4 / 55.8 / 47.0 fps, GPU 16.1 / 16.6 / 15.3 ms (VSync and Dynamic Settings on)."

write run61-barrier-merge 9e1b32ec 0b681129 b122bde0 354323a3 msfs2024-launch-options-run59-barriermerge.txt \
"run54 + MoltenVK HB_MVK_SKIP_HOST_WALK=1 and HB_MVK_COMPUTE_BARRIER_MERGE=1 (and BARRIERSTAT=1 counters).
Measured: 57.3 fps, GPU 15.1 ms, interval 17.4 ms on KMMH downwind (VSync and Dynamic Settings off); clean 791 s.
Do not add HB_MVK_NO_GPU_TIMESTAMPS=1 to this build: it hangs (fixed in the current stack's MoltenVK)."

write current 9e1b32ec 0b681129 b122bde0 2ddbf4ca msfs2024-launch-options-run59-barriermerge.txt \
"run61 with the merge self-wait fix (MoltenVK 2ddbf4ca). Recommended.
Measured with HB_MVK_NO_GPU_TIMESTAMPS=1 (run 62b): clean 640 s, 46.9-63.8 fps (mean 54.5), GPU median 14.3 ms.
With this exact line (timestamps on), run 63: 67.0 / 63.0 / 61.0 fps, GPU 12.2-12.8 ms, interval 14.9-16.4 ms; clean 624 s."

write run64-ioctlstat fd22ecee 0b681129 b122bde0 2ddbf4ca msfs2024-launch-options-run64-ioctlstat.txt \
"current + ntdll.so with HB_IOCTLSTAT (Wine 0010, diagnostic): hb-ioctlstat: lines once a second in
notproton-wine.log, NtDeviceIoControlFile/NtFsControlFile calls per code, wineserver time, calling threads.
Built to find the 7% of the busiest game thread spent in server_ioctl_file (run 63)."
