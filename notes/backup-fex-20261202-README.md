# MSFS 2024 on FEX (ARM64EC): backup of the work as of 2026-12-02 ~22:30

The Rosetta attempt (runs 1-32, ../msfs2024-backup-20261202) ended on a fiber stack-limit problem, so the work
moved to CrossOver's FEX path (runs 34-39). This folder holds what lived in the session scratchpad
(/private/tmp/..., cleared on reboot). The story of each run is in ../msfs2024-findings.md, from
"Pivot to FEX" on; read "Run 39 and where it stops for the night" first.

> **2026-12-03:** superseded by the fresh start on NotProton 1.2.9; see the last section of ../msfs2024-findings.md.
> The runner copy described below is now at launchers/2537590/runner-run40-set-aside.

## Where it stands
- Renderer: Highball's vkd3d-proton + DXVK in the game's runner clone works (Created VkDevice, swapchain) with
  DXVK_RELAX_FEATURES=1 and VKD3D_DISABLE_EXTENSIONS=VK_KHR_maintenance7 (CrossOver winevulkan bug, see findings).
- The game's protection needs x86 debug registers (execute breakpoints); CrossOver's FEX has none, so the
  game dies with FiberError (int3 at exe+0x3e95f21). Highball's FEX (patch 0017) plus Highball Wine patches
  0027/0028/0029 (+0042/0043) ported into CrossOver 41303's ARM64 ntdll make hwbp/multibp probes pass.
- Runs 38/39 with that pair: NotProton's Steam bridge fails ("OpenFileMapping returned NULL (errno=2)" in
  steam.exe, SteamAPI_Init fails, exit 1). Cause not known yet.
- NEXT: run 40 = A/B. Installed now: my ntdll pair + CrossOver's original FEX (lib and prefix copy).
  Steam OK -> Highball's FEX breaks the bridge; Steam fails -> my ntdll does (bisect 0027/0028/0029/0042/0043).
  FiberError is expected later in run 40 (no debug registers without Highball's FEX).
- After that: port Highball Wine 0052 (HB_FEX_MAPJIT; avoids W^X "HACK: exec/write fault" spam), maybe the
  server/thread.c part of 0029 (patched in the tree, server NOT rebuilt or installed), then the main menu.

## Installed state (what is where, sha1 first 8)
Game runner clone: ~/Library/Application Support/notproton/launchers/2537590/runner/lib/wine
- aarch64-windows/ntdll.dll   283a2c1f  mine (builds/ntdll.dll)
- aarch64-unix/ntdll.so       73518dda  mine (builds/ntdll.so)
- aarch64-windows/xtajit64.dll, aarch64-unix/libarm64ecfex.so: CrossOver originals
- aarch64-windows/{d3d12,d3d12core,dxgi,d3d11,d3d10core}.dll: Highball's renderers
  (originals in launchers/2537590/wine-d3d-orig-aarch64-windows/); lib/aarch64 has Highball's libMoltenVK
Prefix: steamapps/compatdata/2537590/pfx/drive_c/windows/system32/xtajit64.dll b0dedf9b (CrossOver's, real copy)
Originals of everything swapped: launchers/2537590/fex-ntdll-orig/
  aarch64-windows/{ntdll.dll 453e83c2, xtajit64.dll}, aarch64-unix/{ntdll.so 91cf211e, libarm64ecfex.so},
  pfx-system32/xtajit64.dll b0dedf9b
The shared runner (runners/crossover-27.0.0.41303-fex) is untouched; NotProton re-clones the per-game runner
when the shared runner's stamp changes, which would wipe all of the above (re-install from this folder).

## How to switch
- Highball FEX on (debug registers): copy highball-fex/xtajit64.dll to BOTH runner aarch64-windows/ and the
  prefix's system32/, and highball-fex/libarm64ecfex.so to runner aarch64-unix/.
- Back to run 37's state (stock ntdll, CrossOver FEX): copy fex-ntdll-orig/aarch64-{windows,unix}/* and
  fex-ntdll-orig/pfx-system32/xtajit64.dll back.

## Launch options (Steam, as runs 39/40)
MTL_HUD_ENABLED=1 WINEDLLOVERRIDES="d3d12,d3d12core,dxgi,d3d11,d3d10core=n,b;gameoverlayrenderer64,gameoverlayrenderer=d" DXVK_RELAX_FEATURES=1 VKD3D_DISABLE_EXTENSIONS=VK_KHR_maintenance7 VKD3D_FEATURE_LEVEL=12_1 VKD3D_SHADER_MODEL=6_7 VKD3D_CONFIG=force_native_fp16,no_staggered_submit HB_MVK_TEXTURE_2D_AS_ARRAY=1 HB_MVK_NO_LOSSLESS=1 DXVK_CONFIG=dxgi.maxVideoMemoryBudget=18432 HB_FEX_SMC_SKIP_SAME=1 HB_FEX_SMC_RETIRE=1 HB_FEX_SMC_HOT_MAXINST=64 HB_FEX_VM_FASTPATH=1 HB_FEX_SMC_DEFER_CALLRET=1 FEX_DYNAMICL1CACHE=0 NOTPROTON_ENV_WINEDEBUG=err+all,+loaddll,+debugstr,fixme-virtual %command%
Logs: launchers/2537590/notproton-wine.log and steamapps/compatdata/2537590/notproton-run.log.

## Contents
- ntdll-arm64-highball-port.diff: Highball 0027, 0028, 0029, 0042, 0043 applied (in that order) to
  MacGameFix/engine/.build/tree-27.0.0.41303-ntdll-arm64 (a/ = that tree, b/ = patched). Touches
  dlls/ntdll/signal_arm64ec.c, unix/signal_arm64.c, unwind.h, server/thread.c.
- builds/: the installed ntdll.dll (llvm-strip) and ntdll.so (strip -x, rpath @loader_path/../../../lib/aarch64,
  ad-hoc signed).
- highball-patches/: Highball's original patches (FEX 0017; Wine 0027 0028 0029 0041 0042 0043 0048 0052).
- highball-fex/: Highball's FEX (FEX 2610 + patches 0001-0023) from engine arm64-wine-11.18-20261108T132317Z;
  CrossOver's is FEX-2604-1187-g750178b.
- highball-recipe/: Highball's MSFS 2024 recipe (msfs2024.json) and the app code that applies it.
- probes/: d3d12dev.c, vkprops.c (layered-API test), drread.c, stypes.inc, run.sh (runs an exe in a scratch prefix
  against a runner). hwbp/multibp sources are in ../msfs2024-backup-20261202/probe/. Build with
  ~/.local/cxge/toolchains/llvm-mingw/bin/x86_64-w64-mingw32-clang.

## Rebuilding if the scratchpad is gone
1. cp -c -R MacGameFix/engine/.build/tree-27.0.0.41303-ntdll-arm64 <new>; cd <new>; patch -p1 < ntdll-arm64-highball-port.diff
2. Configure as engine/build.sh's arm64 side does (--host=aarch64-apple-darwin --enable-archs=aarch64,arm64ec,
   -mmacosx-version-min=14.0, -Wl,-headerpad_max_install_names, the --without-* list, --without-unwind,
   ac_cv_func_pipe2=no), then make dlls/ntdll/all.
3. Strip and sign as in builds/ above.
Not kept (re-downloadable, already installed in the runner clone): Highball renderers, MoltenVK, the engine tarball.

## NotProton-side candidates (not done; for NotProton's author)
1. A FEX swap must also replace the prefix's real system32\xtajit64.dll.
2. Builtin-marked renderer DLLs only work from the runner's lib/wine/<arch>-windows: a per-game renderer variant.
3. CrossOver 41303 winevulkan LayeredApiVulkanProperties bug: patch (Highball Wine 0032) or default
   VKD3D_DISABLE_EXTENSIONS=VK_KHR_maintenance7 for vkd3d-proton.
4. (Maybe) the Steam bridge failure, depending on run 40.

Nothing is committed to MacGameFix or NotProton.
