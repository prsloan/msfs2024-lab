#!/bin/bash
# Put dlls/xinput1_3/main.c into the Wine series' base commit, replay 0001-0010, and add 0011 (XInput rumble off the caller's thread).
set -e
S=/private/tmp/claude-501/-Users-philsloan-Workspace-MacGameFix/38c5c23c-ea45-4394-acac-517fc01d5949/scratchpad
T="$S/eng/tree-arm64"
BASE=/Users/philsloan/Workspace/MacGameFix/engine/.build/tree-27.0.0.41303-ntdll-arm64
W="$S/series/wine"
c() { git -c user.name="prsloan" -c user.email="prsloan@users.noreply.github.com" "$@"; }
cd "$W"
[ "$(git branch --show-current)" = master ] || { echo "not on master; stop"; exit 1; }
F=dlls/xinput1_3/main.c
cmp -s "$T/$F.pre-xinputasync" "$BASE/$F" || { echo "main.c had changes before; stop"; exit 1; }
n=$(git rev-list --count HEAD); base=$(git rev-list --max-parents=0 HEAD)
if git cat-file -e "$base:$F" 2>/dev/null; then echo "base already has $F"; else
	old_head=$(git rev-parse HEAD)
	git checkout -q --detach "$base"
	mkdir -p "$(dirname "$F")"; cp "$BASE/$F" "$F"; git add "$F"
	c commit -q --amend --no-edit
	c cherry-pick "$base..$old_head" >/dev/null
	git branch -f master HEAD
	git checkout -q master
fi
[ "$(git rev-list --count HEAD)" = "$n" ] || { echo "commit count changed; stop"; exit 1; }
cp "$T/$F" "$F"
c commit -qam "xinput: send vibration from a worker thread; XInputSetState no longer waits for the device" \
	-m "In Wine each HID output report is a wineserver round trip plus a write to the device, done on the calling thread with xinput_cs held. MSFS 2024 changes rumble about 81 times a second in flight from its frame-limiting thread, which waited 62 ms a second for it (run 64, mean 0.77 ms, worst 32.5 ms). On Windows XInputSetState does not wait for the device.

XInputSetState now stores the new motor speeds and wakes a wine_xinput_output thread, which sends the latest value; values that arrive while a report is in flight are coalesced. Enable and disable still send on the caller's thread, so a disabled or closed controller is left with its motors stopped. output_cs, taken only with xinput_cs held, keeps the device and its buffers alive while the worker sends. HB_XINPUT_SYNC=1 restores the old behaviour."
git log --oneline | head -3
cmp -s "$F" "$T/$F" && echo "main.c == tree"
for f in $(git diff --name-only "$base" HEAD); do cmp -s "$f" "$T/$f" || echo "DIFFERS from tree: $f"; done
