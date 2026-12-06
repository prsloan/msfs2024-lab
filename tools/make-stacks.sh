#!/bin/bash
# Writes stacks/*.stack from the definitions below. Run after changing a definition; commit the output.
# A stack file lists every managed file (where it goes, and the bin/ file that goes there), then the launch line.
set -e
LAB="$(cd "$(dirname "$0")/.." && pwd)"
LO="$LAB/notes/launch-options"

common() { # [xtajit64 hash, default a6e116bc]
	local xta="${1:-a6e116bc}"
	cat <<EOF
runner lib/wine/aarch64-windows/ntdll.dll       94da5219-ntdll.dll
runner lib/wine/aarch64-windows/xtajit64.dll    ${xta}-xtajit64.dll
pfx    system32/xtajit64.dll                    ${xta}-xtajit64.dll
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

write() { # name ntdll.so d3d12 d3d12core moltenvk launch-file summary [xinput set, default stock] [xtajit64, default a6e116bc]
	local f="$LAB/stacks/$1.stack"
	{
		echo "# $1"
		printf '%s\n' "$7" | sed 's/^/# /'
		echo
		common "${9:-a6e116bc}"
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

write current de7bb972 0b681129 756ec888 e09c9152 msfs2024-launch-options-current-2026-12-05.txt \
"Recommended diagnostic stack, updated 2026-12-05 (Runs 88-96): adds HB_MVK_NO_GPU_TIMESTAMPS=1 (0020) + MoltenVK
e09c9152 (0037: direct CPU memcpy in encodeDirectCopyResults on unified memory, zero blit encoder breaks), FEX
xtajit64.dll 4c9bf4ce (1-insn ExitFunctionEC keep-AFP patch: skips serializing msr fpcr on ARM64EC exit/re-entry while
keeping full hardware FEAT_AFP in JIT), and Wine ntdll.so de7bb972 (0014: HB_LOCAL_TIMER=1 keeps ~285/s private waitable
timers process-local off wineserver, with CrossOver 41303's NtSetTimer expire clamp). Cuts diff_cb CPU gaps 45% vs
Run 87 (23.0 -> 8.4-12.7 ms/fr), hits 30-33 fps med / 36-42 p90 airborne on High NYC at 19-20 GB footprint. Keeps
MTL_HUD_ENABLED and once-a-second counters; use release for flying." async 4c9bf4ce

write release de7bb972 0b681129 756ec888 e09c9152 msfs2024-launch-options-release.txt \
"Clean daily-driving stack (B-02), updated 2026-12-05 (Run 96): identical binaries (xtajit64 4c9bf4ce, ntdll.so de7bb972,
MoltenVK e09c9152) and performance/memory switches (UNTRACKED + SKIP_BDA_USE_RES + ASYNC_DEFER_RELEASE + TRIM_BUFPOOL +
NO_GPU_TIMESTAMPS + LOCAL_TIMER) to current, with MTL_HUD_ENABLED, HB_MVK_BARRIERSTAT, and HB_FAULTSTAT turned off." async 4c9bf4ce

write current-2026-12-04 ea5cb303 0b681129 b122bde0 f884df7b msfs2024-launch-options-current-2026-12-04.txt \
"Recommended until 2026-12-05: run74-gs-fastfail with MVK_CONFIG_LOG_LEVEL back at 1. On top of current-2026-12-03:
the fault fast path (Wine 0012, HB_FAULT_FASTPATH=1), the MAP_JIT fallback fix (Wine 0013), MoltenVK 0025 and
0028-0030 (hb-framestat, three Highball fixes, HB_MVK_LENIENT_INTERFACES=1), and HB_VKD3D_GS_FASTFAIL=1. Run 74:
no failed pipeline builds, 38.5 fps on an A320 climb out of LAX at FSR Balanced." async

write current-2026-12-03 9e1b32ec 0b681129 b122bde0 2ddbf4ca msfs2024-launch-options-run59-barriermerge.txt \
"run63-mergefix + XInput rumble from a worker thread (Wine 0011; HB_XINPUT_SYNC=1 turns it off). current until 2026-12-04 (stacks named \"current + ...\" below mean this one).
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

write run73-mvk-fixes cd7ae8c8 0b681129 b122bde0 f884df7b msfs2024-launch-options-run73-mvk-fixes.txt \
"run71-fault-fastpath + MoltenVK f884df7b (0028-0030): the HB_MVK_TS_ENCODER_END code removed, and three fixes from
Highball 6d12171: the draw ID written at its allocation's offset, present tells the swapchain before releasing the
image, the pipeline cache size computed for both call forms. The build also has HB_MVK_LENIENT_INTERFACES, off on
this line, so the existing pipeline cache file is used." async

write run73-mvk-lenient cd7ae8c8 0b681129 b122bde0 f884df7b msfs2024-launch-options-run73-mvk-lenient.txt \
"run73-mvk-fixes with HB_MVK_LENIENT_INTERFACES=1: a color attachment whose integer or float kind differs from the
fragment output takes a format of the output's kind (the 25 'float4 ... R32Uint' failures), and vertex attributes the
pipeline does not describe get a placeholder. The variable changes the pipeline cache's name, so the first launch with
it converts every shader again; the cache without it is kept." async

write run74-gs-fastfail ea5cb303 0b681129 b122bde0 f884df7b msfs2024-launch-options-run74-gs-fastfail.txt \
"run73-mvk-lenient + ntdll.so ea5cb303 (Wine 0013: hb_remap_jit's fallback never maps over foreign memory, B-03) and
two changes to the line: HB_VKD3D_GS_FASTFAIL=1 (B-07: pipelines with a geometry shader fail before they are compiled;
the only ones that compiled in run 73 have no render target, so they draw nothing) and MVK_CONFIG_LOG_LEVEL=2 for this
run, so MoltenVK's warnings show each lenient-interfaces format replacement." async

write run79-memstat ea5cb303 0b681129 b122bde0 d44a5719 msfs2024-launch-options-run79-memstat.txt \
"current + MoltenVK d44a5719 (0031: hb-memstat: every 5 s, what backs each VkDeviceMemory in Metal). The line, as the user
set it: no DXVK_CONFIG (neither dxgi.maxVideoMemoryBudget nor dxgi.maxDeviceMemory), VKD3D_CONFIG adds
log_memory_budget, VKD3D_DEBUG=warn, HB_MVK_NO_LOSSLESS=0. To find where the 19 GB of unmapped graphics memory
comes from (B-16)." async

write run80-tile-memory ea5cb303 0b681129 756ec888 74cf5497 msfs2024-launch-options-run80-tile-memory.txt \
"run79-memstat + MoltenVK 74cf5497 (0032: a render pass without attachments keeps width x height x samples x layers within
2^28, was 2^34) + d3d12core 756ec888 (vkd3d-proton 0012: such a pass takes the bounding box of the D3D12 viewports as its
render area, not 16384x16384; also after vkd3d interrupts the pass). The driver kept 7.4 GB of tile buffers for each of
two render contexts for the 16384x16384x64 pass (footprint-flight.txt). Same line as run 79 (B-16)." async

write run84-mvk-cpu ea5cb303 0b681129 756ec888 b89d445b msfs2024-launch-options-run84-mvk-cpu.txt \
"current (with HB_MVK_UNTRACKED=1) + MoltenVK b89d445b (patches 0033-0034): HB_MVK_SKIP_BDA_USE_RES=1 skips redundant
per-encoder encodeGPUAddressableBuffers() when MTLResidencySet is active (~31-36% of MVKCommandEncoder::encode CPU),
and HB_MVK_ASYNC_DEFER_RELEASE=1 offloads expired deferred Metal [obj release] to a serial utility GCD queue (~10% of
vkd3d_queue / ~90% of vkQueuePresentKHR). Same db660224 hb5 pipeline cache UUID (zero shader recompile)." async

write run85-memhunt ea5cb303 0b681129 756ec888 0664a264 msfs2024-launch-options-run84-mvk-cpu.txt \
"run84-mvk-cpu + MoltenVK 0664a264 (0034 bumped to QOS_CLASS_USER_INITIATED to avoid E-core unfair-lock priority
inversion, plus 0035: under HB_MVK_BARRIERSTAT=1 tracks non-VkDeviceMemory Metal allocations—standalone textures,
depth-stencil heap fallbacks, descriptor pools, buffer pools, deferred-release queue—and logs hb-bigalloc >=32 MB
and hb-memjump >=256 MB jumps including render-pass descriptor details). Same launch line as run84-mvk-cpu." async

write run86-trim-bufpool ea5cb303 0b681129 756ec888 bac3faa7 msfs2024-launch-options-run86-trim-bufpool.txt \
"run85-memhunt + MoltenVK bac3faa7 (0036: HB_MVK_TRIM_BUFPOOL=1 shares the three MVKMTLBufferAllocators per VkDevice
instead of duplicating them per VkCommandPool, and evicts excess idle >=512 KiB temporary MTLBuffers out of
MTLResidencySet instead of pinning 3.6-11 GB of temp staging/tessellation buffers forever). Keeps 0035 memstat
counters on to verify bufPool drops from ~3.6 GB to <150 MB." async

write run92-keepafp ea5cb303 0b681129 756ec888 3aa93e03 msfs2024-launch-options-run92-keepafp.txt \
"run88 (HB_MVK_NO_GPU_TIMESTAMPS=1) + FEX xtajit64.dll 4c9bf4ce (1-insn ExitFunctionEC patch keeping FPCR.AH=1 across
ARM64EC exits so both ExitFunctionEC and FillSpecialRegs skip serializing msr fpcr while retaining full hardware
FEAT_AFP in JIT). Run 92 (JFK 22R->300): 33.41 fps trace (med 29.05 ms, p10 25.4 ms), GPU 71.3% (21.45 ms/fr),
diff_cb 8.39 ms/fr, airborne 31-33 med / 36-41 p90 / 44 peak, 19 GB footprint." async 4c9bf4ce

write run95-timers-clamped de7bb972 0b681129 756ec888 e09c9152 msfs2024-launch-options-current-2026-12-05.txt \
"run92-keepafp + MoltenVK e09c9152 (0037: direct CPU memcpy in encodeDirectCopyResults on unified memory) + Wine
ntdll.so de7bb972 (0014: HB_LOCAL_TIMER=1 process-local waitable timers + CrossOver 41303 NtSetTimer expire clamp).
Run 95: wine_threadpool_timerqueue 0.0% busy (down from 12.3%/289 wineserver), ~285 timers/s offloaded (promote=0),
airborne 31-33 med / 36-42 p90 / 45.9 max, 19 GB footprint. Run 96 (release): diff_cb 12.67 ms/fr (-45% vs Run 87)." async 4c9bf4ce
