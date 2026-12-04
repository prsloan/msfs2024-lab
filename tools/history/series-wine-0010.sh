#!/bin/bash
# Put dlls/ntdll/unix/file.c into the Wine series' base commit, replay 0001-0009, and add 0010 HB_IOCTLSTAT.
set -e
S=/private/tmp/claude-501/-Users-philsloan-Workspace-MacGameFix/38c5c23c-ea45-4394-acac-517fc01d5949/scratchpad
T="$S/eng/tree-arm64"
BASE=/Users/philsloan/Workspace/MacGameFix/engine/.build/tree-27.0.0.41303-ntdll-arm64
W="$S/series/wine"
c() { git -c user.name="prsloan" -c user.email="prsloan@users.noreply.github.com" "$@"; }
cd "$W"
F=dlls/ntdll/unix/file.c
cmp -s "$T/$F.pre-ioctlstat" "$BASE/$F" || { echo "file.c had changes before ioctlstat; stop"; exit 1; }
if git cat-file -e "HEAD~9:$F" 2>/dev/null; then echo "base already has file.c"; else
	old_head=$(git rev-parse HEAD)
	base=$(git rev-list --max-parents=0 HEAD)
	git checkout -q --detach "$base"
	mkdir -p "$(dirname "$F")"; cp "$BASE/$F" "$F"; git add "$F"
	c commit -q --amend --no-edit
	c cherry-pick "$base..$old_head" >/dev/null
	git branch -f main HEAD 2>/dev/null || git branch -f master HEAD
	git checkout -q "$(git branch --show-current 2>/dev/null || true)" 2>/dev/null || true
fi
cp "$T/$F" "$F"
c commit -qam "ntdll: HB_IOCTLSTAT=1 counts NtDeviceIoControlFile/NtFsControlFile calls per code, with wineserver time and calling threads (diagnostic)" \
	-m "One summary a second on stderr (hb-ioctlstat: lines). Thread ids are pthread_threadid_np's, as macOS sample prints them. Off unless HB_IOCTLSTAT=1. Built into ntdll.so fd22ecee (run 64): run 63's sample had the game's busiest thread spend 7% of its time in server_ioctl_file."
git log --oneline | head -3
cmp -s "$F" "$T/$F" && echo "file.c == tree"
