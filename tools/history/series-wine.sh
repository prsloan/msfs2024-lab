#!/bin/bash
# The Wine changes as a commit series over the touched files only, from the .pre* snapshots in eng/tree-arm64.
set -e
S=/private/tmp/claude-501/-Users-philsloan-Workspace-MacGameFix/38c5c23c-ea45-4394-acac-517fc01d5949/scratchpad
T="$S/eng/tree-arm64"
BASE=/Users/philsloan/Workspace/MacGameFix/engine/.build/tree-27.0.0.41303-ntdll-arm64
B="/Users/philsloan/Library/Application Support/Claude/side-session-notes/local_4d8c6380-ea40-467c-b0c9-80a083c748bd/msfs2024-backup-fex-20261202"
W="$S/series/wine"
c() { git -c user.name="prsloan" -c user.email="prsloan@users.noreply.github.com" "$@"; }
same() { cmp -s "$1" "$2" && echo "  same: ${1#$S/} = ${2#$S/}" || echo "  DIFFERENT: ${1#$S/} vs ${2#$S/}"; }

FILES="dlls/ntdll/signal_arm64ec.c dlls/ntdll/unix/signal_arm64.c dlls/ntdll/unwind.h server/thread.c
dlls/ntdll/unix/virtual.c dlls/ntdll/unix/process.c dlls/ntdll/unix/thread.c
dlls/win32u/vulkan.c dlls/winemac.drv/vulkan.c libs/ffmpeg/libswscale/arm64ec/yuv2rgb_neon.S dlls/advapi32/cred.c"

echo "checks on the snapshots:"
same "$T/dlls/ntdll/unix/virtual.c.pre0033" "$BASE/dlls/ntdll/unix/virtual.c"
same "$T/dlls/ntdll/unix/process.c.pre0039" "$BASE/dlls/ntdll/unix/process.c"
same "$T/dlls/ntdll/unix/thread.c.pre0052" "$BASE/dlls/ntdll/unix/thread.c"
same "$T/dlls/win32u/vulkan.c.pre0036" "$BASE/dlls/win32u/vulkan.c"
same "$T/dlls/winemac.drv/vulkan.c.pre0036" "$BASE/dlls/winemac.drv/vulkan.c"
same "$T/libs/ffmpeg/libswscale/arm64ec/yuv2rgb_neon.S.pre0037" "$BASE/libs/ffmpeg/libswscale/arm64ec/yuv2rgb_neon.S"
same "$T/dlls/advapi32/cred.c.pre0034" "$BASE/dlls/advapi32/cred.c"

rm -rf "$W"
mkdir -p "$W"
cd "$W"
git init -q
for f in $FILES; do mkdir -p "$(dirname "$f")"; cp "$BASE/$f" "$f"; done
c add -A
c commit -qm "Base: MacGameFix engine/.build/tree-27.0.0.41303-ntdll-arm64 (CrossOver 27.0.0.41303 sources), the files this series touches"

put() { cp "$1" "$2"; }

# 1. Highball 0027 0028 0029 0042 0043
put "$T/dlls/ntdll/signal_arm64ec.c.pre0041" dlls/ntdll/signal_arm64ec.c
for f in dlls/ntdll/unix/signal_arm64.c dlls/ntdll/unwind.h server/thread.c; do put "$T/$f" "$f"; done
# check against the saved port diff
tmp=$(mktemp -d "$S/portchk.XXXX")
for f in dlls/ntdll/signal_arm64ec.c dlls/ntdll/unix/signal_arm64.c dlls/ntdll/unwind.h server/thread.c; do mkdir -p "$tmp/$(dirname "$f")"; cp "$BASE/$f" "$tmp/$f"; done
(cd "$tmp" && patch -s -p1 < "$B/ntdll-arm64-highball-port.diff")
for f in dlls/ntdll/signal_arm64ec.c dlls/ntdll/unix/signal_arm64.c dlls/ntdll/unwind.h server/thread.c; do same "$tmp/$f" "$W/$f"; done
c commit -qam "ntdll arm64ec: x64 state, x64 information and debug registers through the emulator (Highball 0027 0028 0029 0042 0043, ported to CrossOver 41303)" \
	-m "Highball engine patches-arm64 0027 0028 0029 0042 0043, applied in that order to MacGameFix's arm64 ntdll tree. Gives the game's protection x86 debug registers (execute breakpoints) on FEX, together with Highball's FEX patch 0017. server/thread.c carries the server half of 0029; the wineserver was not rebuilt or installed."

# 2. 0033 free-area search
put "$T/dlls/ntdll/unix/virtual.c.pre0052" dlls/ntdll/unix/virtual.c
c commit -qam "ntdll: free-area search (Highball 0033, ported)"
# 3. 0039 VM counters
put "$T/dlls/ntdll/unix/process.c" dlls/ntdll/unix/process.c
c commit -qam "ntdll: VM counters (Highball 0039, ported)"
# 4. 0041 unhandled-exception x64 state
put "$T/dlls/ntdll/signal_arm64ec.c" dlls/ntdll/signal_arm64ec.c
c commit -qam "ntdll arm64ec: the x64 state on an unhandled exception (Highball 0041, ported)" -m "With commits 1-4 this is the ntdll of run 43 (ntdll-arm64-highball-port-43.diff)."
# check 1-4 against the saved run 43 diff
tmp2=$(mktemp -d "$S/portchk43.XXXX")
for f in dlls/ntdll/signal_arm64ec.c dlls/ntdll/unix/process.c dlls/ntdll/unix/signal_arm64.c dlls/ntdll/unix/virtual.c dlls/ntdll/unwind.h server/thread.c; do mkdir -p "$tmp2/$(dirname "$f")"; cp "$BASE/$f" "$tmp2/$f"; done
(cd "$tmp2" && patch -s -p1 < "$B/ntdll-arm64-highball-port-43.diff")
for f in dlls/ntdll/signal_arm64ec.c dlls/ntdll/unix/process.c dlls/ntdll/unix/virtual.c; do same "$tmp2/$f" "$W/$f"; done

# 5. 0036
put "$T/dlls/win32u/vulkan.c" dlls/win32u/vulkan.c
put "$T/dlls/winemac.drv/vulkan.c" dlls/winemac.drv/vulkan.c
c commit -qam "win32u, winemac: Vulkan shared memory through Metal objects (Highball 0036, ported)" -m "MSFS 2024 plays its start-screen and loading videos (run 45)."
# 6. 0037
put "$T/libs/ffmpeg/libswscale/arm64ec/yuv2rgb_neon.S" libs/ffmpeg/libswscale/arm64ec/yuv2rgb_neon.S
c commit -qam "ffmpeg arm64ec: yuv2rgb narrows the blue sums first (Highball 0037)" -m "Fixes the video colours (run 46); built into colorcnv.dll and msvproc.dll."
# 7. 0034
put "$T/dlls/advapi32/cred.c" dlls/advapi32/cred.c
c commit -qam "advapi32: CredEnumerate on an empty keychain is not an error (Highball 0034)" -m "Keeps the Xbox sign-in (run 46)."
# 8. 0052
put "$T/dlls/ntdll/unix/thread.c" dlls/ntdll/unix/thread.c
put "$T/dlls/ntdll/unix/virtual.c.pre-faultstat" dlls/ntdll/unix/virtual.c
c commit -qam "ntdll arm64 macOS: MAP_JIT and direct continue (Highball 0052, ported; HB_FEX_MAPJIT=1)" -m "Removes the W^X exec/write fault storm under FEX (run 51)."
# 9. faultstat (diagnostic)
put "$T/dlls/ntdll/unix/virtual.c" dlls/ntdll/unix/virtual.c
c commit -qam "ntdll: HB_FAULTSTAT=1 counts and logs page faults by kind (diagnostic)" -m "Built into ntdll.so 9e1b32ec (runs 52 on). Off unless HB_FAULTSTAT is set; meant to be dropped for a release build."

echo "final tree vs eng/tree-arm64:"
for f in $FILES; do same "$W/$f" "$T/$f"; done
git log --oneline
