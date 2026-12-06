# msfs2024-lab

Microsoft Flight Simulator 2024 (Steam 2537590) on Apple silicon under NotProton's CrossOver 27.0.0.41303 FEX
runner: the patches, the binaries built from them, and known-good **stacks** to install or roll back to.

This is a lab repo, kept apart from MacGameFix while the work is experimental. Everything here is meant to move into
MacGameFix later (see [Moving into MacGameFix](#moving-into-macgamefix)).

## Use

```bash
tools/stack.sh status                  # what is installed, and which stack it matches
tools/stack.sh install release -n      # dry run: what would change
tools/stack.sh install release         # install clean flying stack (game must be closed), prints Steam launch options
tools/stack.sh install current         # install diagnostic stack (same binaries + Metal HUD and 1 s counters)
tools/stack.sh install run54-mvk-tail-v2
tools/stack.sh stock                   # NotProton's own files back (the game cannot pass its protection on stock)
```

`install` changes only the files the stack lists, in NotProton's per-game runner clone
(`~/Library/Application Support/notproton/launchers/2537590/runner`) and the game prefix's `system32`. It:

- refuses while the game runs, and refuses any path that resolves outside the runner clone or the prefix, so it can
  never write into NotProton's shared runner;
- if NotProton has re-cloned the runner (its `lib/aarch64` is a link again), first gives the clone its own copy of
  `lib/aarch64`, as was done by hand for run 42;
- checks `bin/` against `bin.sha256`, verifies each file after copying, and saves any replaced file the lab and
  NotProton do not already have to `launchers/2537590/msfs2024-lab-saved/`;
- keeps APFS clones of the MoltenVK pipeline cache (`$(getconf DARWIN_USER_CACHE_DIR)highball/FlightSimulator2024.exe`)
  in `msfs2024-lab-saved/mvk-cache/`, and puts the right format back after a switch. Each MoltenVK build deletes cache
  files of other formats (hb3, hb4, hb5) at start-up; without this, going back to `current` after `run49-msync`
  would convert every shader again (minutes).

The launch options are part of a stack: paste the line `install` prints into Steam (Properties > Launch Options).

## Stacks

| Stack | What it adds | Measured |
|---|---|---|
| `run49-msync` | First good baseline: debug registers on FEX (ntdll Highball 0027–0043 port + Highball FEX), videos (0036, 0037), sign-in (0034), Highball renderers and MoltenVK, `WINEMSYNC=1`, logging off | 59 fps at the 60 Hz VSync cap, GPU 14.6 ms |
| `run51-mapjit` | + MAP_JIT (Highball 0052 port, `HB_FEX_MAPJIT=1`) | clean 765 s; heavier view, no like-for-like fps |
| `run54-mvk-tail-v2` | + MoltenVK argument-buffer tail arrays v2 (hb5); vkd3d-proton negative cache | 47–59 fps, GPU 15–17 ms (VSync on) |
| `run61-barrier-merge` | + MoltenVK `HB_MVK_SKIP_HOST_WALK`, `HB_MVK_COMPUTE_BARRIER_MERGE` | 57.3 fps, GPU 15.1 ms (VSync off) |
| `run63-mergefix` | + the merge self-wait fix (MoltenVK 2ddbf4ca); `current` until run 65 | run 63: 61–67 fps, GPU 12.2–12.8 ms |
| `run64-ioctlstat` | `current` + ntdll `HB_IOCTLSTAT` counter (diagnostic) | found 62 ms/s of XInput rumble writes on the hot thread |
| `run65-xinput-async` | `run64-ioctlstat` + XInput rumble from a worker thread (Wine 0011; `HB_XINPUT_SYNC=1` turns it off) | 75.1 fps, interval 13.3 ms at the KMMH hold (run 64: 55.2, 18.1) |
| `current-2026-12-03` | `run63-mergefix` + XInput rumble from a worker thread (run 65 without the counter). `current` until 2026-12-04; the "`current` +" rows below mean this one | as run 65 |
| `run67-no-gpu-ts` | `current` files, `HB_MVK_NO_GPU_TIMESTAMPS=1` (timestamps reach the game stale: not faithful) | mixed, see findings |
| `run68-framestat` | `current` + MoltenVK 0025: `hb-framestat:` fps line a second (with `HB_MVK_BARRIERSTAT=1`) | |
| `run69-ts-encoder-end` | `run68-framestat` + MoltenVK 0026, `HB_MVK_TS_ENCODER_END=1`. Ring was refused (Metal limits), so not a test | 43.1 fps vs run 68's 47.4 |
| `run70-ts-ring` | run69 + MoltenVK 0027: ring made early (4096 samples). Dead end: a sample on every encoder drains each boundary; one game pool falls back to CPU timestamps | ~37-40 fps vs run 68's ~59 at the same point; GPU busy 52% vs 69% |
| `run71-fault-fastpath` | `run68-framestat` + ntdll Wine 0012, `HB_FAULT_FASTPATH=1`: plain write faults on read-only pages answered without the memory lock. `run71-fault-base` is the same files without the variable | Heaviest flight-load burst 21 s at 42 fps vs 35 s at 6 fps; start-up unchanged (one pair of runs) |
| `run73-mvk-lenient` | `run71-fault-fastpath` + MoltenVK 0028-0030: three fixes from Highball `6d12171` and `HB_MVK_LENIENT_INTERFACES=1`. `run73-mvk-fixes` is the same files without the variable | 0 "float4 ... R32Uint" pipeline failures (25 before); resolution change and fullscreen toggle clean |
| `run74-gs-fastfail` | `run73-mvk-lenient` + ntdll Wine 0013 (the `MAP_JIT` fallback never maps over foreign memory), `HB_VKD3D_GS_FASTFAIL=1`, and `MVK_CONFIG_LOG_LEVEL=2` for that run | 0 failed pipeline builds (19,167 in run 73); 38.5 fps A320 climb out of LAX; footprint 31 GB, graphics 2.4 GB |
| `current-2026-12-04` | `run74-gs-fastfail` with `MVK_CONFIG_LOG_LEVEL=1`. `current` until 2026-12-05 | as run 74 |
| `run80-tile-memory` | `current-2026-12-04` + MoltenVK 0031–0032 (`hb-memstat` and `2^28` attachment-less pixel-layer cap) + vkd3d-proton 0012 (viewport bounding-box `renderArea`, including after pass suspension), `HB_MVK_NO_LOSSLESS=0`, no `dxgi` memory override | Run 80 (JFK night): footprint 15–16 GB (was 31–33), graphics 7.5 GB (was 22–23), 2-min 2 fps stall gone (slowest 30 s: 21 fps), 44–45 fps. Run 81 (JFK/Manhattan day fullscreen, A320): Medium 15–16 GB / 30–48 fps, High 17 GB / 26–36 fps, 0 errors, 0 swap growth |
| `run84-mvk-cpu` | `run80-tile-memory` + `HB_MVK_UNTRACKED=1` + MoltenVK 0033–0034 (`HB_MVK_SKIP_BDA_USE_RES=1`, `HB_MVK_ASYNC_DEFER_RELEASE=1`) | JFK/NYC High: trace 30.7 fps (+20% vs Run 82's 25.6), GPU busy 62.2%, `same_cb` stalls −96% (`11.7 → 0.46 ms/fr`), `vkd3d_queue` encode CPU −43% (`48% → 27%`) |
| `run86-trim-bufpool` | `run84-mvk-cpu` + MoltenVK 0034 P-core QoS (`QOS_CLASS_USER_INITIATED`) + 0035 (`hb-memstat` non-`VkDeviceMemory` breakdown) + 0036 (`HB_MVK_TRIM_BUFPOOL=1`) | `bufPool` dropped 22× (`3,586 → 160 MB`), `deferred-release` GCD samples 20× lower (`227 → 11`), High NYC footprint back to `18 GB` (`9.37 GB` graphics) |
| `run92-keepafp` | `run86` + `HB_MVK_NO_GPU_TIMESTAMPS=1` + FEX `xtajit64.dll` `4c9bf4ce` (1-insn `ExitFunctionEC` keep-AFP patch: skips serializing `msr fpcr` on exit/re-entry while keeping hardware `FEAT_AFP` in JIT) | JFK 22R→300 High: **33.41 fps** trace (`med 29.05 ms`, `p10 25.4 ms`), GPU `71.3%` (`21.45 ms/fr`), `diff_cb` `8.39 ms/fr`, airborne `31–33 med / 36–41 p90 / 44 peak`, `19 GB` |
| `run95-timers-clamped` | `run92-keepafp` + MoltenVK `e09c9152` (0037: direct CPU copy in `encodeDirectCopyResults` on unified memory) + Wine `ntdll.so` `de7bb972` (0014: `HB_LOCAL_TIMER=1` process-local private timers + CrossOver `41303` `NtSetTimer` clamp) | `~285` timers/s off `wineserver` (`promote=0`, `timerqueue` `0.0%` busy), airborne `31–33 med / 36–42 p90 / 45.9 max`, `19 GB` (`21.9 GB` peak); Run 96 release `diff_cb` `12.67 ms/fr` (−45% vs Run 87) |
| `current` | Promoted `run95-timers-clamped` (`xtajit64` `4c9bf4ce`, `ntdll.so` `de7bb972`, MoltenVK `e09c9152`); keeps Metal HUD and 1 s counters for A/B measurements. **Recommended for testing** | as runs 92–96 (High NYC `~30–33 med / 36–42 p90`, GPU `60–74%`, `19–20 GB` footprint) |
| `release` | Identical binaries and performance/memory switches to `current` (`xtajit64` `4c9bf4ce`, `ntdll.so` `de7bb972`, MoltenVK `e09c9152`), with `MTL_HUD_ENABLED`, `HB_MVK_BARRIERSTAT`, and `HB_FAULTSTAT` off (`B-02`). **Recommended for flying** | Run 96 clean release: `diff_cb` −45% vs Run 87 (`23.0 → 12.67 ms/fr`), GPU `67.6%`, `20 GB` |

Each `stacks/*.stack` lists every managed file with the `bin/` file that goes there, the MoltenVK cache format, and
the launch line. `tools/make-stacks.sh` writes them; edit the definitions there, not the outputs. Game settings for
the measurements (Low preset, 1512x982 windowed, TAA) are in `notes/findings.md`.

Each commit that changes what `current` installs gets a tag `current-YYYY-MM-DD[-n]`; older rollback points stay as
stack files, so `git log stacks/` is the history of what was installed when.

## Layout

```
bin/            built binaries, named <sha1 first 8>-<file>; bin.sha256 has their full SHA-256
symbols/        unstripped builds of stripped bin/ files, same name, for symbolizing samples (atos, nm)
stacks/         one file per rollback point
patches/        our source changes, as git format-patch series (see Sources for what they apply to)
  wine-27.0.0.41303-arm64/  0001-0014
  moltenvk/                 0018-0037, after Highball's 0001-0017
  spirv-cross/              0005-0006, after Highball's 0001-0004
  vkd3d-proton/             0011-0012, after Highball's 0001-0010
tools/stack.sh  status / install / stock
tools/patch-xtajit64-keepafp.py  reproducible 1-insn ExitFunctionEC keep-AFP patch (a6e116bc -> 4c9bf4ce)
tools/history/  the one-off scripts that built the patch series from the scratch trees (record only; paths are gone)
tools/tests/    stand-alone tests (mapjit-race.c)
tools/probes/   in-flight probes and Metal System Trace analysis (flight-probe.sh, gpu-trace.sh, load-timeline.py, an55*.py, ...)
notes/          findings log (runs 1-62), every launch line used, the 2026-12-02 backup README
```

## Sources

Each series applies on top of a base that is not copied here:

| Series | Base |
|---|---|
| `patches/wine-27.0.0.41303-arm64` | MacGameFix's arm64 engine tree `engine/.build/tree-27.0.0.41303-ntdll-arm64` (CrossOver 27.0.0.41303 sources with MacGameFix's arm64 patches) |
| `patches/moltenvk` | KhronosGroup/MoltenVK `db66022` (1.4.2) + Highball engine `moltenvk-arm64/moltenvk/0001-0017` (highball-engine `9f6791b`) |
| `patches/spirv-cross` | KhronosGroup/SPIRV-Cross `6c09849f` (MoltenVK 1.4.2's pin) + Highball `moltenvk-arm64/spirv-cross/0001-0004` |
| `patches/vkd3d-proton` | HansKristian-Work/vkd3d-proton `3b10bd7a` (v3.0.1) + Highball `renderers-arm64/vkd3d-proton/0001-0010`; dxil-spirv `62dbb07f` + Highball `renderers-arm64/dxil-spirv/0001` |

Not built here, taken as shipped: Highball's FEX (`xtajit64.dll` `a6e116bc`, patched to `4c9bf4ce` via
`tools/patch-xtajit64-keepafp.py` to keep `FPCR.AH=1` across ARM64EC exits, plus `libarm64ecfex.so`, FEX 2610 + Highball
FEX patches 0001-0023, needed for patch 0017's x86 debug registers) and Highball's DXVK (`dxgi`, `d3d11`, `d3d10core`).

`ntdll.dll` additionally carries NotProton's Steam-bridge detour, applied after the build with NotProton's own
`ntdll-patch` tool (resolve.py, build64.sh, apply.py). Without it Steam fails with "CreateSteamPipe failed"
(findings, "Why Steam broke in runs 38/39").

Every series was checked when it was made: applied to its base, it reproduces exactly the source tree that built
the binary in `bin/` (MoltenVK, SPIRV-Cross, dxil-spirv, vkd3d-proton). The Wine series ends at exactly the build
tree's files, and its commits 0001-0004 match the saved diffs of Highball's port and of run 43.

### Rebuilding

- MoltenVK: in a MoltenVK checkout with `fetchDependencies --macos` done, point `External/SPIRV-Cross` at the patched
  SPIRV-Cross, `git am` the Highball series then ours, and run
  `xcodebuild build -project MoltenVKPackaging.xcodeproj -scheme "MoltenVK Package (macOS only)" -destination "generic/platform=macOS" -configuration Release ARCHS=arm64 ONLY_ACTIVE_ARCH=NO -quiet`.
  Output: `Package/Release/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib`.
- Wine modules: configure as MacGameFix `engine/build.sh`'s arm64 side, `make dlls/ntdll/all` (and `dlls/win32u`,
  `dlls/winemac.drv`, `dlls/advapi32`, `dlls/colorcnv`, `dlls/msvproc`, `dlls/xinput1_*`, `dlls/xinputuap` in a build
  dir with Vulkan and FreeType, llvm-mingw on PATH); PE DLLs (ARM64X) through llvm-mingw's `llvm-strip --strip-debug`,
  `.so` files `strip -x` and signed ad hoc; then the bridge detour on `ntdll.dll`. Details: `notes/backup-fex-20261202-README.md` and findings,
  runs 43-46.
- vkd3d-proton: findings, "Run 52 (HB_FAULTSTAT) - what faults" (the negative-cache build).
  After `ninja -C build`: `x86_64-w64-mingw32-strip --strip-unneeded` on `build/libs/d3d12core/d3d12core.dll`, then write
  Wine's builtin marker into it ("Wine builtin DLL" and 16 zero bytes at file offset 0x40). The runner's
  `lib/wine/aarch64-windows` only loads DLLs that carry the marker; without it Wine uses its own stub and the game stops
  with "unimplemented function d3d12core.dll.D3D12GetInterface" (run 80, first two attempts).

## Not here

- Highball's own app code, its recipe and its original patch files: they live in the Highball repos, and the series
  here name the Highball patch each commit ports.
- Game files, the prefix, Steam data.
- The MoltenVK pipeline cache (226 MB, machine-specific).

## Licences

Each patch is under the licence of the component it changes: Wine and vkd3d-proton LGPL-2.1-or-later,
MoltenVK and SPIRV-Cross Apache-2.0, dxil-spirv MIT. The binaries in `bin/` are builds of those components and of
Highball's FEX (MIT) and DXVK (zlib); see highball-engine's NOTICE.md.

## Moving into MacGameFix

The layout follows MacGameFix's: `patches/wine-27.0.0.41303-arm64` maps onto `engine/patches/`, MoltenVK and
renderer series onto an engine module, and a stack onto a per-game fix with its launch options. Nothing here has
been proposed to MacGameFix or NotProton yet.
