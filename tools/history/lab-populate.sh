#!/bin/bash
# Populate ~/Workspace/msfs2024-lab: binaries by checksum, patch series, notes and tools.
set -e
LAB=~/Workspace/msfs2024-lab
S=/private/tmp/claude-501/-Users-philsloan-Workspace-MacGameFix/38c5c23c-ea45-4394-acac-517fc01d5949/scratchpad
N="/Users/philsloan/Library/Application Support/Claude/side-session-notes/local_4d8c6380-ea40-467c-b0c9-80a083c748bd"
B="$N/msfs2024-backup-fex-20261202"
LR="$HOME/Library/Application Support/notproton/launchers/2537590"
RUN="$LR/runner"

mkdir -p "$LAB"/{bin,patches,stacks,tools/probes,notes/launch-options}

# --- binaries, named <sha1 first 8>-<file name>
addbin() { # src
	local src="$1" name sha
	name=$(basename "$src")
	sha=$(shasum "$src" | cut -c1-8)
	if [ ! -e "$LAB/bin/$sha-$name" ]; then cp "$src" "$LAB/bin/$sha-$name"; fi
	echo "$sha-$name"
}
for f in \
	"$LR/pre-mvk-tail/libMoltenVK.dylib" \
	"$B/builds-mvk-tail/v1-hb4/libMoltenVK.dylib" \
	"$B/builds-mvk-tail/libMoltenVK.dylib" \
	"$B/builds-mvk-ts/libMoltenVK.dylib" \
	"$B/builds-mvk-barrierstat/libMoltenVK.dylib" \
	"$B/builds-mvk-barriermerge/libMoltenVK.dylib" \
	"$B/builds-mvk-earlycommit/libMoltenVK.dylib" \
	"$B/builds-mvk-mergefix/libMoltenVK.dylib" \
	"$B/builds-43/ntdll.dll" \
	"$B/builds-43/ntdll.so" \
	"$B/builds-52/ntdll.so" \
	"$B/builds-53/ntdll.so" \
	"$S/eng/out-64/ntdll.so" \
	"$B/highball-fex/xtajit64.dll" \
	"$B/highball-fex/libarm64ecfex.so" \
	"$B/builds-45/win32u.so" \
	"$B/builds-45/winemac.so" \
	"$B/builds-46/advapi32.dll" \
	"$B/builds-46/colorcnv.dll" \
	"$B/builds-46/msvproc.dll" \
	"$LR/pre-negcache/d3d12.dll" \
	"$LR/pre-negcache/d3d12core.dll" \
	"$B/builds-vkd3d-negcache/d3d12.dll" \
	"$B/builds-vkd3d-negcache/d3d12core.dll" \
	"$RUN/lib/wine/aarch64-windows/dxgi.dll" \
	"$RUN/lib/wine/aarch64-windows/d3d11.dll" \
	"$RUN/lib/wine/aarch64-windows/d3d10core.dll" \
	; do addbin "$f" >/dev/null; done
(cd "$LAB/bin" && shasum -a 256 * > ../bin.sha256)
# unstripped builds, for symbolizing samples (named by the sha of the installed, stripped file)
mkdir -p "$LAB/symbols"
cp "$S/eng/out-64/ntdll.so.unstripped" "$LAB/symbols/$(shasum "$S/eng/out-64/ntdll.so" | cut -c1-8)-ntdll.so"

# --- patch series
rm -rf "$LAB/patches"; mkdir -p "$LAB/patches"
fp() { # repo range outdir [start-number]
	mkdir -p "$3"
	git -C "$1" format-patch -q --no-signature --zero-commit --start-number "${4:-1}" -o "$3" "$2"
}
fp "$S/series/wine" "HEAD~10..HEAD" "$LAB/patches/wine-27.0.0.41303-arm64"
fp "$S/series/MoltenVK" "3ec95f4cf98c8955c38bbb936f2d95e524878b62..HEAD" "$LAB/patches/moltenvk" 18
fp "$S/series/SPIRV-Cross" "HEAD~2..HEAD" "$LAB/patches/spirv-cross" 5
fp "$S/series/vkd3d-proton" "HEAD~1..HEAD" "$LAB/patches/vkd3d-proton" 11

# --- notes and launch lines

# --- probes and trace tools
for f in flight-probe.sh gpu-trace.sh net-probe.sh tools/xtrows.py tools/an55.py tools/an55b.py tools/an55c.py; do
	[ -f "$S/$f" ] && cp "$S/$f" "$LAB/tools/probes/"
done
ls "$LAB/tools/probes"
du -sh "$LAB/bin"; ls "$LAB/bin" | wc -l
find "$LAB/patches" -name "*.patch" | sort
