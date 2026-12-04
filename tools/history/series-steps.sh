#!/bin/bash
# Commit the MoltenVK switch steps on top of the tail-array commit, one snapshot per build.
set -e
S=/private/tmp/claude-501/-Users-philsloan-Workspace-MacGameFix/38c5c23c-ea45-4394-acac-517fc01d5949/scratchpad
W="$S/series"
B="/Users/philsloan/Library/Application Support/Claude/side-session-notes/local_4d8c6380-ea40-467c-b0c9-80a083c748bd/msfs2024-backup-fex-20261202"
HB=3ec95f4cf98c8955c38bbb936f2d95e524878b62
cd "$W/MoltenVK"
test -z "$(git status --porcelain)" || { echo "worktree not clean"; exit 1; }
TAIL=$(git rev-parse HEAD)
git log -1 --format=%s

c() { git -c user.name="prsloan" -c user.email="prsloan@users.noreply.github.com" "$@"; }
step() {
	d="$B/$1"
	files=()
	while IFS= read -r f; do files+=("$f"); done < <(grep '^+++' "$d" | awk '{print $2}' | cut -d/ -f3-)
	git checkout -q "$TAIL" -- .
	git checkout -q "$HB" -- "${files[@]}"
	git apply -p2 "$d"
	c commit -qa -m "$2" -m "$3"
}

step builds-mvk-ts/moltenvk-0019-HB_MVK_NO_GPU_TIMESTAMPS-cumulative.diff \
	"HB_MVK_NO_GPU_TIMESTAMPS=1: report no counter sampling points, so timestamps are stamped on the CPU at command-buffer completion" \
	"Measured on MSFS 2024 (runs 56, 62b): no frame-rate change within noise. Off by default."
step builds-mvk-barrierstat/moltenvk-0018-0021-cumulative.diff \
	"HB_MVK_UNTRACKED=1 (heaps, buffers and textures untracked) and HB_MVK_BARRIERSTAT=1 (per-second pipeline-barrier counters on stderr)" \
	"Diagnostic and experimental switches; both off by default. UNTRACKED is untested in a game."
step builds-mvk-barriermerge/moltenvk-0018-0023-cumulative.diff \
	"HB_MVK_SKIP_HOST_WALK=1 and HB_MVK_COMPUTE_BARRIER_MERGE=1" \
	"SKIP_HOST_WALK: on unified memory, a host memory barrier no longer walks every device resource under the device lock. COMPUTE_BARRIER_MERGE: a pipeline barrier between dispatches on a serial compute encoder keeps the encoder open; the encoder waits on the other source stages' fences and the barrier is recorded when the encoder ends. MSFS 2024 run 59: ~4.4k compute-encoder splits a second removed."
step builds-mvk-earlycommit/moltenvk-0018-0024-cumulative.diff \
	"HB_MVK_EARLY_COMMIT=N: commit the Metal command buffer every N Vulkan command buffers of a submission without wait semaphores" \
	"MSFS 2024 runs 60/61: no clear gain; off by default."
step builds-mvk-mergefix/moltenvk-0018-0025-cumulative.diff \
	"COMPUTE_BARRIER_MERGE: mark each waited fence stage dirty so the merged encoder never waits on a slot it later updates itself" \
	"MSFS 2024 run 62 hung on a black screen with HB_MVK_NO_GPU_TIMESTAMPS=1: the emulated query copy reused the merged compute encoder and updated the Copy fence slot it was waiting on. Run 62b with this fix: clean."

git log --oneline | head -7
if diff -rq --exclude=.git --exclude=External --exclude=Package --exclude=build --exclude=include --exclude=Demos \
	--exclude=SPIRV-Cross --exclude=SPIRV-Tools --exclude=Tools "$W/MoltenVK" "$S/mvk/MoltenVK" 2>&1 | grep -v "^Only in $S/mvk/"; then
	echo "DIFFERS from mvk/MoltenVK"
else
	echo "MoltenVK series == mvk/MoltenVK"
fi
