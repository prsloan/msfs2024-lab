#!/bin/bash
# vkd3d-proton v3.0.1 + Highball renderers-arm64 0001-0010 (+ dxil-spirv 0001) + our 0011, as commits.
set -e
S=/private/tmp/claude-501/-Users-philsloan-Workspace-MacGameFix/38c5c23c-ea45-4394-acac-517fc01d5949/scratchpad
W="$S/series"
B="/Users/philsloan/Library/Application Support/Claude/side-session-notes/local_4d8c6380-ea40-467c-b0c9-80a083c748bd/msfs2024-backup-fex-20261202"
H=~/Workspace/highball-engine/renderers-arm64
c() { git -c user.name="prsloan" -c user.email="prsloan@users.noreply.github.com" "$@"; }

[ -d "$W/vkd3d-proton" ] || git -C "$S/vk/src" worktree add -q --detach "$W/vkd3d-proton" 3b10bd7a
[ -d "$W/dxil-spirv" ] || git -C "$S/vk/src/subprojects/dxil-spirv" worktree add -q --detach "$W/dxil-spirv" 62dbb07f

cd "$W/dxil-spirv"
if [ "$(git rev-parse --short=8 HEAD)" = 62dbb07f ]; then c am -q "$H"/dxil-spirv/00*.patch; fi
git log --oneline -1
diff -rq --exclude=.git --exclude=third_party --exclude=subprojects "$W/dxil-spirv" "$S/vk/src/subprojects/dxil-spirv" | grep -v "^Only in $S" && echo "dxil-spirv DIFFERS" || echo "dxil-spirv == checkout"

cd "$W/vkd3d-proton"
if [ "$(git rev-parse --short=8 HEAD)" = 3b10bd7a ]; then c am -q "$H"/vkd3d-proton/00*.patch; fi
git log --oneline -1
# Highball state = the checkout's index (staged); compare without our unstaged state.c change
tmp=$(mktemp -d "$S/vkidx.XXXX")
git -C "$S/vk/src" checkout-index -a --prefix="$tmp/"
diff -rq --exclude=.git --exclude=subprojects "$W/vkd3d-proton" "$tmp" | grep -v "^Only in $tmp" && echo "vkd3d HB DIFFERS from index" || echo "vkd3d HB == checkout index"
# our 0011
if ! git log -1 --format=%s | grep -q "negative cache"; then
	git apply "$B/builds-vkd3d-negcache/0011-vkd3d-proton-gs-fastfail-and-variant-negative-cache.diff"
	c commit -qa -m "Pipeline variants: remember a failed variant (negative cache); HB_VKD3D_GS_FASTFAIL=1 skips geometry-shader pipelines that failed before" \
		-m "MSFS 2024: GS 973aeb89b6c11d0c fails ~828 times a session on Metal; the negative cache stops recompiling it. Fast-fail stays off (one GS pipeline did compile once, run 53)."
fi
git log --oneline -1
diff -rq --exclude=.git --exclude=subprojects "$W/vkd3d-proton" "$S/vk/src" | grep -v "^Only in $S/vk/src" && echo "vkd3d series DIFFERS from checkout" || echo "vkd3d series == checkout"
