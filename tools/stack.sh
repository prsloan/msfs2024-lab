#!/bin/bash
# msfs2024-lab: see, install and roll back MSFS 2024 component stacks in NotProton's per-game runner.
#
#   tools/stack.sh status                 what is installed now, and which stack it matches
#   tools/stack.sh install <stack> [-n]   put a stack in place (-n: dry run, show what would change)
#   tools/stack.sh stock [-n]             put NotProton's own files back (from the shared runner)
#
# Only touches the files a stack lists, in the game's runner clone and the game's prefix system32.
# Refuses while the game runs. Never writes through a link into NotProton's shared runner.
set -euo pipefail

LAB="$(cd "$(dirname "$0")/.." && pwd)"
APPID=2537590
LAUNCHER="$HOME/Library/Application Support/notproton/launchers/$APPID"
RUNNER="$LAUNCHER/runner"
PFX="$HOME/Library/Application Support/Steam/steamapps/compatdata/$APPID/pfx/drive_c/windows"
SAVED="$LAUNCHER/msfs2024-lab-saved"
MARK="$LAUNCHER/msfs2024-lab-installed"
CACHE="$(getconf DARWIN_USER_CACHE_DIR)highball/FlightSimulator2024.exe"

die() { echo "error: $*" >&2; exit 1; }
sha8() { shasum "$1" | cut -c1-8; }

# NotProton's shared CrossOver tree, found through the clone's own link to it
shared_root() {
	local t
	t=$(readlink "$RUNNER/bin") || die "cannot read $RUNNER/bin (has NotProton cloned the runner yet?)"
	dirname "$t"
}

# where a manifest entry lives on disk
target_path() { # kind rel
	case "$1" in
		runner) echo "$RUNNER/$2" ;;
		pfx) echo "$PFX/$2" ;;
		*) die "unknown kind $1" ;;
	esac
}
# NotProton's own copy of a managed file
stock_path() { # kind rel
	local s; s="$(shared_root)"
	case "$1" in
		runner) echo "$s/$2" ;;
		pfx) echo "$s/lib/wine/aarch64-windows/$(basename "$2")" ;;
	esac
}

entries() { awk '$1=="runner"||$1=="pfx"{print $1, $2, $3}' "$1"; }
stack_file() { local f="$LAB/stacks/$1.stack"; [ -f "$f" ] || die "no stack '$1' (see stacks/)"; echo "$f"; }

# The game's own process (its path under MSFS2024), not a shell or tool that merely names the exe
game_running() { pgrep -f '[M]SFS2024[/\\]FlightSimulator2024[.]exe' >/dev/null 2>&1; }

# The path must be a real file (or absent) in a real directory inside the runner clone or the prefix.
check_target() { # path
	local p="$1" d real
	d=$(dirname "$p")
	[ -L "$p" ] && die "$p is a symlink; refusing to write through it"
	[ -d "$d" ] || die "missing directory $d"
	real=$(cd "$d" && pwd -P)
	case "$real/" in
		"$(cd "$RUNNER" && pwd -P)"/*|"$(cd "$PFX" && pwd -P)"/*) ;;
		*) die "$d resolves to $real, outside the game's runner clone and prefix; refusing" ;;
	esac
}

# After a NotProton re-clone, lib/aarch64 is a link to the shared runner: give the clone its own copy first.
materialize_lib() { # dry
	local l="$RUNNER/lib/aarch64"
	if [ -L "$l" ]; then
		local t; t=$(readlink "$l")
		echo "lib/aarch64 is a link to the shared runner: making the clone's own copy (APFS clone), link kept as aarch64.shared-link"
		if [ "$1" = 0 ]; then
			mv "$l" "$RUNNER/lib/aarch64.shared-link"
			cp -c -R "$t" "$l"
		fi
	fi
}

known_sha() { # sha8 -> 0 if a bin/ file has it
	ls "$LAB/bin/$1-"* >/dev/null 2>&1
}

# Save a file about to be replaced, unless the lab or NotProton already has an identical copy.
save_old() { # path kind rel
	local p="$1" s
	[ -f "$p" ] || return 0
	s=$(sha8 "$p")
	known_sha "$s" && return 0
	[ -f "$(stock_path "$2" "$3")" ] && [ "$(sha8 "$(stock_path "$2" "$3")")" = "$s" ] && return 0
	mkdir -p "$SAVED"
	cp -p "$p" "$SAVED/$s-$(basename "$p")"
	echo "  saved unknown $3 ($s) to $SAVED/"
}

put() { # src dst
	local tmp="$2.msfs2024-lab.$$"
	cp "$1" "$tmp"
	mv -f "$tmp" "$2"
}

# --- MoltenVK pipeline cache: each build deletes the other formats' files, so keep clones of all of them
save_cache() {
	[ -d "$CACHE" ] || return 0
	mkdir -p "$SAVED/mvk-cache"
	local f
	for f in "$CACHE"/moltenvk-*.bin; do
		[ -f "$f" ] || continue
		rm -f "$SAVED/mvk-cache/$(basename "$f")"
		cp -c -p "$f" "$SAVED/mvk-cache/"
	done
}
restore_cache() { # fmt
	local fmt="$1" f n=0
	[ -n "$fmt" ] && [ -d "$SAVED/mvk-cache" ] || return 0
	ls "$CACHE"/moltenvk-*-"$fmt"-*.bin >/dev/null 2>&1 && return 0
	for f in "$SAVED/mvk-cache"/moltenvk-*-"$fmt"-*.bin; do
		[ -f "$f" ] || continue
		mkdir -p "$CACHE"; cp -c -p "$f" "$CACHE/"; n=$((n + 1))
	done
	[ $n -gt 0 ] && echo "MoltenVK cache: put back $n saved $fmt file(s)"
	return 0
}

cmd_status() {
	local all f kind rel path cur
	all=$(cat "$LAB"/stacks/*.stack | awk '$1=="runner"||$1=="pfx"{print $1, $2}' | sort -u)
	printf '%-48s %-9s %s\n' "file" "now" "is"
	while read -r kind rel; do
		path=$(target_path "$kind" "$rel")
		if [ -f "$path" ]; then cur=$(sha8 "$path"); else cur="-"; fi
		local what="?"
		if [ "$cur" != "-" ] && known_sha "$cur"; then what="lab $(basename "$(ls "$LAB/bin/$cur-"* | head -1)")"
		elif [ -f "$(stock_path "$kind" "$rel")" ] && [ "$(sha8 "$(stock_path "$kind" "$rel")")" = "$cur" ]; then what="NotProton stock"
		fi
		printf '%-48s %-9s %s\n' "$kind:$rel" "$cur" "$what"
	done <<< "$all"
	echo
	local match="" s
	for f in "$LAB"/stacks/*.stack; do
		s=$(basename "$f" .stack); local ok=1
		while read -r kind rel bin; do
			path=$(target_path "$kind" "$rel")
			[ -f "$path" ] && [ "$(sha8 "$path")" = "${bin%%-*}" ] || { ok=0; break; }
		done < <(entries "$f")
		[ $ok = 1 ] && match="$match $s"
	done
	echo "matches stack:${match:- none}"
	[ -f "$MARK" ] && echo "last installed by this tool: $(cat "$MARK")"
	game_running && echo "note: the game is running"
	return 0
}

cmd_install() { # stack [-n]
	local name="$1" dry="${2:-}" f kind rel bin path cur want n=0
	f=$(stack_file "$name")
	[ "$dry" = -n ] && dry=1 || dry=0
	[ $dry = 1 ] || ! game_running || die "the game is running; quit it first"
	(cd "$LAB/bin" && shasum -a 256 -c --quiet ../bin.sha256) || die "bin/ does not match bin.sha256"
	[ $dry = 1 ] && echo "dry run: nothing is changed"
	materialize_lib $dry
	[ $dry = 1 ] || save_cache
	while read -r kind rel bin; do
		path=$(target_path "$kind" "$rel")
		[ -f "$LAB/bin/$bin" ] || die "missing bin/$bin"
		want=${bin%%-*}
		if [ -L "$RUNNER/lib/aarch64" ] && [ $dry = 1 ] && [[ "$rel" == lib/aarch64/* ]]; then
			cur=$(sha8 "$path"); echo "  $kind:$rel $cur -> $want (after the copy above)"; n=$((n + 1)); continue
		fi
		check_target "$path"
		if [ -f "$path" ]; then cur=$(sha8 "$path"); else cur="-"; fi
		[ "$cur" = "$want" ] && continue
		echo "  $kind:$rel $cur -> $want"
		n=$((n + 1))
		[ $dry = 1 ] && continue
		save_old "$path" "$kind" "$rel"
		put "$LAB/bin/$bin" "$path"
		[ "$(sha8 "$path")" = "$want" ] || die "$path did not verify after copying"
	done < <(entries "$f")
	echo "$n file(s) $([ $dry = 1 ] && echo would change || echo changed)"
	if [ $dry = 0 ]; then
		restore_cache "$(awk '$1=="mvkcache"{print $2}' "$f")"
		echo "$name  $(date '+%Y-%m-%d %H:%M')  lab $(git -C "$LAB" rev-parse --short HEAD 2>/dev/null || echo '?')" > "$MARK"
	fi
	echo
	echo "Steam launch options for $name:"
	awk '$1=="launch"{sub(/^launch /, ""); print}' "$f"
}

cmd_stock() { # [-n]
	local dry=0 kind rel path src cur want n=0 all
	[ "${1:-}" = -n ] && dry=1
	[ $dry = 1 ] || ! game_running || die "the game is running; quit it first"
	[ $dry = 1 ] && echo "dry run: nothing is changed"
	[ $dry = 1 ] || save_cache
	all=$(cat "$LAB"/stacks/*.stack | awk '$1=="runner"||$1=="pfx"{print $1, $2}' | sort -u)
	while read -r kind rel; do
		path=$(target_path "$kind" "$rel"); src=$(stock_path "$kind" "$rel")
		[ -f "$src" ] || die "NotProton has no $src"
		want=$(sha8 "$src")
		if [ -L "$RUNNER/lib/aarch64" ] && [[ "$rel" == lib/aarch64/* ]]; then continue; fi  # already the shared files
		check_target "$path"
		if [ -f "$path" ]; then cur=$(sha8 "$path"); else cur="-"; fi
		[ "$cur" = "$want" ] && continue
		echo "  $kind:$rel $cur -> $want (NotProton)"
		n=$((n + 1))
		[ $dry = 1 ] && continue
		save_old "$path" "$kind" "$rel"
		put "$src" "$path"
	done <<< "$all"
	echo "$n file(s) $([ $dry = 1 ] && echo would change || echo changed)"
	[ $dry = 1 ] || echo "stock  $(date '+%Y-%m-%d %H:%M')" > "$MARK"
	echo "Stock NotProton cannot pass the game's protection (no x86 debug registers on CrossOver's FEX); this is for comparison only."
}

case "${1:-}" in
	status) cmd_status ;;
	install) [ -n "${2:-}" ] || die "usage: $0 install <stack> [-n]"; cmd_install "$2" "${3:-}" ;;
	stock) cmd_stock "${2:-}" ;;
	*) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; echo; echo "stacks: $(cd "$LAB/stacks" && ls *.stack | sed 's/\.stack$//' | tr '\n' ' ')" ;;
esac
