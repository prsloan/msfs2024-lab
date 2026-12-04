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

# XInput DLLs (Wine 0011 sends rumble from a worker thread): stock = NotProton's own, async = ours
xinput() { # stock|async
	local m h
	for m in xinput1_1 xinput1_2 xinput1_3 xinput1_4 xinputuap; do
		case "$1:$m" in
			stock:xinput1_1) h=096320a1 ;; stock:xinput1_2) h=1bcb4707 ;; stock:xinput1_3) h=b5c663b6 ;;
			stock:xinput1_4) h=6f6666d2 ;; stock:xinputuap) h=9fba1c0d ;;
			async:xinput1_1) h=869b483e ;; async:xinput1_2) h=e981095f ;; async:xinput1_3) h=ffc48c44 ;;
			async:xinput1_4) h=093c56db ;; async:xinputuap) h=57b5ba93 ;;
			*) echo "unknown xinput set $1" >&2; exit 1 ;;
		esac
		printf 'runner %-40s %s\n' "lib/wine/aarch64-windows/$m.dll" "$h-$m.dll"
		printf 'pfx    %-40s %s\n' "system32/$m.dll" "$h-$m.dll"
	done
}

write() { # name ntdll.so d3d12 d3d12core moltenvk launch-file summary [xinput set, default stock]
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
		xinput "${8:-stock}"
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

write run63-mergefix 9e1b32ec 0b681129 b122bde0 2ddbf4ca msfs2024-launch-options-run59-barriermerge.txt \
"run61 with the merge self-wait fix (MoltenVK 2ddbf4ca). Was current until 2026-12-03 19:20.
Measured with HB_MVK_NO_GPU_TIMESTAMPS=1 (run 62b): clean 640 s, 46.9-63.8 fps (mean 54.5), GPU median 14.3 ms.
With this exact line (timestamps on), run 63: 67.0 / 63.0 / 61.0 fps, GPU 12.2-12.8 ms, interval 14.9-16.4 ms; clean 624 s."

write current 9e1b32ec 0b681129 b122bde0 2ddbf4ca msfs2024-launch-options-run59-barriermerge.txt \
"run63-mergefix + XInput rumble from a worker thread (Wine 0011; HB_XINPUT_SYNC=1 turns it off). Recommended.
Measured as run65-xinput-async (the same files plus the HB_IOCTLSTAT counter): 75.1 fps, GPU 13.2 ms, interval 13.3 ms
at the KMMH runway 27 hold with the controller rumbling (run 64 there: 55.2 fps, interval 18.1 ms)." async

write run64-ioctlstat fd22ecee 0b681129 b122bde0 2ddbf4ca msfs2024-launch-options-run64-ioctlstat.txt \
"current + ntdll.so with HB_IOCTLSTAT (Wine 0010, diagnostic): hb-ioctlstat: lines once a second in
notproton-wine.log, NtDeviceIoControlFile/NtFsControlFile calls per code, wineserver time, calling threads.
Built to find the 7% of the busiest game thread spent in server_ioctl_file (run 63)."

write run65-xinput-async fd22ecee 0b681129 b122bde0 2ddbf4ca msfs2024-launch-options-run64-ioctlstat.txt \
"run64-ioctlstat + XInput rumble from a worker thread (Wine 0011; HB_XINPUT_SYNC=1 turns it off).
Run 64 had the frame-limiting game thread wait 62 ms a second on HID output reports to the Xbox controller.
Expect: no 000b0195 calls on the hot thread in hb-ioctlstat (they move to wine_xinput_output)." async

write run67-no-gpu-ts 9e1b32ec 0b681129 b122bde0 2ddbf4ca msfs2024-launch-options-run62-no-gpu-ts.txt \
"current (same files) with HB_MVK_NO_GPU_TIMESTAMPS=1: timestamps from the CPU at command-buffer completion instead of
one Metal counter-sample blit encoder per vkCmdWriteTimestamp. Run 66 (Medium): those blits and their query copies are
147 of 342 encoders a frame and border most of the GPU's idle gaps; the game's GPU timings from them are wrong anyway
(end < start, run 47)." async

write run68-framestat 9e1b32ec 0b681129 b122bde0 bd50a306 msfs2024-launch-options-run59-barriermerge.txt \
"current + MoltenVK bd50a306 (patch 0025): with HB_MVK_BARRIERSTAT=1 (in this line) an hb-framestat: line a second
in notproton-wine.log with presents, fps, longest frame and timestamp queries, for A/B over a whole leg." async

write run69-ts-encoder-end 9e1b32ec 0b681129 b122bde0 3f6702ec msfs2024-launch-options-run69-ts-encoder-end.txt \
"run68-framestat + MoltenVK 0026 with HB_MVK_TS_ENCODER_END=1: each vkCmdWriteTimestamp takes the end-of-encoder sample of
the encoder it follows (one device-wide counter ring) instead of its own sample blit encoder and stage-counters fence wait;
query copies resolve from the ring after that fence. Still GPU time, so faithful. hb-framestat counts encoder-end /
sample-blit / copy-ended-encoder timestamps. Without the variable the build behaves as run68's." async

write run70-ts-ring 9e1b32ec 0b681129 b122bde0 9c809379 msfs2024-launch-options-run69-ts-encoder-end.txt \
"run69-ts-encoder-end with the ring fix (MoltenVK 0027): the 4096-sample ring is made with the first timestamp pool,
before Metal's 32-buffer limit runs out; with no ring the mode is off. hb-tspool: lines show each pool's sample buffer
and how many are live." async

write run71-fault-base cd7ae8c8 0b681129 b122bde0 bd50a306 msfs2024-launch-options-run71-fault-base.txt \
"The baseline for run71-fault-fastpath's load-time comparison: the same files, and the same line without
HB_FAULT_FASTPATH, so the two runs differ by that variable only." async

write run71-fault-fastpath cd7ae8c8 0b681129 b122bde0 bd50a306 msfs2024-launch-options-run71-fault-fastpath.txt \
"run68-framestat + ntdll.so cd7ae8c8 (Wine 0012) with HB_FAULT_FASTPATH=1: a write fault on committed pages that are not
writable, copy-on-write, guard or write-watched is answered as an access violation without virtual_mutex. The game
writes into its own read-only code 14-17k times a second while activating packages and its loading threads queued on
that mutex in the signal handler (run 51 sample). HB_FAULTSTAT=1 adds faultstat-fast: lines. The ntdll.so also has
HB_IOCTLSTAT (off)." async
