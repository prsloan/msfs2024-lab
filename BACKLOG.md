# Backlog

From the review of 2026-12-04 ([brief](notes/status-2026-12-04.md)). Nothing here is started.
P1: do before more feature work. P2: real, schedule it. P3: tidy-up.
Kinds: bug, risk (could become a bug), design (questionable choice), process, perf, fidelity.

| # | P | Kind | Task | Done when |
|---|---|---|---|---|
| B-01 | P2 | perf | Measure `MVK_CONFIG_SHOULD_MAXIMIZE_CONCURRENT_COMPILATION=1`. Tried once on the 2026-12-03 flight (line saved as `notes/launch-options/msfs2024-launch-options-flying-2026-12-03.txt`): inconclusive, since loading was dominated by geometry-shader compiles that fail. Measure again after B-07. The run69 launch file is restored (done 2026-12-04) | Load time with and without the variable, after fast-fail is decided |
| B-02 | P1 | process | Write a release launch line and stack: no `MTL_HUD_ENABLED`, no counters, and say in README which stack is installed for flying | A `release` stack exists and README names it |
| B-03 | P1 | risk | `hb_remap_jit` (Wine 0008): after `munmap`, a foreign mapping can take the hole; the fallback then maps over it with MAP_FIXED. Make the fallback fail safely (no MAP_FIXED over a range we no longer own), or avoid the hole altogether | The fallback path cannot overwrite memory Wine did not map; a stress test with a thread that maps and unmaps in a loop shows no corruption |
| B-04 | P2 | design | Tail arrays declare one element and index past it. Evaluate SPIRV-Cross's runtime-sized descriptor array form for the tail instead | Either the tail is declared runtime-sized with the same reflection saving, or findings record why not and a check after each macOS update is listed |
| B-05 | P2 | risk | Compute barrier merge: add a debug check that a merged encoder never updates a fence slot it waits on; clear the pending destination mask when the source mask is empty | Check exists behind the stats switch; a flight with it on reports none |
| B-06 | P2 | bug? | XInput worker: a value set just before exit may never be sent. Test: quit the game while the controller rumbles | Motors stop on exit, or the exit path flushes the pending value |
| B-07 | P1 | perf | Decide `HB_VKD3D_GS_FASTFAIL=1`. Find the one geometry-shader pipeline that compiled in run 53 and what it draws; if it draws nothing useful, turn fast-fail on | Decision recorded with the evidence; load time measured with and without |
| B-08 | P2 | fidelity | Identify what the failing pipelines draw: the shared geometry shader (19,756 failures, line lists), and the 14 failures with fragment inputs `locn10..20` not written by the vertex shader | Each failing group has a named effect in findings and a decision: emulate, accept, or fix |
| B-09 | P3 | design | Remove dead and unproven switches from the build series: `HB_MVK_TS_ENCODER_END` (0026-0027), `HB_MVK_EARLY_COMMIT`, `HB_MVK_UNTRACKED`; keep the patches under an `archive/` folder | The series that builds `current` contains only code that is used or is a diagnostic |
| B-10 | P2 | process | Wine 0001 carries a `server/thread.c` change that was never built or installed. Either build and install the wineserver half, or drop it from the series and record why the client half is enough | Series and installed binaries describe the same code |
| B-11 | P3 | design | Shared memory (Wine 0005): a resource dies with the memory that exported it, and cannot cross processes. Document as a limit; revisit only if a second consumer appears | Limit stated in the patch description |
| B-12 | P3 | design | Replace the `static int = -1` environment readers with `call_once` / `pthread_once` | No unsynchronised lazy statics in our patches |
| B-13 | P2 | process | A repeatable benchmark: one saved flight (airport, aircraft, time, weather), a fixed leg, three runs, mean and spread from `hb-framestat` | A script and a table; README's "Measured" column says which entries are like-for-like |
| B-14 | P1 | bug | Port the three always-on MoltenVK fixes from Highball `6d12171` (`cache-drawid-present`): draw ID at its allocation's offset, present tells the swapchain before releasing the image, pipeline cache size computed for both call forms | Rebased onto our series; a resolution change and a fullscreen toggle in the game survive |
| B-15 | P1 | fidelity | Port `HB_MVK_LENIENT_INTERFACES` from the same commit, gated. Capture the 7-target pass first to learn what the R32Uint target holds | The 25 "float4 ... R32Uint" failures are gone with the switch; the pass looks right in a capture; the `hb5` cache key covers the switch |
| B-16 | P2 | perf | Memory: record what heap size and budget the game is told, and its footprint at Low, Medium and High. If it grows toward the Mac's memory, port `HB_MVK_DEVICE_MEMORY_PERCENT` (highball#398) and check `dxgi.maxVideoMemoryBudget` actually limits anything here | Numbers in findings; a cap in the stack if they call for one |
| B-17 | P3 | process | Review `tools/stack.sh` and the probes, which this review did not read | Reviewed, findings added here |
| B-18 | P2 | perf | Batch timestamp query copies in vkd3d-proton (about 45 a frame). First prove nothing on the GPU reads the results earlier in the same command buffer | Proof in findings; an A/B on the benchmark from B-13 |
| B-19 | P2 | perf | Try the game's own upscaling (FSR / render scale) against TAA at native resolution, at Medium and High | fps and a screenshot pair per setting |
| B-20 | P2 | perf | Port the direct-continue half of Highball 0052 to shorten the access-violation round trip for the game's writes to its own code (14,000-17,000 a second during activation, about 130 in flight: a load-time gain) | Time to the start screen measured before and after; the game sees the same exceptions |
| B-21 | P3 | perf | Socket polls (`AFD_POLL`) on the hot thread, from the run 64 counters | Measured cost; fix or close |
| B-22 | P3 | process | Before the repo goes anywhere public: remove home paths from the notes | No personal paths in tracked files |
