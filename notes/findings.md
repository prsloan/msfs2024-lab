# MSFS 2024 (Steam 2537590): findings so far (2026-12-01)

## What was already known (Highball)
- highball-db/db/games/microsoft-flight-simulator-2024.json and recipes/games/...: on D3DMetal the
  game refuses with "Your graphics card does not support Shader Model 6.7"; D3DMetal 3 and the
  first D3DMetal 4 betas (4.0b2 answered 0x66) report SM 6.6. Highball runs it on vkd3d-proton +
  patched MoltenVK on its arm64 FEX engine instead. Also: "past that check it stops during its
  first load under Rosetta" (on Highball's x64 engine; cause never found).
- The user played 83 min through Highball (Steam localconfig). The Highball environment is gone;
  the game is being reinstalled (6.9 GB Steam download) under NotProton.

## Measured here: D3DMetal's shader model answer, per runner
Probe: scratchpad/probe/smprobe.c (D3D12CreateDevice + CheckFeatureSupport), run with each
runner's lib/wine/x86_64-unix/wine, CX_GRAPHICS_BACKEND=d3dmetal, a copy of NotProton's template prefix.

| asked | 26.3 (D3DMetal 3.0) | Preview 41303 (D3DMetal 4.0b3) |
|---|---|---|
| 0x60..0x66 | 0x66 (even below 6.6) | the value asked |
| 0x67 | 0x66 | 0x67 |
| 0x68 | 0x66 | 0x68 |
| 0x69 | 0x66 | 0x68 |
| 0x6a | 0x66 | E_INVALIDARG (the FH6 proxy's fault) |

Both: FL 12_2 device creation succeeds, binding tier 3, tiled tier 2, conservative raster 0,
raytracing 1.1, mesh 1.0, VRS 0, OPTIONS14 (SM 6.7 advanced texture ops / writeable MSAA) all 0.
Enhanced barriers: 26.3 no, Preview yes. Adapter shows as "AMD Compatibility Mode" (1002:66af).

So on 26.3 the SM 6.7 refusal is certain; on Preview the check should pass, unless the game asks
with 0x6a or higher, which gets E_INVALIDARG (the FH6 d3d12 proxy's CheckFeatureSupport retry fixes that).

## Prior art to reuse
- FH6 sign-in: fixes/fh6-signin.sh, an advapi32 CredEnumerateW fix for XAL's "Xbl|DeviceKey*"
  lookup. MSFS 2024 on Steam also signs in through XAL, so check whether it asks to sign in on every start.
- FH6 d3d12 proxy (fixes/fh6-d3d12/d3d12.c): SM query retry, depth-resolve drop, append offsets.

## First run on Preview 41303 (Rosetta runner), 2026-12-01 21:00
- Passes the SM check, then 1.9 s in (frame 49) the game's own reporter writes
  AppData/Roaming/Microsoft Flight Simulator 2024/AsoboReport-Crash.txt with Msg="FiberError"
  (build 1.9.24.0; Fibers: NumCreated_TOTAL=55, NumConverted=34) and executes int3 at exe+0x3e95f21.
  Wine then opens its crash dialog, which is the "hang". Caller: exe+0x4870986 <- +0x48701fe <- +0x3e9931d.
- The exe's .text is encrypted on disk and decrypted at run time; caller pages are unreadable to
  winedbg. Plan: dump the image at crash time (scratchpad/probe/memdump.exe, watch-and-dump.sh).
- Also in the report: AllocatedMem=79.7e9, SwapFile=78.6e9 on a 48 GB Mac (unexplained so far).

## Run 2 and the decrypted image (2026-12-01 21:08)
- Run 2 reported Msg="_handleSEH", Code=0xC0000005: an AV at exe+0x4871d8a, `mov rcx,[0x14aacd510]; mov rax,[rcx]`.
  Run 1's FiberError is the main loop's own NULL check on that same global (exe+0x487093e:
  if [0x14aacd510]==0 call the handler registered at exe+0x3e9401b, which reports "FiberError" and int3s).
  So both runs: the global object at 0x14aacd510 goes NULL in the first ~2 s.
- Dump at boot: [0x14aacd510]=0x3978e010000 (made by init at exe+0x3e93f82, a 0x1cda00-byte object).
  Dump at crash: NULL. The only other writer is exe+0x486bc6d in teardown fn exe+0x486b560
  (deletes the object, frees 0x14aacd5f8 / 0x14aacd680 too). Callers: exe+0x487021d (main fn,
  control-flow-obfuscated) and exe+0x486e1ea (fn exe+0x486e150: makes a 0xaa50 object, calls
  exe+0x486c540 x3, sets byte 0x14aacd7ba=1, then tail-jumps to teardown: looks like a reset/reload).
  => the game starts tearing itself down ~1.9 s in; the FiberError is the main loop ticking after that.
- Tools: scratchpad/probe/memdump.exe, fs-live.exe (the exe with dumped .text/.rdata/.data
  written back in, for llvm-objdump), dump-crash/ (run 2 image + bt).
- Watcher bug: the game moves AsoboReport-Crash.txt to AsoboReport-OldCrashes at start; trigger on Msg= instead.

## Run 3 (traced: err+all,+loaddll,+seh,+debugstr,+process) and the hardware breakpoint (2026-12-01 21:16)
- FiberError again, 1.3 s, frame 51. No debug output from the game worth anything (3 lines).
- Main thread 012c arms an EXECUTE hardware breakpoint 51 times: SetThreadContext(self) with
  Dr0=0x1437823e0, Dr7=0x155. Installer exe+0x377c930 = SetHardwareHooks(a0..a3, r0..r3): stores
  pairs in TLS+0x1d20/+0x1d40, sets Dr0-3/Dr7. Called from exe+0x5442e17 with a0=0x1437823e0,
  r0=0x1437823d0. Its VEH exe+0x377c800: on 0x80000004 with CONTEXT_DEBUG_REGISTERS, if rip is
  in the TLS table, rip = replacement. This is the game's protection's machinery: 0x1437823e0's
  entry is rewritten at run time to `jmp 0x14dddf01d` (into the protected 2nd .text); 0x1437823d0
  is `mov bh,0xb3; int3` (disk-identical, an int3 trampoline).
- CrossOver Preview's Wine has no debug registers under Rosetta; it logs "faking success" and
  then emulates execute breakpoints by writing int3 into the code (`sync_sw_breakpoints armed
  execution breakpoint 0 at 0x1437823e0`, once). In the crash dump A's first byte is e9, not cc,
  and no int3 ever fired at A (0 single-steps in 2082 seh lines). The protection rewrote A after
  Wine armed it, so the emulated breakpoint vanished.
- Probe scratchpad/probe/hwbp.c (same VEH-redirect pattern) on plain code: Preview 41303 fires
  (redirected), 26.3 does not; both read back Dr0/Dr7 = 0 for the current thread (Windows returns
  the set values); trap flag single-step works on both.
- Inferred, not traced: the missed redirect sends the protection down the path that tears the engine
  down (teardown fn exe+0x486b560), and the main loop then hits the NULL fiber object (FiberError).
- The 0x6fffeef37b3c page faults are all after the breakpoint (crash-handler aftermath).

## Run 4 (observer proxy) and the real root cause (2026-12-01 ~21:40)
- Retracts run 3's "int3 overwritten" guess. Wine's Rosetta execute-breakpoint emulation (MacGameFix
  engine patch 0017, HRAVA_HW_EXEC_BREAKPOINT) does not write int3: it mprotects the breakpoint's page
  non-exec and steps with the trap flag. The observer (tools/msfs-hwbp-observe.c in worktree
  MacGameFix-msfs2024, branch msfs2024-hwbp) saw no byte change at 0x1437823e0.
- Cause: the instruction at 0x143781ffe (5-byte call) straddles into the guarded page 0x143782000.
  Rosetta reports the exec fault with rip on the PREVIOUS page, so handle_sw_breakpoint_fault
  declines it (rip page != bp page); CrossOver's virtual_handle_fault "CW Hack 25719: exec fault
  on executable page" then makes the page executable again, and the breakpoint is gone for good.
  The redirect never happens -> protection tears the engine down -> FiberError / _handleSEH.
- Reproduced by scratchpad probe/straddle.c (cold and warm). Fix (scratch eng/tree, signal_x86_64.c):
  in handle_sw_breakpoint_fault, if it's an instruction-fetch page fault (err & 0x10) and si_addr's
  page is a guarded bp page, unguard + trap-flag step it ("instruction at %p runs into breakpoint
  page %p, stepping"); in sync_sw_breakpoints re-guard bps that are already in place. All probes pass.
- Run 5 setup: patched ntdll.so installed ONLY in the game's runner clone
  ~/Library/Application Support/notproton/launchers/2537590/runner/lib/wine/x86_64-unix/ntdll.so
  (sha 1dc6c9f3…, ad-hoc signed; original 9b4031ce… backed up as scratchpad/ntdll.so.game-runner-backup).
  NotProton re-clones that dir only when the master runner's stamp changes, so other games are untouched.

## Run 6 (fix 1 in): past FiberError, Xbox sign-in OK, then a stall at the load screen (2026-12-01 21:47)
- Run 5 got vkd3d (SM 6.2 refusal) only because my hand-installed ntdll.so lacked the rpath
  @loader_path/../../../lib/x86_64 -> cxcompatdb.so (needs libgnutls) failed to load -> no D3DMetal
  routing. engine/build.sh:272 already adds it; hand installs must too.
- Run 6: "runs into breakpoint page" fired once, bp0 at 0x1437823e0 hit ~5.4k times. Main thread
  then installs a SECOND hook set (VEH exe+0x1f2de20, same TLS-table pattern at TLS+0x460/+0x480):
  dr0=0x141f2a040 dr1=0x141f29c00 dr2=0x141f29c90 dr3=0x141f2d3b0. bp3 and bp1 fire; shortly after,
  NULL read in vcruntime140 memchr (native, +0x1da50) on thread 012c -> Wine crash dialog = the "hang".
- Bug 2 in the emulation: handle_sw_breakpoint_fault took the FIRST armed bp on the faulting page; if its
  addr != rip it stepped, skipping a second bp on that page sitting exactly at rip (c00 / c90 share a page).
  Probe scratchpad/probe/multibp.c reproduces (hit_b=0). Fix: exact-rip pass over all bps first.
  All probes pass (multibp, straddle cold/warm, crossprobe cold/warm, hwbp, nxprobe).
- Installed in the game's runner clone (sha 5e355816..., rpath added, ad-hoc signed). Run 7 pending.
- Also seen: RoGetActivationFactory Windows.Internal.System.Profile.RegionPolicyEvaluator fails (2x), not tied to the crash yet.

## Run 7 (fixes 1+2): further, then a hard crash that needed a Mac restart (2026-12-01 21:57)
- Reboot wiped the scratchpad (eng/ build tree, probes, dumps). The fixed ntdll.so is still in the game's
  runner clone; the original is identical to the master runner's ntdll.so (9b4031ce...).
- Second hook set now fires (bp3 -> rip 0x141f2c000, bp1 -> rip 0x141f29b90); the game then clears Dr7
  and re-arms both hook sets: past run 6's memchr crash.
- Then: other threads (018c) and 012c take repeated exec faults on the hooked pages 0x141f2a000 /
  0x141f2d000 that the emulation does not claim ("HACK: exec fault on executable page" x15 at 0x141f2ad50).
  The guard is per page (process-wide) while the breakpoints are per thread, so threads race on it.
- Then Rosetta itself: "rosetta error: unexpectedly need to EmulateForward on a synchronous exception
  x86_rip=0x14deb8fa0" (protected 2nd .text: push rax/rcx/rbx/rdx; push 0x10; test rsp,0xf). Process dies.
- No kernel panic report; the cause of the Mac restart is unknown (the game reported 80 GB allocated /
  78 GB swap in run 1 on a 48 GB Mac, so memory pressure is a candidate).
- Highball ran this game for 83 min on FEX (arm64 engine) with vkd3d-proton + patched MoltenVK: FEX
  emulates the x86 side itself, so this whole Rosetta debug-register problem may not exist there.

## Per-page redesign of the Rosetta breakpoint emulation (2026-12-01 ~22:20), for run 8
- Source diff (against the engine tree's signal_x86_64.c): msfs2024-swbp-per-page.diff in this folder.
- Design: per-page state {bps, open}; any fault on a page with armed bps is claimed under one mutex
  (no more Wine "exec fault on executable page" un-guarding); exact rip match on the faulting thread's
  bp raises first; otherwise the page is opened for ONE instruction (TF) and closed at the trap.
- Probes (scratchpad/probe, gone again on reboot): hwbp, straddle cold/warm, multibp, efwd (protection-
  shaped push sequence reached by a one-instruction step: no Rosetta error), mtprobe (main thread hooks
  + worker threads on the same pages). mtprobe, 1 mostly idle worker: old 1276/6000 missed, new 31-143;
  efwd 4 workers: old build nearly livelocks the workers (4 calls), new 13894 calls.
- Inherent limit: execute permission is per page, breakpoints per thread; while a worker has a page open
  (~30-60 us per instruction) the owner can run into its bp unnoticed. Hammering workers -> most missed.
- Note: hwbp's popfq trap-flag test delivers 0 single-steps on both the original runner ntdll and the new
  one (earlier session saw 1); not a regression of this change, not yet understood.
- Installed in the game's runner clone, sha below.
8a8cbf8f99a28a55

## Run 8 (per-page v1): same stall; cause and v2 (2026-12-01 ~22:45)
- Run 8: bp2 (...29c90) now fires too; game clears Dr7 and re-arms; then the same Rosetta error at
  x86_rip 0x14deb8fa0. Just before: "instruction at 0x7ff81db0f400 runs into breakpoint page 0x141f2d000"
  -- that rip is x86_64 libsystem_platform (memmove in Wine's unix code): a DATA write into the guarded
  code page that Rosetta reported with the fetch bit; the handler set TF on that native context.
- Also found (probe wpm.c): any VirtualProtect on a breakpoint page (kernelbase WriteProcessMemory does
  one) wiped the guard until the next context change, and re-guarding used the protection from arm time.
- v2: fetch = fault address within 16 bytes from rip (else Wine handles it); set_vprot in virtual.c calls
  sw_breakpoint_reprotect() to keep the guard with the new protection (virtual lock -> bp lock; nothing
  under the bp lock takes the virtual lock; sync queries protections before locking).
- Probes all pass on v2 (hwbp, straddle cold/warm, multibp, wpm x3, efwd, mtprobe). The misreported-fetch
  write itself was not reproduced in a probe (there Rosetta reports a plain write fault).
- Diff (signal_x86_64.c, virtual.c, unix_private.h): msfs2024-swbp-per-page.diff. Installed sha 1448957bd0a891c6.

## Run 9 (v2): same Rosetta error, new place -> it is not the breakpoint emulation (2026-12-01 ~23:00)
- rosetta error at x86_rip 0x6ffff77af220 (mimalloc.dll function entry: push rbp/rbx/rsi/rdi/r12-r15),
  num_insts=5 inst_index=1; runs 7/8 at 0x14deb8fa0 (push rax/rcx/rbx/rdx, push 0x10), num_insts=2 idx 1.
  No breakpoint stepping before it in run 9.
- REPRODUCED with probe stk.c (copied to this folder): a fused run of pushes whose 2nd push is the first
  to touch a non-writable stack page (guard page) -> identical rosetta error, process dies. Also on the
  ORIGINAL unmodified runner ntdll: a Rosetta limitation (it cannot deliver a synchronous fault in the
  middle of a fused push group), not our change. Matches Highball's "stops during its first load under
  Rosetta". Wine pre-commits thread and fiber stacks (guard page only at the bottom), so ordinary programs
  rarely hit it; MSFS must be pushing into a page it guards or leaves uncommitted itself (custom stacks?).
- Ruled out by probes: stepped call/jmp into those exact prologues (efwd2), program-set TF (tf).
- Run 10 build = v2 + MSFSDIAG ERR lines: guard pages made by NtAllocate/NtProtect with PAGE_GUARD, and
  guard faults Wine survives (page, code address, thread stack or not).

## Run 10 (v2diag) and the stack fix, v3 (2026-12-01 ~23:30)
- Run 10: same Rosetta error (mimalloc prologue 0x6ffff77af220). MSFSDIAG: 320 PAGE_GUARD allocs/protects,
  every guard fault "thread stack, growing", page by page. Two patterns: new fiber stacks (1.5 MB reserve,
  NtAllocate MEM_COMMIT PAGE_READWRITE|PAGE_GUARD just under the committed top, thread 01d8) and recycled
  ones (NtProtect of the page under the top back to guard, thread 012c).
- Probe cstk.c (copied here) = the new-fiber pattern + mimalloc prologue recursion: original runner ntdll
  dies in round 0 with the same rosetta error (num_insts=6). Probe crec.c = the recycled pattern.
- Fix (virtual.c, ROSETTA_STACK_PRECOMMIT, Apple Silicon only): when a program makes a single PAGE_GUARD
  page (NtAllocate or NtProtect) in a non-system reservation <= 32 MB from its bottom, with nothing
  committed under it, commit the whole stack and move the guard to the bottom page of the reservation
  (like Wine's own stacks); a guard put back inside a stack that is still committed down to that bottom
  guard is dropped. grow_thread_stack also grows to the bottom in one go if a growth fault does arrive.
  The first version needed the page above committed first; cstk round 2 (guard placed before the pages
  above) showed eager growth on fault is too late: the very first fault can land on the 2nd push.
- v3 probes: cstk 8/8 rounds, crec both ways (decommit -> committed up front again; no decommit -> guard
  dropped), straddle cold/warm, multibp, wpm, efwd 4 all pass; mtprobe misses equal v2's (inherent limit);
  stk still dies (by design: it pushes into the bottom guard of a Wine thread stack = overflow); cstk
  overflow (depth 5200) dies without a Rosetta error.
- Diff incl. MSFSDIAG: msfs2024-v3-stack-precommit-diag.diff. Game runner clone ntdll = v3, sha 3c285c9553596fe2.

## Run 11 (v3): past the Rosetta crash, to BOOT_PRESS_START; then the game's own FiberError (2026-12-01 23:18)
- No rosetta error. >=50 program stacks committed up front (log cap). Protection hooks: bp0 hit 12300x
  (~once per frame, FrameCount 12303), bp1-3 hit a few times. 82 s, SessionState BOOT::BOOT_PRESS_START,
  shader caches and streamed packages being written: furthest any Rosetta run got.
- Then thread 029c: RtlCaptureStackBackTrace + int3 at 0x143E95F21 (on-disk bytes cc 48 83 c4 68 c3: the
  game's own debug break). AsoboReport-Crash.txt: Msg="FiberError", [Fibers] NumCreated_TOTAL=323,
  NumConverted=34; callstack frame 5 RVA 0x4D180E (raiser), frames 6.. 0x3F409FE, 0x3F946E0, 0x3FB0E4C.
- No exception in any thread before it (only thread-name exceptions): the game decided this itself.
  No NtProtect re-guarding at all in run 11 (run 10 re-guarded recycled fibers at the page under the top).
- Suspicion: its fiber manager inspects its stacks (VirtualQuery?) and a fully committed stack reads as
  overflowed/corrupt. Run 12 build (v3diag2, sha f0665ddf2fe1fe86) logs every query/protect/free/alloc
  touching a precommitted stack with the game return address ("MSFSDIAG stackcall"), deduped by caller.
- Saved: scratchpad run11-wine.log, run11-AsoboReport-Crash.txt.

## Run 12 (v3diag2) and the real FiberError cause: GetThreadContext on self (2026-12-01 ~23:40)
- Run 12: FiberError again, 50 s / 9980 frames. Stack logging: the game never queries, protects or
  commits its stacks after creating them; only ~1565 MEM_RELEASEs (caller exe+0x3ec02dd). Precommit
  is not what it objects to.
- FiberError = main loop finds the fiber manager global gone after the protection tears the engine down
  (runs 1-3). Runs 11 and 12 identical just before it: hook set 2 (Dr0-3 = 0x141f2a040, 0x141f29c00,
  0x141f29c90, 0x141f2d3b0; its VEH at 0x141f2de20, on bp3's page) runs: bp3 hit, bp1 hit x2, then the
  0x141f29c90 hit is reported as "breakpoint 4" (no Dr slot matched) and the VEH gets Dr6=0xffff0ff0
  (no B2 bit); it then clears all Dr. ~300 lines later the int3.
- Cause (probe gtc.c): NtGetContextThread(self, CONTEXT_DEBUG_REGISTERS) always asks the server, which
  under Rosetta never got the values (CW HACK 22131 fakes the set) -> returns Dr0-7 = 0 AND overwrites
  the cached amd64_data->dr*. So a protection reading its own hooks back sees them gone, and the next
  hit's Dr6 has no bit. Fix: under Rosetta a thread's own debug registers come from the cache
  (dr_cached in NtGetContextThread). gtc: before Dr2=0 Dr7=0 Dr6=...ff0; after as set, Dr6 bit 2.
- Also in v4: x86 (non-syscall) page faults on a breakpoint page that are not the fetch at rip are
  stepped instead of left to CW hack 25719; declined ones logged ("MSFSDIAG bp page"); hit lines carry
  "after N steps". mtprobe's 25719 lines are a benign race (bp disarmed before the handler looks).
- v4 probes: all pass (hwbp TF quirk as before; mtprobe misses as v2). Diff: msfs2024-v4-diag.diff.
  Game runner ntdll = v4diag, sha 12048d07db07a4a5.

## Run 13 (v4diag): FiberError again (83 s); the read-back goes through a REAL thread handle (2026-12-01 ~23:35)
- 0x141f29c90 still hit as "breakpoint 4". Between the last Dr set and that hit: thread 012c's own syscall
  with native memmove (rip 0x7ff812307400) writing a context into a buffer on the protection's code page
  (0x141f2df77/79, err 0x15) = GetThreadContext via OpenThread-style real handle -> server path -> self
  -> cache wiped. v4 only covered the pseudo-handle. gtc.c mode 2 reproduces (Dr2=0 Dr7=0, Dr6 ff0).
- v5: after the server call, if it reports self, Dr come from the cache too. gtc modes 0/1/2 correct; full
  probe suite passes. Game runner ntdll = v5diag, sha ad57283a574f565c (copy in this folder). Diff: msfs2024-v5-diag.diff.
- Stepping cost: 11061 bp hits, 662710 single-steps total, max 495014 between two hits (protection code
  running on breakpoint pages). Works, slow; possible later issue (timing checks).
- Still open: another thread reading 012c's Drs would still get zeros from the server (server never
  stores them under Rosetta); fix would be in wineserver if needed.
- Next: run 14 on v5. Then strip MSFSDIAG, fold into engine patch 0017 (11.21 + 11.17/11.0 copies),
  README, game docs; commit only with the user's OK on branch msfs2024-hwbp.

## Run 14 (v5): same FiberError (70 s); the real wiper is thread SUSPENSION (2026-12-02)
- 0x141f29c90 still "breakpoint 4"; only event in the window: one native memmove syscall of 012c.
- Probe susp.c: thread A sets Dr2 on itself; thread B SuspendThread(A) + GetThreadContext(A, any flags) +
  ResumeThread(A). On resume the usr1 path (wait_suspend -> restore_context) copies the server's debug
  registers -- zeros under Rosetta -- into A's cache: A's hooks gone, next hit Dr6 without the bit.
  Reproduced exactly (both with and without B asking for DEBUG_REGISTERS).
- v6: under Rosetta the suspend path keeps the thread's cached Dr0-7 (setting another thread's never
  works under Rosetta anyway). susp: A keeps Dr2/Dr7, Dr6 bit 2. B still reads zeros for A (server
  never has them) -- fix would need wineserver; only if the game shows it matters.
- v6diag also logs every change to a thread's cached Dr ("MSFSDIAG dr cache <who>") and the Dr state
  when a hit matches no slot. Probes all pass. Game runner ntdll = v6diag, sha f84cda88f9ecfe1c. Diff msfs2024-v6-diag.diff.

## Run 15 (v6): suspension fix works; the protection now loops, single-stepped, until it "hangs" (2026-12-02)
- 0x141f29c90 reported as breakpoint 2 (Dr6 bit 2) every time; no FiberError, no exception. 21769+
  frames (record). The protection no longer clears its hooks after bp2: it keeps going round
  bp3 -> bp1 -> bp1 -> bp2 (VEH resumes at 0x141f29c20 / 0x141f29b90), steps per lap 125897, 66726, 5908,
  346316, 334257 -- varying: looks like a wait/spin loop, not fixed work.
- Then the log stops after a bp1 re-arm; game 340% CPU. sample: main thread ("ACE: WinMain_Z thread"
  = 012c) all in _sigtramp/trap_handler = being single-stepped on a breakpoint page, never reaching a bp.
- Rosetta: execute-only pages are still readable (probe xonly) -> no hiding an int3 from code hashing.
- Per-step cost (probe hot.c): v6 65 us/instruction (2 signals + 2 mprotects, Rosetta retranslates);
  v7 keeps the page open while the thread steps within it: 31 us (signal delivery is the floor).
  mtprobe misses rise slightly (2973 vs ~2500): only matters for other threads' bps.
- v7diag logs "MSFSDIAG stepping: step N at rip ... rsp rax rcx rdx" every 50000 steps, to find the loop.
  Game runner ntdll = v7diag, sha 89642eb9769bf64b. Diff msfs2024-v7-diag.diff. Saved run15-wine.log + sample.

## Run 16 (v7diag): the protection's loop is a HASH on bp3's page (2026-12-02)
- Stepping samples: all in 0x141f2df55-0x141f2dfc0 (tight loop, ~100 bytes, page 0x141f2d000 = bp3's page),
  rsp fixed 0x19ed10, rax/rdx hash-like words (rax=0x3c6ef372 seen: SHA-256/BLAKE2 IV), rcx 0x14d4a904f.
  The same addresses Wine's memmove wrote earlier (0x141f2df77/79): the protection rewrites this code.
- Laps now constant: bp2 every 1,369,213 steps (~42 s at 31 us/step): fixed work per lap (a chunk).
- v8diag: full GPRs with each stepping line and 256-byte code dumps (2nd and 40th log) to see what is
  hashed and how far. Game runner ntdll = v8diag, sha 99303b930bcd0abc. Saved run16-wine.log.

## Run 17 (v8diag): the loop is TEA; v9 fast-forwards closed loops on breakpoint pages (2026-12-02)
- Code dump 0x141f2df00 (loop17.bin here): TEA decryption rounds: v1 -= ((v0<<4)+k2)^(v0+sum)^((v0>>5)+k3);
  v0 -= ...; sum -= delta (0x9e3779b9); state at [rbp], key ptr [rbp+0x38], counter [rbp+8]; loop
  0x141f2df55..ja at 0x141f2dfc0, single exit 0x141f2dfc6 (jmp off page). No calls, reads no code.
  Each lap ~45000 rounds = 1,369,213 steps. Two dumps identical.
- v9: per-thread rip history while stepping on an open bp page; a simple cycle (<=100 insns, seen twice,
  all on the page, none a bp, exactly one conditional branch, everything else non-control-flow by a
  conservative opcode check) -> int3 on its exit, TF off, loop runs natively; int3 -> byte restored,
  step on from the exit (or raise if the exit is a bp). Only when no other thread has a bp on the page.
- Probes: hot 2M iterations 1 ms (was 60 s); tea.c = the game's exact loop bytes on a hooked page:
  45000 rounds in 3 ms, result MATCHES the unhooked run, exit byte reads back original, bp still hits.
  Suite passes; mtprobe 4x200us misses ~all on v8 and v9 alike (known per-page limit).
- Game runner ntdll = v9diag, sha 8722a433d81b3cdd. Diff msfs2024-v9-diag.diff. Saved run17-wine.log.

## Run 18 (v9): fast-forward works, but the protection runs rounds forever (2026-12-02)
- Fast-forward fires on the TEA loop (38 insns, exit 0x141f2dfc6) and small loops on 0x141f2a000.
  A round (bp3 -> bp1 -> bp1 -> bp2) now 87,837 steps (was 1,369,213): ~100 chunks per round, each
  entering the loop once (~76 steps to recognise it) plus ~800 stepped instructions outside it. ~2.4 s/round.
- 80+ rounds, no end: the game window draws (~250 fps, "last session ended unexpectedly" dialog) but the
  main thread (012c) only runs protection rounds, so the dialog never responds. r15 per round walks a
  0x400 window of one heap block back and forth: a steady per-frame/per-message activity, not a finite
  decrypt. On hardware a round costs microseconds; it needs ~1000x, not 15x.
- Saved run18-wine.log.

## v10: int3 mode (installed for run 19, sha 94cf7eb236d5fd79)
- Execution breakpoints become an int3 on the address (byte saved per breakpoint, shared between threads
  arming the same address) instead of a non-executable page + single steps. Owner's trap -> rip back,
  breakpoint disarmed, EXCEPTION_SINGLE_STEP as before. Another thread's trap -> byte restored, one
  step, int3 back. A trap whose int3 its owner just removed (recent-removals ring) resumes.
  Disarm restores only if the byte is still 0xcc (else logs "overwritten").
- Risk: the protection can read the int3 bytes (Rosetta keeps pages readable); a checksum would see them.
- Switch back to the v9 page guard without reinstalling: touch ~/.msfsdiag-guard (log says which mode).
- Probes all pass; mtprobe 4x200us misses 4842/18000 (page guard ~8979), no strays, no bad results.

## Run 19 (v10 int3 mode): crashes at the protection's first hook; int3 cannot work here (2026-12-02)
- bp3 hit (0 steps), VEH resumes at 0x141f2c000 as in v9, then jumps into vcruntime140 with rax=0:
  read access violation at 0x6ffffe38da50, unhandled. v9 at the same point loops on 0x141f2a and hits bp1.
- Why: the code is encrypted at rest. Entropy of the exe's first .text (125 MB): ~all pages 7.8-8.0
  bits/byte, including the entry point page, the game hook page 0x143782000 and all four protection
  pages; disassembly of 0x141f2c000 etc. from the file is garbage. The protection decrypts (TEA) and
  presumably checksums code that contains the breakpoint addresses, so an int3 byte there corrupts the
  decryption or the check. Breakpoints must stay invisible to reads: page guard + stepping (or emulation).
- Rounds in run 18 are self-contained: only the 4 single-step exceptions per round, nothing else between.
- Game runner back on v9diag (sha 8722a433d81b3cdd). Saved run19-wine.log.

## v11: an x86-64 emulator for breakpoint pages (installed for run 20, sha 71c03dd91e43412a)
- sw_emu.h (new): interprets common integer instructions on the signal context (ALU with exact
  flags, shifts/rotates, mul/imul, mov/movzx/movsx/lea/xchg reg, push/pop/call/ret/jmp/jcc/setcc/
  cmovcc, bt*, bswap, cbw..cqo, pushfq, leave). Anything else (SSE, x87, string ops, lock/xchg mem,
  segment prefixes, div, popf, rcl/rcr) is left untouched and single-stepped natively as before.
  Every memory access is checked first against Wine's page protection (virtual_emu_prot, new export
  in virtual.c); one Wine would not allow goes to the native step, so faults reach Wine as before.
- Entry: a fetch fault at rip on a guarded page (program TF clear) and every native step that lands
  on a guarded page. Runs until the thread's breakpoint (raised), leaving the guarded pages (native)
  or an unsupported instruction (one native step). Pages are never opened for emulated code; no code
  bytes change (the protection decrypts its code in place, run 19).
- Probes: tea (game loop bytes, 1.71M instructions) 47 ms, MATCH (v8 stepping ~53 s); hot 600k in 13 ms;
  new emu.c compares 129 results+defined flags native vs emulated over 3000 random inputs: 0 mismatches.
  mtprobe 4x200us now misses 0 (was ~9000). Whole suite passes; hwbp TF case still 0 (as in v9).
- int3 mode now off by default (only with ~/.msfsdiag-int3).

## Run 20 (v11): the protection completes (~309 rounds in ~85 s), then FiberError ~20 frames later
- First run past the protection: set 2 rounds run to the end and hand back to set 1 (per-frame hook).
- 4 "native" fetch faults on bp page 0x141f2d000 (fault addr 0x141f2df55 TEA loop head x3 mid-round,
  0x141f2d1a3 at hand-over), all with rip 0x7ff810fff400 (Rosetta's sigreturn trampoline, not in any
  vmmap region) and rsp on the signal stack, right after the VEH's NtSetContextThread/NtContinue. Left
  to Wine, CW Hack 25719 made the page executable (guard lost until the next sync).
- 300+ emulator fallbacks, all thread 012c: xchg r15,[rsp] (65%), mov rdx,gs:[..], SSE moves/xorps.
- teasusp probe: a suspend that arrives while emulating is held (SIGUSR1 blocked in the handler) and
  delivered at the trampoline, so GetThreadContext saw a non-game rip; 0 ms hammering hung.

## v12 (installed for run 21, sha 4e5a34ec009e3ec9; diff msfs2024-v12-diag.diff)
- Suspends while emulating: every 4096 emulated instructions and before leaving, sigpending; if
  SIGUSR1 waits, store the emulated state in the ucontext, point usr1_handler at it (TLS
  sw_suspend_context) and unblock SIGUSR1 for a moment (sigwait hangs: Rosetta keeps the pending
  signal itself). Drs changed during the suspension -> resync. teasusp 1 ms: 35 suspends, all at
  game rips (was 2-3, non-game).
- Deadlock fixed: sync_sw_breakpoints held sw_breakpoint_mutex with SIGUSR1 open (it runs inside
  NtSetContextThread); a suspension there re-entered NtSetContextThread -> sync -> same mutex.
  Now blocks server_block_set while holding it. teasusp 0 ms: was a hang, now 400+ suspends, MATCH.
  (May explain the earlier hangs with no exception, run 15.)
- Trampoline faults: look for the ucontext being returned to (rdi/rsi/rdx or a word on the
  trampoline's stack, on the signal stack, with rip == fault addr) and handle the fetch on it
  (raise or emulate); same context faulting twice in a row -> Wine as before. Not reproducible in
  probes; logs "MSFSDIAG returning context" / "no returning context" / "faulted again".
- Emulator: xchg r/m (atomic exchange), gs: prefix (base = TEB), movups/movupd/movaps/movapd/
  movdqu/movdqa load+store and xorps/xorpd/pxor on the context's xmm (FXSAVE +160); aligned forms
  with a misaligned address fall back (native #GP). emu.c now 139 records: 0 mismatches; no
  fallbacks left inside the probe block.
- NtGetContextThread on another thread of the process: Drs from that thread's amd64_thread_data in
  its TEB (the server reads zeros from the host thread). susp mode 1: B now sees A's Dr2/Dr7.
- Timing: the raise trace now says "N emulated in X us".
- Probe suite: same results as v11 (hwbp TF case 0 as before, stk dies by design, resume mode 1
  "did not resume" is Wine's).

## Run 21 (v12): rounds 6x faster (~44 ms, 0 native steps), same crash (int3 at 0x143E95F21, thread 29c)
- Set 2 now comes back several times (445 rounds, alternating with set 1); crash ~45 lines after the
  last hand-over, as in run 20.
- Still 3 main-thread "native" fetch faults on bp page 0x141f2d000 (0x141f2df55 x2, 0x141f2dab9), each
  followed by Wine's exec-fault hack: the rest of that round ran natively (1112403 of 1369213 emulated).
  Registers at the fault: rip = Rosetta's _sigtramp (0x7ff814af3400), rsi = 30 (UC_FLAVOR), rdx = 30
  (SIGUSR1), rsp = top of the signal stack: Rosetta is delivering a suspension right where the thread
  returns into the guarded page from code it ran natively (the protection's handler calls out, e.g.
  to 0x14deb99a6), and building the frame fetches from the page.
- Other threads (01a8, 018c, 01a4) also run protection code; their hack events came right after a
  page lost its last breakpoint (harmless race).
- Reproduced with probe callout.c (guarded loop calling an off-page leaf + suspender): hack fires and
  the breakpoint is lost for good (hits=0).

## v13 (installed for run 22; diff msfs2024-v13-diag.diff)
- Trampoline fault on a bp page: open the page for this thread only (sw_steps entry, flag
  sw_rescue_pending) instead of the hack; the suspension then reaches usr1_handler with the real
  context, and after wait_suspend sw_rescue_resume closes the page and raises/emulates from that
  context. Any other handler entry closes it too. callout 1 ms: MATCH, hits=1, no hack, 0 non-game
  rips (0 ms storm: correct but slow, 950k suspends for 2000 calls).
- v12's returning-context search removed (r8 at that point is not a ucontext).
- Full suite as before.

## Run 22 (v13): furthest yet; dies on a stack-limit check (2026-12-02 ~15:55)
- No main-thread unguard: 6+ trampoline rescues, each round fully emulated (1369213). Protection bursts
  alternate with long set-1 stretches (one of 4979 per-frame hits); ~700 rounds; splash screen.
- End: access violation in the main thread (rip 0x1427f3edd reading 0x143236425ee6, rbx = E_FAIL,
  rsp 0x19ebab60) on a fiber stack 0x19ebc000-0x19ec0000 per the TEB; Wine's dispatcher:
  "invalid frame 19EBAB60 (19EBC000-19EC0000)", "Exception frame is not in stack limits" -> killed.
- Cause: ROSETTA_STACK_PRECOMMIT commits program-built stacks whole, so no guard faults happen and
  StackLimit never moves down (Windows moves it on every growth); handler frames below the initial
  commit are rejected. On Windows the AV would have reached the game's handlers.
- Also: precommitted pages kept the reservation's protection (a PAGE_NOACCESS reserve gave committed
  no-access pages: deep recursion faults forever).

## v14 (installed for run 23; diff msfs2024-v14-diag.diff, now also touches thread.c)
- rosetta_commit_stack: pages committed read/write (bottom guard RW|GUARD), as a grown stack's are.
- rosetta_lower_stack_limit: an exception frame (virtual_setup_exception) or a raised exception's rsp
  (NtRaiseException, first chance) under StackLimit on a committed page of the thread's stack moves
  StackLimit to the bottom of the committed stack (dispatcher and unwinder run deeper still).
- Probe pstk.cpp (game-style stack: reserve, commit 16K top, guard below; TEB switched to it; recurse
  50K deep; AV resumed by a VEH; C++ throw caught at the bottom): v13 reproduces run 22's message
  exactly; v14 passes (NOACCESS and READWRITE reserve). Full suite unchanged.

## Run 23 (v14), 2026-12-02 16:16
- v14 works: the AV at 0x1427f3edd (same rip as run 22, rsp 0x2697ab60 = same fiber-stack offset as run 22's
  0x19ebab60, rbx = 0x80004005 E_FAIL) now dispatches: "stack limit 0x2697c000 -> 0x26802000", both VEHs
  (0x14377c800, 0x14432adf0) and 14 frame handlers (0x1453bc5d4 x12, 0x1477fd998, 0x1477fda96 x2) decline it ->
  "Unhandled exception c0000005" -> process ends. So it is a real crash, not a dispatch artefact.
- Read address is garbage each run: 0x143236425ee6 (run 22), non-canonical 0xb24ddd31fcfb (run 23, r13 = addr-0x10).
- Deterministic: both runs crash after exactly 709 set-2 rounds (hits at 0x141f29c90). Just before: thread 012c plays
  the intro video (mfplat media_engine_SetLoop(1), AEV stubs), and the main thread hit the CW Hack 25719 exec fault
  twice at set-2 -> set-1 switches (harmless: page has no bps then; other threads too, 28 total).
- The old image dump tools (memdump.exe, fs-live.exe) are gone with an earlier scratchpad. v15 (thread.c only,
  msfs2024-v15-crashdump.diff) writes /tmp/msfsdiag/{crash,image,stack}-<pid>.* on an unhandled exception.

## Run 24 (v15 crash dump), 2026-12-02 16:27: the crash is a clobbered nonvolatile register
- Same crash (709 rounds, rip 0x1427f3edd). Dump in scratchpad dump24/ (image, stack, regs); img2pe.py makes it
  objdump-able. 0x1427f3df0 is a recursive stream parser: (*stream)->vtbl[3] = Read 4 bytes (index 49), then
  table = r14 = &std::vector<20-byte entries> (passed in rdx, kept in r14 through the recursion), reads entry[49]+0x10.
- The real table is at fiber-stack top-0x2d50 (0x1f47d2b0: begin 0x526bbe7d800, end +0x3fc = 51 entries: valid).
  The crashing level had r14 = top-0x2e00 (0x1f47d200; same offset in runs 22/23/24): garbage "vector" there.
- Saved-r14 slots in the 8 recursion frames: levels 1-7 entered with d2b0; level 7 called level 8 with d200.
  r14 is only set at entry (mov %rdx,%r14), so between level 7's entry and its (looping) call of level 8 a callee
  or something else returned r14 wrong. No exception was dispatched on 012c on that fiber before the crash.
  Suspects: a suspend/resume of 012c (protection thread) changing registers, or a callee (stream Read etc.).
- v16 adds MSFSDIAG "suspend (...) changed" logging of nonvolatile regs across wait_suspend (both branches).

## Run 25 (v16), 2026-12-02 ~16:40
- Same crash (709 rounds, r14 = fiber top-0x2e00 again). Zero "suspend changed" lines (>= 10 suspends of 012c
  while emulating, plus ordinary ones): suspend/resume does not change registers. Suspect now: something level 7
  calls. v17: one log line per distinct emulated stretch (entry -> exit, stack, changed nonvolatiles), and the
  crash dump records 0x40 bytes at each register and 0x80 at the first qword there (objects + vtables).

## Run 26 (v17), 2026-12-02 ~16:50
- Same crash. No emulated stretch of 012c ran off its main stack (0x...-0x1a0000), none changed r14: the emulator
  is not running the parser. Stream rsi = game class (vtbl 0x14829c960, Read 0x1430bed60: buffered, refills via an
  inner stream at +0x40: Seek vtbl[5], Read vtbl[3]).
- v18: watch pages (~/.msfsdiag-watch, hex addresses; set to 1427f3000 and 1427f4000 = the parser's pages). Guarded
  with a phantom bp count so they run in the emulator; each call the emulator makes from them is recorded and its
  return checked for changed nonvolatiles: "MSFSDIAG call from X to Y (rsp) came back with r14 a->b". probe watch.c.
  REMOVE ~/.msfsdiag-watch when done (it applies to every Wine process on this runner build).

## Run 27 (v18), 2026-12-02 ~17:00
- Same crash, no "came back" line, but v18's 512-entry ring lost long-lived calls (level 7's calls span the whole
  level-8 subtree). The parser runs on several fibers (first seen on stack 0x34edc000-0x34ee0000; crash on 0x1827....).
- v19: outstanding calls in a 2^18 table keyed by the return-address slot, checked at every emulated instruction.
  watch.c now also has a long-running clobbering call (5000 calls back into the page); both bad calls are named.

## Run 28 (v19), 2026-12-02 ~17:10: the parser's own frame is overwritten
- "call from 0x1427f4063 to 0x1427f3df0 (rsp 0x25abb040) came back with r14 0x25abd2b0->0x25abd200": the level-8
  recursion returned r14 wrong, while none of ITS calls came back changed. Its epilogue pops r14 from its frame
  (add 0x498; pop r15; pop r14...), slot = 0x25abb000 = the first qword of the game's own guard page for this fiber
  stack (top 0x25ac0000, 16K committed, guard alloc 0x25abb000; ROSETTA_STACK_PRECOMMIT made it plain RW). So the
  saved slot was overwritten while level 8 ran, with top-0x2e00 (an rsp of the outer function's callee frames).
- Game has no Windows fiber imports (own switch + own VirtualAlloc'd stacks, 1.5 MB each, guard at top-0x5000).
  Stack allocated once at startup, not freed. Theories: two fibers on one stack / double resume; something writing
  the guard page base.
- v20: emulator records saved-register pushes on watched pages and verifies them at each watched return:
  "saved register at S (pushed at P) a -> b, noticed when the call from X to Y returned".
- Run 29 (v20) wasted: saved-slot check fired on the protection's obfuscated code on bp pages (dead slots below rsp), used up the log cap. v21: record pushes on watch pages only; verify live slots of the current stack only (drop those below rsp).

## Run 30 (v21), 2026-12-02 ~17:20: the overwrite happens during one virtual call
- "saved register at 0x14d4b000 (pushed at 0x1427f3df9 = level 8's push r14) 0x14d4d2b0 -> 0x14d4d200, noticed when
  the call from 0x1427f4561 to 0x147878050 returned (rsp 0x14d4a680)". 0x1427f4561 is in a deeper level (level 9):
  obj = [rsp+0x70], (*obj)->vtbl[0x70/8](obj, newobj+0xc, stream, [rsp+0x50], r13, newobj2+0x10) through the CFG
  dispatcher 0x147878050 (jmp rax). Write target is 2 frames up on the stack page above.
- v22: watch-file line "trap <callsite>": during that call, the stack page with the caller chain's nearest saved
  register above is read-only (emulator refuses to write it too); first write logs rip, regs, image addresses on the
  writer's stack, then the write goes through. Game watch file: 1427f3000, 1427f4000, trap 1427f4561.

## Run 31 (v22): the writer is the game's MSVC __chkstk -> ROOT CAUSE; fix v23 (2026-12-02 ~17:40)
- Write trap: "trap page 0x1d81b000 WRITE at 0x1d81b000 by rip 0x1453bcc47" (thread 012c, during the virtual
  call at 0x1427f4561 -> 0x142804e90, whose alloca calls __chkstk at 0x142804f1b).
- 0x1453bcc10 = MSVC x64 __chkstk: if new rsp < gs:[0x10] (TEB StackLimit), write byte 0 at each page
  from StackLimit-0x1000 down to the new rsp. ROSETTA_STACK_PRECOMMIT leaves StackLimit where the game set
  it (top-0x4000, its first commit), while the stack has long grown below it without guard faults, so the
  probes zero byte 0 of every live page in between: the parser's saved r14 low byte -> AV at 0x1427f3edd.
- The game's own fiber switch (0x143f46b36): saves TEB StackBase/StackLimit/DeallocationStack/0x1748 into
  the outgoing record (+0x10/+0x18/+0x20/+0x28) and loads the incoming one. Fiber records are built at
  0x143ebf1fd (record at top-0x80, StackLimit = the return value of its MEM_COMMIT of the top 16 KB,
  StackBase = top, DeallocationStack = reservation base, rsp = top-0x190, entry 0x143ec0330).
- Tried first (scratchpad/mach/mexc*.c, native x86_64 under Rosetta): a Mach exception port that absorbs
  the guard fault in-kernel, so real guard-page growth could come back. Works only when the fault is on
  the first instruction of a fused push group; faults deeper in a group never reach any task or thread
  exception port (Rosetta takes them itself and dies). Dead end: precommit stays.
- v23 (virtual.c, diff msfs2024-v23-stacklimit.diff): every stack committed up front is registered under
  the StackLimit the program set (guard + page); a watcher pthread (all signals blocked, started at the
  first precommit) walks teb_list every 250 us and CASes a TEB StackLimit equal to a registered value to
  that stack's bottom (base + 2 pages), after checking the view and its bottom guard; exception dispatch
  does the same for its own thread. The game's switch then saves the lowered value into the fiber record.
  Value-keyed CAS = safe against a switch in progress.
- Probe chk.c (copied here): game-style stack + record + switch + MSVC-style __chkstk, 220 KB recursion
  with canaries. v22: 47 of 401 frames damaged. v23: 0 damaged with >= 1 ms on the fiber before going
  deep; still 47 when it goes deep immediately (the watcher has not looked yet): a residual window of up
  to one watcher tick after a fiber first runs.
- Regression probes on v23 pass: pstk, pstk_rw, cstk, crec, tea, multibp, straddle, emu, wpm, callout
  (2000 calls under the suspend storm: MATCH, 29 s; it is that slow on v18 too, 20000 calls just time out).
- ~/.msfsdiag-watch deleted. Game runner ntdll = v23diag, sha 7e50104fcc6d8a93.

## Run 32 (v23): same crash, same place (~742 protection rounds); the game recycles fibers (2026-12-02 ~18:00)
- Crash identical (AV 0x1427f3edd, r14 low byte zeroed by __chkstk probes). Fiber stack 0xe3850000-0xe39d0000;
  its record (top-0x80) holds StackLimit top-0x1000: a recycled fiber.
- The game's fiber recycling (0x143ebf989..0x143ebfa0b): if record.StackBase - record.StackLimit > 0x3fa0
  (the fiber grew), decommit [DeallocationStack, page under saved rsp - page), PAGE_GUARD that page, and
  record.StackLimit = guard + page. So lowering StackLimit (v23) makes the game shrink and reset the record
  every reuse, and a fiber handed straight to a deep job (the parser) beats the watcher: deterministic.
- v24 (diff msfs2024-v24-stacktrap.diff): the program's own guard page stays a guard (trap) under the stack
  committed up front; a fault on it lowers StackLimit to the bottom at once (grow_thread_stack) and opens it;
  the watcher opens it when it lowers the limit; a fault racing the watcher's open returns success.
  chk wait 0: 0 damaged (trap fires). BUT cstk (8-push prologues) dies with the Rosetta EmulateForward error
  in round 2: a trap fault inside a fused push run is fatal, as the original page-by-page growth was.
  Game runner = v24diag (sha e986b5a812b55d5b) for one experiment: does the parser's trap fault survive,
  and how many trap faults happen over a session.
- Options if v24 dies: game-aware fixing of the saved limit in the fiber record (pattern StackBase/StackLimit
  at the stack top), or FEX (precise faults, no precommit needed).

## Pivot to FEX (2026-12-02 ~20:50)
- Steam tool switched (by the user) to notproton-fex-41303 ("CrossOver 2026 11 11-ARM64 - FEX"): the same
  crossover-27.0.0.41303-fex runner, arm64 Wine + FEX (ARM64EC). The prefix was accepted as is (no rebuild).
  Rosetta prefix kept as an APFS clone: steamapps/compatdata/2537590.rosetta-snapshot-20261202.
- Run 33 (FEX): startup, protection and Steam init fine; then "Shader Model 6.7 is not supported by this
  device! Maximum Shader Model supported is 6.2" (D3DMetal is Rosetta-only in CrossOver; D3D12 fell back to
  Wine's vkd3d) and a clean exit after 45 s.
- Removed from the game folder: the msfs-hwbp amd_ags proxy (kept as amd_ags_x64.dll.msfs-hwbp-proxy; the
  original is back as amd_ags_x64.dll).
- Installed (Highball's builds, checksums verified): renderers-arm64-20261031T230303Z-manual vkd3d set
  (d3d12, d3d12core, dxgi, d3d11, d3d10core; ARM64EC) into the game folder; moltenvk-arm64-1.4.2 r3
  (libMoltenVK sha 40086d259c66ecde) into launchers/2537590/runner/lib/aarch64, which is now a local folder of
  links to the shared one (the shared link kept as aarch64.shared-link). A NotProton re-clone undoes that.
- Launch options per Highball's recipe: WINEDLLOVERRIDES d3d12,d3d12core,dxgi,d3d11,d3d10core=n,b;
  VKD3D_FEATURE_LEVEL=12_1 VKD3D_SHADER_MODEL=6_7 VKD3D_CONFIG=force_native_fp16,no_staggered_submit
  HB_MVK_TEXTURE_2D_AS_ARRAY=1 HB_MVK_NO_LOSSLESS=1 DXVK_CONFIG=dxgi.maxVideoMemoryBudget=<0.375 x RAM MB>.

## Run 34 (FEX, vkd3d-proton attempt 1) - 2026-12-02 21:05
- Highball's renderer DLLs carry the "Wine builtin DLL" marker. Copied into the game folder, Wine maps them
  to its own system builtins (log shows the S:\ path but Wine's d3d12 pulled in libvkd3d-1.dll and Wine's
  dxgi pulled in wined3d), so the game got Wine's vkd3d again (Vulkan 1.1 device, 22 extensions). Exit 0 after 58 s.
- Fix: Highball's vkd3d set (d3d12, d3d12core, dxgi, d3d11, d3d10core) now replaces the files in the game's
  runner clone, launchers/2537590/runner/lib/wine/aarch64-windows (real copies, link count 1; the shared runner
  is untouched, sha of its d3d12.dll 257769912e3e1503). Wine's originals are in
  launchers/2537590/wine-d3d-orig-aarch64-windows/. The game-folder copies were removed (folder back to stock).
- Caveat: the clone is re-made when the shared runner's stamp changes, which would undo this.

## Run 35 (FEX, Highball vkd3d-proton + DXVK dxgi from the runner clone) - 2026-12-02
- Highball's set loaded (no libvkd3d/wined3d). DXVK dxgi init: MoltenVK lacks shaderCullDistance,
  depthClipEnable, robustBufferAccess2, nullDescriptor -> "No adapters found" -> "Failed to initialize DXVK",
  then the game read a null pointer (+0x28) in dxgi.dll (rva 0x7bb9) right after SteamAPI init.
- Highball's DXVK patch 0003 adds DXVK_RELAX_FEATURES=1 for exactly this; run 36 adds it to the launch options.

## Run 36 (DXVK_RELAX_FEATURES=1) - 2026-12-02
- DXVK accepted the M5 Pro (warnings only). vkd3d-proton then died in device init:
  "err:vulkan:vkGetPhysicalDeviceProperties2 Exception 0xc0000005 in Unix call", game exit status 3.
- Reproduced outside the game (scratchpad vkp/d3d12dev.exe in a scratch FEX prefix with the game's runner clone).
  lldb can't attach: CrossOver's loader has a 0x170000000 __PAGEZERO, which macOS only allows with the restricted
  com.apple.developer.cross-architecture-support entitlement, so an ad-hoc get-task-allow copy is SIGKILLed.
- Cause (CrossOver 41303 winevulkan, generated thunks): convert_VkPhysicalDeviceLayeredApiPropertiesKHR_win64_to_host
  allocates the host VkPhysicalDeviceLayeredApiVulkanPropertiesKHR and sets only sType/pNext; its embedded
  VkPhysicalDeviceProperties2 `properties` (sType/pNext) is left uninitialized, so the driver/host_to_win64 walk a
  garbage pNext. vkd3d-proton chains exactly that (maintenance7 layered-API query with a DRIVER_PROPERTIES under it).
  A probe with the same chain shows the nested driver properties never reach the app (driver name empty).
- Workaround, no build: VKD3D_DISABLE_EXTENSIONS=VK_KHR_maintenance7. With it D3D12CreateDevice succeeds and
  CheckFeatureSupport reports Shader Model 6.7 (0x67).
- Proper fix later: winevulkan (make_vulkan) should convert the embedded Properties2 of LayeredApiVulkanProperties
  (an engine patch for both runners).

## Run 37 (VKD3D_DISABLE_EXTENSIONS=VK_KHR_maintenance7) - 2026-12-02 21:25
- First real render path on FEX: D3D12 device (28 exts), swapchain 1512x982 x3, PSOs built, 40 frames.
- Then the game's own reporter: Msg="FiberError" at 42 s, FrameCount=40, state BOOT/BOOT_INIT, int3 at
  exe+0x3e95f21 (same as Rosetta runs 1-5). That was the protection tearing the engine down after its
  execute-hardware-breakpoint redirect never fired.
- Probes on the FEX runner (scratchpad vkp/hwbp.exe, multibp.exe): execute breakpoints set through Dr0/Dr7 never
  fire (0 single-steps, 0 redirects); trap flag works. CrossOver's FEX (xtajit64.dll, FEX-2604-1187-g750178b) has
  no x86 debug registers.
- Highball has the fix: highball-engine fex/patches/0017 (DR0-3/6/7 per thread, instruction bps end a block and
  fault there; 80 KB) + patches-arm64/0029-ntdll-arm64ec-x64-debug-registers (25 KB), on FEX 2610 / Wine 11.18.
  Also relevant for MSFS: FEX 0018 (TSO in every thread on macOS), 0022 + Wine 0043 (GuestProtection: a program
  sees its own page protection), 0019-0023/0033 (SMC perf switches for the protection's decrypt-run-encrypt code).
  License LGPL-2.1. Arm64 engine release asset: engine-arm64-wine-11.18-20261108T132317Z-spatial-0056-0057.tar.gz
  (403 MB).

## Highball's FEX dropped into CrossOver 41303 (scratch runner only) - 2026-12-02 ~21:35
- Downloaded highball-engine release engine-arm64-wine-11.18-20261108T132317Z-spatial-0056-0057.tar.gz (403 MB,
  sha OK) to scratchpad/hb-dl/engine. Its FEX: lib/wine/aarch64-windows/xtajit64.dll (5.6 MB, builtin-marked,
  exports KeepX64DebugRegisters) + aarch64-unix/libarm64ecfex.so. CrossOver's ntdll loads C:\windows\system32\xtajit64.dll
  unless HKLM\Software\Microsoft\Wow64\amd64 names another (loader.c load_arm64ec_module), so a file swap is enough.
- In scratchpad/vkp/runner (an APFS clone of the game's runner; the game's own runner is untouched):
  it runs (many "HACK: write fault on a w|x page" fixmes from its JIT), D3D12 probe OK (SM 6.7, with the
  maintenance7 workaround), but hwbp/multibp still 0 hits: CrossOver's ntdll drops Dr0-Dr7 in the ARM64EC context
  conversion and on the arm64 Unix side, as Highball's Wine 0029 describes. FEX 0017 alone can't help.
- So the fix needs Wine-side work in CrossOver's arm64 ntdll: Highball patches-arm64/0029 (signal_arm64ec.c
  NtSetContextThread/NtContinue/NtGetContextThread carry Dr in Bvr[0-5] via KeepX64DebugRegisters; unix
  signal_arm64.c keeps them per thread and hands them to the emulator through the suspend doorbell; unwind.h;
  server/thread.c) and probably 0027 (x64 state through context), which FEX 0003/0017 pair with.
  Toolchain for the PE side exists (~/.local/cxge/toolchains/llvm-mingw has arm64ec-w64-mingw32-*).

## Porting Highball's ARM64EC ntdll patches into CrossOver 41303 (scratch) - 2026-12-02 ~21:45
- Tree: scratchpad/eng/tree-arm64 = APFS clone of engine/.build/tree-27.0.0.41303-ntdll-arm64 (pristine 41303 +
  MacGameFix NTDLL_ARM64 series), plus highball-engine patches-arm64 0027, 0028, 0029, 0042, 0043 (all apply
  cleanly in that order; 0029 needs 0027+0028). Build: scratchpad/eng/build-arm64 (build.sh's configure flags,
  aarch64,arm64ec), make dlls/ntdll/all.
- 0029's server/thread.c hunk (system_flags=0 off x86) is for cross-thread Get/SetContext of debug registers; the
  runner's wineserver-arm64 is shared (bin is a symlink), so it is left out for now (the game sets its own thread's).
- Note: the FEX runner's aarch64-unix/ntdll.so is ad hoc signed (not CodeWeavers') and lacks MacGameFix's 0037
  (WINE_TCP_NOOPT): an older MacGameFix/NotProton build. ntdll.dll there is CrossOver's.
- Highball's MSFS recipe: highball-db recipes/games/microsoft-flight-simulator-2024.json. Engine arm64-wine11.18-r6
  (Wine 11.18 + 25 arm64 patches, FEX 2610 + fex 0001-0023). Env: VKD3D_FEATURE_LEVEL=12_1 VKD3D_SHADER_MODEL=6_7
  VKD3D_CONFIG=force_native_fp16,no_staggered_submit HB_MVK_TEXTURE_2D_AS_ARRAY=1 DXVK_CONFIG=dxgi.maxVideoMemoryBudget=
  (0.375*mem) HB_MVK_NO_LOSSLESS=1 HB_FEX_SMC_SKIP_SAME=1 HB_FEX_SMC_RETIRE=1 HB_FEX_SMC_HOT_MAXINST=64
  HB_FEX_VM_FASTPATH=1 HB_FEX_SMC_DEFER_CALLRET=1 FEX_DYNAMICL1CACHE=0; overlay dlls disabled. ~7 min to start screen.

## Debug registers working on FEX (scratch probes) and installed for run 38 - 2026-12-02 ~22:05
- Trap: the prefix's system32\xtajit64.dll is a REAL copy of CrossOver's FEX (4.2 MB, sha b0dedf9b...), and Wine
  loads that one, so a FEX swap must also replace pfx/drive_c/windows/system32/xtajit64.dll. (The first "Highball FEX"
  test ran CrossOver's FEX; its hwbp=0 result says nothing about Highball's.)
- With Highball's FEX in the prefix + scratch ntdll (MacGameFix NTDLL_ARM64 tree + Highball 0027 0028 0029 0042 0043):
  hwbp target(1)=1001 redirected=1; multibp 0 1 0 / 1 0 0 / 1 1 0; Dr0/Dr7 read back (dr7=401); d3d12dev SM 6.7.
  ntdll binds KeepX64DebugRegisters only from Highball's FEX (CrossOver's lacks it -> registers ignored, as before).
- Installed (MSFS only): launchers/2537590/runner/lib/wine/aarch64-windows/{ntdll.dll 283a2c1f, xtajit64.dll a6e116bc},
  aarch64-unix/{ntdll.so 73518dda, libarm64ecfex.so dd84f0c5} and compatdata/2537590/pfx/drive_c/windows/system32/
  xtajit64.dll (a6e116bc). Originals in launchers/2537590/fex-ntdll-orig/. Shared runner untouched (ntdll.so 91cf211e).
- Builds: scratchpad/eng/out-arm64/ (stripped, rpath, ad hoc). Tree scratchpad/eng/tree-arm64, build eng/build-arm64.

## Run 38 (patched ntdll + Highball FEX) - 2026-12-02 ~21:49
- Exit status 1 after 28 s, before the game rendered: the Steam bridge (steam.exe, 0024) logged Valve's
  "processpipe_any.cpp (248): Assertion Failed: OpenFileMapping returned NULL (errno=2)" and
  "err:steam:steam_client_init CreateSteamPipe failed"; the game then got "[S_API FAIL] SteamAPI_Init() failed;
  create pipe failed". Run 37 (CrossOver FEX) had SteamAPI_Init OK.
- Log: 320k lines in 28 s, all "fixme:virtual:virtual_handle_fault HACK: exec/write fault" (game 287k, bridge 31k):
  Highball's FEX writes its code buffers under W^X without MAP_JIT (Highball's Wine 0052 HB_FEX_MAPJIT=1 avoids it;
  their README: "two host faults per translation" otherwise). CrossOver logs a FIXME per fault. Likely the bridge's
  pipe failure is a timing casualty of that; next run adds fixme-virtual to WINEDEBUG. If the pipe still fails,
  A/B with CrossOver's FEX (ntdll kept) to see which piece breaks Steam.

## Run 39 and where it stops for the night - 2026-12-02 ~22:20
- Run 39 (fixme-virtual): 517-line log, same Steam bridge failure (CreateSteamPipe failed, OpenFileMapping errno=2),
  so not a timing casualty. NotProton's bridge overlay for this runner (bridge/wine/27.0.0.41303-fex/aarch64-windows/
  ntdll.dll) is CodeWeavers' signed ntdll.dll (453e83c2...), i.e. what I replaced; strings differ only in
  signatures/build paths.
- State left for run 40 (A/B, not yet launched): MSFS runner clone has MY ntdll pair (dll 283a2c1f, so 73518dda) and
  CrossOver's FEX again (lib + prefix system32 xtajit64.dll b0dedf9b, libarm64ecfex.so original). Launch options as run 39.
  Steam OK -> Highball's FEX breaks the bridge; Steam fails -> my ntdll does (bisect 0027/0028/0029/0042/0043).
  To go fully back to run 37's state: copy launchers/2537590/fex-ntdll-orig/aarch64-{windows,unix}/ntdll.* back.
- NotProton-side candidates found so far (for its author, not done):
  1. A FEX swap must replace the prefix's real system32\xtajit64.dll copy, not just the runner's.
  2. Builtin-marked renderer DLLs (Highball's vkd3d-proton/DXVK) in a game folder are replaced by Wine's own; they
     must go in the runner's lib/wine/<arch>-windows (a per-game renderer variant).
  3. CrossOver 41303 winevulkan bug (LayeredApiVulkanProperties' embedded Properties2 not converted) crashes
     vkd3d-proton device creation; VKD3D_DISABLE_EXTENSIONS=VK_KHR_maintenance7 avoids it (Highball's fix: their
     Wine patch 0032-winevulkan-layered-api-properties).
  4. HB_*/FEX switches pass through with game_runner set (whole env inherited).

## Fresh start on NotProton 1.2.9 - 2026-12-03 ~11:45
- NotProton 1.2.9 (installed 09:24) changed the shared 41303-fex runner: new lsteamclient.so, and aarch64-unix/ntdll.so
  is now CodeWeavers' signed original (c993e85a, Nov 10). CORRECTION: the "original" ntdll.so backed up in
  fex-ntdll-orig (91cf211e, ad-hoc, Nov 14) was a MacGameFix engine build, not CodeWeavers'. Runs 37-39 used it.
- The run 40 runner copy is set aside at launchers/2537590/runner-run40-set-aside (my ntdll pair, Highball renderers,
  Highball MoltenVK in lib/aarch64). NotProton will clone a fresh runner at the next launch.
- Checked stock: prefix system32 xtajit64.dll b0dedf9b (CrossOver's), prefix d3d12/dxgi are Wine placeholders;
  game folder amd_ags_x64.dll is AMD's real one; amd_ags_x64.dll.msfs-hwbp-proxy is the parked probe (not loaded).
- Run 41 = stock baseline (no renderer swap): does Steam start on the 1.2.9 bridge? Expected to stop at the
  "Shader Model 6.7 ... maximum 6.2" message as run 33 did. Then add Highball renderers + MoltenVK (run 42),
  then debug registers (my ntdll + Highball FEX).
- D3D12Core shadowing (from the RE report): on Rosetta + D3DMetal (runs 11-16) Wine always loaded
  system32\d3d12core.dll (builtin); the game's own D3D12\D3D12Core.dll was never loaded. Confirm on vkd3d in run 42.
- Review of ~/Workspace/MacGameFix-notes/msfs2024-reverse-engineering.md: its "no anti-tamper" and "tiled resources
  tier 0 on D3DMetal 4.0b3" conclusions are contradicted by measurements here (protection's hardware breakpoints,
  runs 11-32; smprobe measured tiled tier 2 on 4.0b3).

## Run 41 (stock baseline on NotProton 1.2.9) - 2026-12-03 11:31
- NotProton cloned a fresh runner. SteamAPI_Init OK, no pipe error; the game went on to D3D (stock Wine vkd3d,
  SM 6.2) and showed the same refusal as run 33. Exit 0, "healthy after 208s".
- So the Steam bridge works on 1.2.9 with stock ntdll + CrossOver FEX; runs 38/39's pipe failure came from my ntdll
  pair or Highball's FEX (or their mix with the old bridge). Re-test each on its own later.
- Side note for the RE report: AsoboReport-RunningSession.txt names KittyHawkx64_Steam_PCSUB.pdb with GUID
  5B9D03133601044DB97F42F8AEE954E6, so the exe does carry a PDB reference somewhere.

## Run 42 setup (= run 37's stack on 1.2.9) - 2026-12-03
- Fresh clone + Highball renderers (d3d12 3c062a69, d3d12core ef4fa1e1, dxgi ba660deb, d3d11 ed664a7c,
  d3d10core 0bf40cc4) + Highball libMoltenVK (0207b38c) in lib/aarch64 (a real copy of the shared dir; the
  link is kept as lib/aarch64.shared-link). ntdll pair and FEX are stock (453e83c2 / c993e85a / b0dedf9b).
  .stamp untouched, so NotProton keeps this copy.
- Expected: renders, then FiberError (no debug registers on CrossOver's FEX). Also check loaddll for which
  d3d12core loads (runner's vs the game's D3D12\D3D12Core.dll).

## Run 42 (Highball renderers + MoltenVK, stock ntdll + CrossOver FEX, NotProton 1.2.9) - 2026-12-03 11:39
- SteamAPI_Init OK. vkd3d-proton device (28 exts) + DXVK D3D11 device, swapchain 1512x982, 45 frames, BOOT_INIT.
- Loaded C:\windows\system32\d3d12core.dll (the runner's, builtin); the game's D3D12\D3D12Core.dll was NOT loaded.
  So the RE report's "Agility D3D12Core shadowing" question is settled: no shadowing, on vkd3d or D3DMetal.
- Crash at 42.3 s: game's handler, Msg="WinMain", SEH 0xC0000005, callstack RVAs 0x4ee523e <- 0x4ee9de7 <-
  0x44e9431 <- 0x44b5ab8 <- 0x44b5d48; then loader-lock timeouts (crash thread holds it), exit status 5.
  Run 37 died at the same point (42 s, frame 40) with FiberError/int3 instead.
- The bytes at 0x4ee523e and 0x4ee9de7 in the exe on disk are not valid code (random-looking: encrypted). The
  crash is inside code the protection decrypts at run time. Supports: protection is present (contra the RE
  report) and this is the same no-debug-registers failure, landing in a different place.
- Next: run 43 = my ntdll pair + CrossOver FEX (the Steam A/B), then Highball FEX on top.

## Why Steam broke in runs 38/39, and run 43's build - 2026-12-03 ~11:55
- ROOT CAUSE: the runner's aarch64-windows/ntdll.dll is NotProton's Steam-bridge-patched copy (sha256 c000c190...,
  = NotProton's pinned FEX41303_PATCHED_AARCH64; clean CrossOver is 3c2d6459...). My build replaced it, dropping the
  bridge detour -> "CreateSteamPipe failed". (Earlier notes calling 453e83c2 "CodeWeavers' signed ntdll" were wrong.)
- Fix: NotProton's own patcher (ntdll-patch: resolve.py, build64.sh, apply.py; copied to scratch np-patch, run with
  capstone 5.0.9 in scratch venv-cap) applied to my build: both hooks found (0x486ec, 0xa7fec), payload at 0x102dc0.
  Check: the same tools on the clean dll give a payload that differs from the shipped one only by compiler choices
  (clang 23.1.6; detour sources identical between v1.2.9 and HEAD).
- Run 43 ntdll: Highball 0027 0028 0029 0042 0043 + 0033 (free-area search) 0039 (VM counters) 0041 (unhandled-
  exception x64 state), on MacGameFix's arm64 ntdll tree. 0048/0052 (W^X) need hand-porting; deferred to the
  Highball FEX step. Installed: ntdll.dll 94da5219 (bridge-patched), ntdll.so 5df0476f; FEX still CrossOver's.
  1.2.9 originals saved in launchers/2537590/np129-orig/. Files + diff in msfs2024-backup-fex-20261202/builds-43
  and ntdll-arm64-highball-port-43.diff.
- Expected run 43: Steam OK; FiberError/AV still (CrossOver's FEX ignores debug registers). Watch AllocatedMem in
  the crash report (0039 should bring it from ~650 GB to the real footprint).

## Run 43 result + run 44 setup - 2026-12-03 ~11:53
- Run 43: SteamAPI_Init OK (bridge-patched build works), vkd3d + DXVK devices, swapchain. FiberError, int3 at
  0x143E95F21, FrameCount 40, TimeSpentRunningMs 1918, exit 3. Callstack 0x432880e <- 0x432700c <- 0x43292a1 <-
  0x432622f <- 0x432a8ef <- 0x3e95f21. 0039 works: AllocatedMem 1.73 GB, SwapFile 400 MB (was ~650 GB each).
- Run 44: + Highball FEX (xtajit64.dll a6e116bc in runner AND prefix system32, libarm64ecfex.so dd84f0c5).
  W^X faults expected (no 0052 yet); launch options keep fixme-virtual off.

## Run 44 (my bridge-patched ntdll + Highball FEX) - 2026-12-03 ~11:54: PAST THE PROTECTION
- SteamAPI_Init OK, vkd3d device, swapchain; no FiberError. Reached MainState:BOOT SubState:BOOT_PRESSSTART,
  loaded/saved settings, 9647 frames in 192 s (~50 fps), ~300% CPU, 5.4 GB. The game's own UI appeared
  ("Your last session ended unexpectedly", Continue / Safe Mode), MTL HUD 300 fps.
- Then stuck: spinner frozen, Continue click does nothing; FrameCount 9647 -> 9987 between 192 s and 361 s
  (~2 fps of game frames), AsoboReport-RunningSession Where="HangDetector".
- Log: 4x DXVK "Failed to create shared resource: VK_KHR_EXTERNAL_MEMORY_WIN32 not supported" + "D3D11: Failed to
  write shared resource info for a texture", alongside Media Foundation (mfplat) activity. That is exactly
  Highball Wine 0036 (win32u: Vulkan shared memory through Metal objects; "MSFS 2024 plays its boot and loading
  videos", "MSFS 2024's start screen"). Next: port 0036 (win32u.so).

## Run 45 setup: Highball 0036 (Vulkan shared memory through Metal objects) - 2026-12-03 ~12:06
- 15/16 hunks applied; the vkAllocateMemory hunk was ported by hand to CrossOver's layout (CrossOver switches on
  get_host_external_memory_type() for the import; the Metal branch now goes first). Diffs in builds-45/.
- Built in a second build dir (eng/build-arm64-gfx) configured like MacGameFix build.sh's win32u recipe:
  --with-freetype --with-vulkan, FreeType headers from Homebrew (CrossOver's freetype sources not on disk; FT is
  dlopened by soname), libMoltenVK/libfreetype from the runner for configure's link tests, Homebrew bison.
  The ntdll-only build dir (build-arm64) is configured --without-freetype/--without-vulkan: never ship its
  win32u.so. Checked: same linked libs and exports as CrossOver's win32u.so/winemac.so.
- Installed: win32u.so 923973cf, winemac.so a48f197c (1.2.9 originals 4d400be5/a4f8c87f in np129-orig/).
  Everything else as run 44 (bridge-patched ntdll, Highball FEX, renderers, MoltenVK).
- Expect: no "Failed to create shared resource" from DXVK; start-screen video plays; Continue works.

## Run 45 (+ 0036) - 2026-12-03 ~12:17: START-SCREEN VIDEO PLAYS, PACKAGES ACTIVATING
- Background video plays, Continue works, "Activating packages" moving (8% at 12:19, ~15% a few minutes later).
  60 fps, GPU 1 ms (MTL HUD, Direct). At 10 min: ~300% CPU, 7.4 GB RSS, vkd3d-proton compiling PSOs and
  flushing its pipeline disk cache. No shared-resource errors.
- Video shows vertical blue stripes every 16 px and a blue/yellow tint (screenshots on the Desktop,
  2026-12-03 12.19.19 / 12.19.25). Exactly Highball 0037: Wine's ARM64EC swscale yuv2rgb_neon.S keeps blue sums
  in v10/v11, which the bgra/argb/gbrp layouts overwrite before narrowing. Present unpatched in CrossOver 41303.
  The game loads msvproc.dll and winedmo.dll (builtin); only msvproc and colorcnv call swscale.
- Still asks for the Xbox sign-in at every launch: Highball 0034 (CredEnumerateW forgives ERROR_NOT_FOUND from
  the Keychain search; XAL's "Xbl|DeviceKey*" lookups fail with 1168 and it makes a new device key every boot).

## Run 46 setup: Highball 0037 + 0034 - built 2026-12-03 ~12:35, INSTALLED ~12:50
- Both applied cleanly to eng/tree-arm64 (backups *.pre0037, *.pre0034). Built in build-arm64-gfx
  (aarch64+arm64ec, bundled PE ffmpeg), debug stripped: msvproc 3ce1ee29, colorcnv fa942583, advapi32 c3b2a458
  (all ARM64X). Copies + patches + install-run46.sh in msfs2024-backup-fex-20261202/builds-46/.
- install-run46.sh replaces the three in the runner (lib/wine/aarch64-windows) AND the prefix system32, keeping
  originals in launchers/2537590/np129-orig/ (pfx copies in np129-orig/pfx-system32/). Run only with the game quit.
- Expect: clean video colours, no stripes; after one more sign-in, the next launch should not ask again.
- Run 45 end: reached the MAIN MENU; user quit there, game exited status 0, session healthy at 797 s.
- Review before install (2026-12-03):
  - 0037: checked every compute_rgb call (argb, rgba, abgr, bgra, rgb24, bgr24, gbrp). Sources are v10-v15,
    destinations v4-v11; after the reorder no destination is written before its source is read. Zero cost (same
    six instructions, reordered). RISK LEFT: every other arm64ec swscale .S (hscale 558 changed lines, output
    195, input 136, rgb2rgb 128, range_convert 102) was hand-renamed off v16-v31 the same way, and Highball only
    verified unscaled YUV->BGRA against the C path. If run 46 still shows artefacts (esp. on scaled video), the
    next step is a NEON-vs-C harness (av_force_cpu_flags(0)) per function. msvproc uses sws_scale_frame.
  - 0034: both CredEnumerateW passes (count, fill) changed consistently; ERROR_NOT_FOUND still returned when the
    registry also has nothing. Pre-existing quirks it does not fix: mountmgr search_credentials returns the
    status of the LAST matching Keychain item, so one unreadable item after a good one reports NOT_FOUND and
    the good host results are now silently dropped (before: the whole call failed); no bound check if the
    Keychain grows between the count and fill passes; every CredEnumerateW walks the whole login Keychain twice
    (deprecated SecKeychainSearch API). None matter for XAL, whose creds are all in the registry.
  - Prefix already holds Xbl|DeviceKey + 8 Xbl token keys (Software\Wine\Credential Manager) from run 45,
    so run 46 may not ask for a sign-in at all.
- Installed: runner + pfx system32 msvproc 3ce1ee29, colorcnv fa942583, advapi32 c3b2a458; originals
  (7a12982a / 071b3c3a / 081dd637) in np129-orig/ and np129-orig/pfx-system32/. Monitor armed for run 46.

## Run 46 (+0037, +0034) - 2026-12-03 ~12:31: COLOURS FIXED, SIGN-IN KEPT
- Start-screen video clean (no stripes, right colours; Desktop screenshot 12.34.06). Xbl|DeviceKey not rewritten
  (registry timestamp from run 45's sign-in), so XAL found its key: 0034 works.
- 3x vkd3d "Failed to create Vulkan graphics pipeline, vr -3" in one thread within ~8 s: MoltenVK "Render pipeline
  compile failed ... Fragment input(s) user(locn10..20) mismatching vertex shader output type(s)" (SPIRV-Cross
  VS/FS interface types). Not fatal; watch whether something is missing on screen.
- Package activation (~5 min, user: low priority). Measured at 5 min: 260-390% CPU but 1/3 of CPU time is SYSTEM
  (20:10 total, 13:40 user); ~280k page faults/s (81M total), ~150k context switches/s. sample (probes/
  sample-run46-activating.txt): busy samples 27% _sigtramp/mprotect/mmap, 30% PE/JIT code, 16% AGX pipeline
  compile; the read() samples are idle threads in NtWaitForSingleObject (server pipe), not file I/O.
  Lead: the write-protect/SMC fault storm. Highball 0048/0052 (W^X, MAP_JIT; deferred, hunks failed) and the
  HB_FEX_SMC_* switches are the levers. Would speed everything, not just loading.
- FIRST FLIGHT LOADED (~12:45, free flight near Yosemite, sunrise, live weather works). Then "resource use exceeds
  GPU" warning ~15 s in and HangDetector: UnscaledDeltaTime 3.2 s/frame, ~64% CPU, RSS 29 GB.
  Cause: the game auto-picked Preset Ultra (UserCfg.opt: terrain/objects LoD 2.0, RT shadows, clouds Q3, ...).
  AsoboReport: memGpuKiB 30.4 GB vs VideoMemoryBudget 18 GB (DXVK/Highball config dxgi.maxVideoMemoryBudget=18432),
  memoryKiB peaked 50 GB (PeakAllocMem 51.3 GB) on a 48 GB machine. Heap 0 48 GiB, VK budget 37.44 GiB.
  Fix prepared: usercfg-low.py (this folder) sets {Graphics} to a Low profile (VR block untouched), backs up
  UserCfg.opt.ultra-<time>. Tested on a copy: 48 lines changed. Apply with the game quit.
- Run 46 ended 12:51: hung game sent SIGTERM (status 1), session healthy at 1211 s.
- 12:52: usercfg-low.py applied (48 lines; Preset Low, LoD 0.5, RT shadows off, ...). Backup:
  UserCfg.opt.ultra-20261203-125211 next to UserCfg.opt. Run 47 = same engine as run 46, Low preset.

## Run 47 (Low preset) - 2026-12-03 ~12:55-13:16: FIRST REAL FLIGHT (C172, KMMH / Crowley Lake)
- Flew, landed back at KMMH, quit normally (status 0). Screenshots Desktop 1.09.51 / 1.10.33 / 1.15.29 PM.
- 36-42 fps at Low (1512x982, FSR Balanced). Metal HUD: GPU 12-13 ms, frame interval 24-27 ms => CPU-bound,
  GPU is half idle. Game overlay: RdrThread 9-10.6 ms, CoherentGTUIThread 5-15 ms, Manipulators 11 ms; MainThread
  hidden behind the Metal HUD. Memory fine: AllocatedMem 20.5/49 GB, GPUMem 3.3/18.4 GB, Physical 9.3 GB.
  Game normalised Low itself (terrain LoD 0.25, texture Q3).
- The game's GPU timing is broken: "Graphics Queue 14240 ms / med=18446743...", "Async Compute Queue
  18446744027136 ms" = 2^64 ns, i.e. end timestamp < start (wrapped). So "Limited by Graphics Queue" is a false
  verdict. D3D12 timestamp queries through vkd3d-proton -> MoltenVK (Metal timestamps) give end<start or zeros.
  If the game's dynamic LOD/scaling uses GPU time, this may also be keeping scenery minimal. Worth a look.
- For comparison, Highball's recipe: 22-25 fps parked / 19-21 rolling on a base M4 at Medium. Hardware TSO is
  already used (Highball FEX 0018), so TSO relaxation is not a lever here.
- Optimisation candidates, cheapest first:
  1. Logging: WINEDEBUG=err+all,+loaddll,+debugstr (log 17 MB/run) and MoltenVK warn spam (mvk-warn per
     pipeline, hb-pool-guard) -> WINEDEBUG=-all + MVK_CONFIG_LOG_LEVEL=1 for perf runs.
  2. Sample the CPU in flight (per-thread: main, render, Coherent UI) + fault/syscall rates; check the W^X/SMC
     fault storm seen during activation (281k faults/s) is still there in flight -> Highball 0048/0052.
  3. Fix GPU timestamps (vkd3d-proton/MoltenVK) for honest numbers and possibly better dynamic LOD.

## Run 48 (Low, WINEDEBUG=-all, MVK_CONFIG_LOG_LEVEL=1) - 2026-12-03 ~13:25: PERF BASELINE, three leads
Launch line saved in ../msfs2024-launch-options-perf.txt. Pattern at KMMH in the C172; probe right after
(probes/flight-probe.sh, probes/sample-run48-after-pattern.txt; ntdll offsets symbolised with the unstripped
eng/build-arm64/dlls/ntdll/ntdll.so, same __TEXT as the installed 5df0476f).
1. WINESERVER ROUND TRIPS (biggest, cheapest): WINEMSYNC=0 ("from default"; NotProton only sets it from the
   environment/defaults). ~210k context switches/s, wineserver at 52% CPU, 2,281 samples in 5 s parked in
   server_call_unlocked (+ server_select/wait_select_reply/server_wait) - more than any other single thing.
   Next: run 49 = run 48 + WINEMSYNC=1 (FH6 already runs with it).
2. FAILING PIPELINES RETRIED EVERY FRAME: 3,451 "Failed to create Vulkan graphics pipeline, vr -3" in ~25 s of
   flight load (~200/s), 2 VS+GS+FS combos (GS 973aeb89b6c11d0c with VS 98bbdcdb.../FS a108aeba... and
   VS b6b92cb0.../FS 6f422ce8...) 1,705 times each; Metal: "Fragment input(s) user(locn1) mismatching vertex
   shader output type(s) or not written by vertex shader". vkd3d-proton does not remember the failure, so it
   rebuilds the variant every draw; those draws are missing. vkd3d also dumps ~20 err lines per failure
   (VKD3D_DEBUG, not WINEDEBUG). Highball MoltenVK 0012 (implicit disk pipeline cache, file in
   $TMPDIR/../C/highball/FlightSimulator2024.exe/moltenvk-...-hb3-1.bin, 226 MB, from run 47) documents the
   same Metal error from cross-pairing reuse; test with HB_MVK_PIPELINE_CACHE=0 or the file moved aside, then
   look at the GS->FS interface (geometry-shader emulation) itself. Also a negative cache in
   d3d12_pipeline_state_create_pipeline_variant.
3. W^X FAULTS: 12k faults/s in flight (280k/s during activation). segv_handler -> virtual_handle_fault: takes
   virtual_mutex (threads queue on it inside the handler) and mprotects a W|X page RW or RX (CrossOver's
   aarch64 "HACK: write fault on a w|x page"). Highball 0052 HB_FEX_MAPJIT=1 maps FEX's code buffers MAP_JIT
   with per-thread pthread_jit_write_protect_np, no faults; needs Highball's HB_JIT base (0019 image-pages,
   0048) ported first.
- In flight: game 364% CPU; busy split JIT/PE 52%, signals/mprotect 23%; Metal/AGX 3%.
- Idea (user, for a later run, one variable at a time): report an NVIDIA GPU like FH6 does. The game sees
  "Apple M5 Pro", DriverVersion "" and ships Streamline/DLSS (sl.*.dll, nvngx_dlss*.dll) and AMD AGS, so it has
  vendor paths. NVIDIA preferred over AMD (wave32 like Apple; AMD implies wave64). With DXVK dxgi:
  DXVK_CONFIG="dxgi.maxVideoMemoryBudget=18432;dxgi.customVendorId=10de;dxgi.customDeviceId=2786"; check what
  vkd3d-proton's D3D12 device reports; watch Streamline/nvapi probing at boot.

## Run 49 (+WINEMSYNC=1) - 2026-12-03 ~13:44-13:59: MSYNC IS A BIG WIN
- Same pattern at KMMH, C172, Low. Frame rate by run (Metal HUD, cruise in the pattern):
  run 47 (full logging) 36-42 fps; run 48 (WINEDEBUG=-all, MVK log 1) 45-49 fps (Desktop 1.36.14 PM, GPU 18 ms);
  run 49 (+msync) 59 fps = at the 60 Hz vsync cap (Desktop 1.57.03 PM: frame 16.9 ms, GPU 14.6 ms,
  MainThread 14.5 ms, Manipulators 6.8 ms, CoherentGTUI 3.6 ms).
- Probe (probes/sample-run49-flying.txt): wineserver CPU 52% -> 1.6%, context switches ~210k/s -> ~68k/s,
  busy split JIT/PE 52% -> 65%, signals/mprotect 23% -> 7%. Main thread ~0.9 core.
- msync added to ../msfs2024-launch-options-perf.txt. Recipe candidates: WINEMSYNC=1 and no debug logging.
- Now near both limits at 60 (GPU 14.6 ms, main 14.5 ms). Next: failing GS pipelines (missing draws +
  per-frame rebuilds), then decide between raising settings and the W^X work.

## Run 50 (NVIDIA vendor id) launched ~14:00; run 51 prepared (MAP_JIT)
- Run 50 = run 49 + DXVK_CONFIG dxgi.customVendorId=10de, customDeviceId=2786, hideNvidiaGpu=False (DXVK hides NVIDIA
  as AMD by default without NVAPI). The pasted line also has customDeviceDesc=NVIDIA GeForce RTX 4070: DXVK's
  parser stops an unquoted value at whitespace, so the name is "NVIDIA"; the other keys still apply.
- Run 51 prepared: Highball 0052's MAP_JIT half ported to CrossOver's virtual.c/thread.c (builds-52/*.diff,
  ntdll.so 25bd4d61, install-run51.sh; launch line ../msfs2024-launch-options-run51-mapjit.txt adds HB_FEX_MAPJIT=1).
  FEX code buffers (EC_CODE + PAGE_EXECUTE_READWRITE + MEM_COMMIT) are remapped MAP_JIT at their first RWX
  protection; FEX toggles pthread_jit_write_protect_np via NtSetInformationThread 0x7fe; faults inside a MAP_JIT
  view go back to FEX as access violations. HB_DIRECT_CONTINUE (the other half of 0052) not ported.
  Checked: MAP_JIT + hinted remap work under wine's entitlements (hardened runtime, allow-unsigned-executable-memory,
  disable-executable-page-protection, no allow-jit) with a test binary signed the same way (scratch mapjit-test).
  Installed FEX (engine 20261108) has HB_FEX_MAPJIT, built after FEX 0034 (2026-11-01, unaligned backpatching
  under MAP_JIT). Highball 0019 = CrossOver's own aarch64 W^X "HACK" already in our tree; 0048 (guard pages) not
  ported (CrossOver's hack has the same guard-page gap; not seen to matter yet).
  Rollback: drop HB_FEX_MAPJIT=1 (the code is inert without it).
- Run 50 result (NVIDIA id, ~14:05-14:21): game saw GPUName="NVIDIA"; booted fine, no Streamline/DLSS trouble.
  Pattern fps: 60.8 (looking out the side window, 2.17.57 PM), 35 with frame-interval spikes (forward into cloud,
  2.18.30 PM, GPU 13.3 ms => a CPU-side drop), 50 (near the ridge, 2.19.11 PM, CoherentGTUIThread 15.9 ms).
  Run 49 showed 59. No measurable gain, so it is left out of run 51 to keep the MAP_JIT test clean.
  1,867 failed pipelines by the time of the probe (same failure as before).
- Run 51 READY: ntdll.so 25bd4d61 installed (pre-run51/ntdll.so = 5df0476f to undo); launch line
  ../msfs2024-launch-options-run51-mapjit.txt = perf line (msync, no logging, Apple id) + HB_FEX_MAPJIT=1.

## Run 51 activation: where the faults go (2026-12-03)
- MAP_JIT works (FEX code buffers rwx/rwx, 128 MB + 16 MB) but activation still ~262k faults/s, ~165k csw/s.
- Most of those are ordinary VM faults, not SIGSEGV: system-wide 98k translation faults/s, 21k zero-fill/s. After activation the process rate falls to ~23k/s.
- SIGSEGV path is ~8% of activation CPU. Interrupted PCs are in FEX's translated code (the 128 MB JIT buffer). Time inside virtual_handle_fault is almost all pthread_mutex_lock/unlock on virtual_mutex (no mprotect branch seen); some faults go on to setup_raise_exception (passed to the PE side as an exception).
- Fault addresses unknown, so builds-53/ntdll.so (9e1b32ec) adds HB_FAULTSTAT=1: per-view counts, r/w/x, ok, first pc/addr, printed once a second as "faultstat:" lines.

## Run 51 result (MAP_JIT, 2026-12-03)
- Clean: exit 0 after 765 s, no crash. MAP_JIT stays usable.
- Flight near KMMH heading west toward the mountains: 44.7 and 50.4 fps, GPU 16.4 and 19.5 ms (frame interval 22.4 / 19.8 ms), so GPU-bound in that view. Not the same view as run 49 (59 fps, GPU 14.6 ms), so no fps verdict on MAP_JIT.
- Pipeline failures: 4,280. 4,206 of them on thread 02d4 in one ~60 s burst about 5:45 into the run (end of activation / world load), median 2 ms apart; in flight only 1-4 per 30 s. So they cost load time, not flight fps.
- Cause: the device has no geometry shaders (vkd3d log: geometryShader 0, geometryStreams 0). 4,241 of the failures carry GS 973aeb89b6c11d0c. MoltenVK has no GS stage, so the FS input the GS writes (locn1) is "not written by vertex shader". Those draws can never work on this device without GS emulation; the waste is the retry. Fix candidates: a negative cache for failed variants in vkd3d-proton (d3d12_pipeline_state_create_pipeline_variant caller), or fail GS pipelines up front. Needs vkd3d-proton v3.0.1 source (not on disk) plus Highball's 10 patches; mingw-gcc, meson and ninja are installed.
- Run 52: builds-53 ntdll.so (9e1b32ec, MAP_JIT + HB_FAULTSTAT counter) installed; previous in launchers/2537590/pre-run53/ntdll.so (25bd4d61). Launch line: msfs2024-launch-options-run52-faultstat.txt.

## Run 52 (HB_FAULTSTAT) - what faults, 2026-12-03
- virtual_handle_fault sees 2k-45k faults/s during activation (typically 14-17k/s), ~99% returned as access violations
  to the PE side (not fixed up by Wine).
- ~95% of them: WRITE faults into FlightSimulator2024.exe's own .text (view 0x140000000+e4bf000, page vprot 0x25 =
  committed RX, matching the PE header: .text 0x1000-0x7dac200 RX and a second .text 0xd10a000-0xe4be600 RX), from
  FEX-translated code. The game writes into its RX code on purpose and handles the AV itself (most likely its
  protection). Same on Windows: those pages are RX there too. Not to be changed (no defeating protection); what can be
  sped up faithfully is the AV round trip (Wine dispatch + FEX + NtContinue: Highball 0052's HB_DIRECT_CONTINUE half,
  not ported).
- The rest: small 4 MB anonymous views (vprot view 0 = reserved-only view? page 0x23/0x3), r and w, ~50-500/s.
- Pipelines: failures come from PSO creation (init_static_pipeline's early compile), not from the draw-time fallback
  (no "Failed to create pipeline." lines). VS/PS hashes differ between failures: thousands of distinct PSOs sharing a
  GS, not one PSO retried. builds-vkd3d-negcache: vkd3d-proton rebuilt (mingw-gcc, same build id) with
  HB_VKD3D_GS_FASTFAIL=1 (fail GS PSOs before compiling on a device without geometry shaders, same E_OUTOFMEMORY) and a
  negative cache for draw-time variants; without the env it logs any GS pipeline that does compile (first 50), to
  check fast-fail would lose nothing.

## Run 52 in flight - 2026-12-03
- SIGSEGV faults in flight: 5-700/s (was 14-17k/s during activation; the .text writes are now ~130/s). signals/mprotect
  2% of busy samples. Page faults are not a flight-fps cost.
- New: a Metal pipeline compile runs continuously in flight. Two 5 s samples: a libdispatch thread 100% busy in
  AGX::UserCommonShaderFactory::constructRenderPipeline -> MTLRenderPipelineReflectionInternal init ->
  _MTLFixIABReflectionOffsets -> AGX::IndirectArgumentLayoutGen2::parseStruct/parseArray/addToMap (one map entry per
  array element), while the game's LongWorkerThread 15 waits in vkCreateGraphicsPipelines ->
  MVKRenderPipelineCompiler::newMTLRenderPipelineState for the whole 5 s. The argument-buffer structs carry vkd3d-
  proton's bindless arrays at the layout maximum (1,000,000 views, the D3D12 minimum, Highball 0013 counts 1,000,003
  entries in the MSL), so each pipeline's reflection walks ~1M elements per array. Costs a core and delays every
  PSO the game streams in during flight (pop-in, and stalls if a draw waits on one). Lowering the heap size is not
  allowed (D3D12 minimum). Fix belongs in MoltenVK/SPIRV-Cross (how bindless arrays are declared in argument
  buffers, or skipping the reflection), needs MoltenVK 1.4.2 source.

## MoltenVK argument-buffer tail arrays (run 53 setup) - 2026-12-03
- Metal test (builds-mvk-tail/metal-tests/abtest.m, M5 Pro): newRenderPipelineState with a fragment shader reading
  argument-buffer texture arrays: ~4 ms at 1 to 1,024 declared entries, 7-10 ms at 65,536, 90 / 136 / 219 ms with
  1 / 2 / 4 arrays of 1,000,000. The time is Metal's reflection (IndirectArgumentLayoutGen2 per element), the same
  frames as the in-flight samples. MoltenVK requests no reflection; Metal builds it for every IAB pipeline.
- idxtest.m / idxtest2.m: an array declared with 1 (or 4, 16) entries, the argument buffer holding 4,096 Tier 2
  resource IDs: 4,096 of 4,096 dynamic reads and a constant index 7 past the declared size read the right texture.
- Fix: SPIRV-Cross option argument_buffer_tail_array_limit (Highball-style patch 0005): a descriptor array that is
  the last binding of its argument buffer (highest binding of that stage and set) and holds more than the limit is
  declared with one element; combined image-samplers excluded (their sampler half follows the textures). MoltenVK
  0018 sets it from HB_MVK_AB_TAIL_ARRAY_LIMIT (unset/0 = off), serializes it with the shader options, and bumps the
  implicit pipeline cache tag hb3 -> hb4 (the new build deletes hb3 files: backed up in
  launchers/2537590/pre-mvk-tail/mvk-cache/; the first run converts every shader again).
- Installed: libMoltenVK.dylib 6d053df0 (MoltenVK 1.4.2 + Highball 0001-0017 + 0018, SPIRV-Cross pin + Highball
  0001-0004 + 0005); previous 0207b38c in launchers/2537590/pre-mvk-tail/. vkd3d-proton negcache build installed
  (d3d12 0b681129, d3d12core b122bde0; previous in pre-negcache/). Run 53 line: msfs2024-launch-options-run53-mvk-tail.txt
  (limit 65536, GS fast-fail not set so compiled GS pipelines get logged, HB_FAULTSTAT dropped).

## Run 53 result (MoltenVK tail arrays v1, hb4) - 2026-12-03
- Clean, exit 0 after 809 s; user: everything looked OK (instruments, textures), no noticeable drops.
- hb4 cache: every texture array in argument buffers declared with 1 entry (none at 1,000,000), but buffer pointer
  arrays (BindlessCBV / SSBO, `[[id(n)]][1000000]`) still 1,000,000: in those sets the array is the last member of the
  shader's struct but not the layout's last binding, so the v1 rule (highest binding of the set) skipped it. Runway
  sample still showed parseStruct/addToMap on three libdispatch threads.
- Screens: 44.2 / 44.6 fps, GPU 16.6 ms, frame interval 22.4 ms (vsync 60 Hz with GPU just over 16.7 ms gives a 30/60
  mix); 32 fps / 31 ms during the sample. Same band as run 51 (44.7-50.4, GPU 16.4-19.5); run 49's 59 fps had GPU 14.6 ms.
  Live weather (more cloud) differs between runs, so GPU time is scene-dependent.
- A GS pipeline (VS 98bbdcdb, GS 973aeb89, PS a108aeba) compiled once while 828 attempts with GS 973aeb89 failed:
  fast-fail would lose it; HB_VKD3D_GS_FASTFAIL stays off.
- v2 (dad143c3, hb5): tail = the last member of each argument-buffer struct as SPIRV-Cross builds it
  (analyze_argument_buffers records its variables, overlapping ones included; skipped if combined image-sampler or
  multi-planar). Installed for run 54; same launch line as run 53.

## Run 54 in flight (MoltenVK tail v2, hb5) - 2026-12-03
- hb5 cache: no 1,000,000 declarations left (BindlessCBV/SSBO arrays now [1], textures array<..., 1>); remaining large
  sizes 2048 (samplers) and 4096.
- 5 s in-flight sample, samples inside Metal pipeline building: run 52 flying 455 (442 of them in IAB reflection
  parseStruct), run 53 runway 898 (852 parseStruct), run 54 flying 127 (0 parseStruct). No libdispatch thread pinned
  at 100% any more. New in this run only: 288 samples of SPIR-V->MSL conversion on a game worker (the hb5 cache is
  new, every shader converts once; served from cache from run 55 on).
- Run 54 result: clean exit 0 after 671 s. HUD screenshots 15:26-15:27: 59.4 fps (GPU 16.1 ms, interval 16.8),
  55.8 (16.6 / 17.9), 47.0 (15.3 / 21.3). Run 53 (same GPU band, 16.6 ms) sat at 44 fps / 22.4 ms intervals, so part
  of the gap between GPU time and frame interval was pipeline-creation stalls, not only vsync. Live weather differs.

## Run 55: Metal System Trace in flight (KMMH downwind, partly cloudy, midday; same stack as run 54)
Trace: scratchpad/trace-run55-downwind.trace (5.6 s, pid 20662). Parser: scratchpad/tools/xtrows.py, an55*.py.
- 234 frames in 5.59 s = 42 fps (23.9 ms/frame). GPU busy (union of active intervals) only 2.34 s = 42% → ~10 ms of real GPU work per frame.
  Vertex 79, Fragment 182, Compute 166 ms/s: they add up to the union, i.e. vertex, fragment and compute essentially never overlap.
- 350 Metal encoders per frame: 82 "Record GPU Counter Sample" blits (timestamp queries), 78 compute, 71 render, 40 CopyQueryPoolResults blits, 13 CopyBuffer.
- GPU idle per frame ~13.9 ms: gaps <100 µs 2.1 ms, 100–1000 µs 7.7 ms (mostly inside one command buffer), >1 ms 4.0 ms (command-buffer boundaries: waiting for the submit thread).
- Gaps by neighbours (whole trace): render→render 815 ms (n 5423, avg 150 µs); CopyQueryPoolResults→render 765 ms (n 342, avg 2.2 ms); dispatch→dispatch 483 ms (avg 123 µs);
  gaps touching timestamp blits ≈ 640 ms ≈ 2.7 ms/frame.
- CPU: the vkd3d_queue thread holds encoders open 559 ms/s; timestamp blits 116 ms/s + query copies 46 ms/s of that (~3.9 ms/frame).
- MoltenVK path (MVKCommandBuffer.mm encodeTimestampStageCounterSamples): Apple GPU only has stage-boundary sampling, so every vkCmdWriteTimestamp becomes its own blit encoder
  (1 sample attachment each) that waitForFence's on the previous encoder; CopyQueryPoolResults adds a resolveCounters blit. And the game reads ~2^64 from them anyway.
- Barriers are per-stage MTLFences (setBarrier/barrierWait); vkd3d's coarse barriers make each render pass's vertex stage wait on the previous pass's fragment.
Conclusion: shader cost is not the limit; bubbles are. Proposed first change: env switch in MoltenVK to skip the GPU timestamp counter set, using MoltenVK's existing
CPU-time timestamp path (finishQueries → mvkGetElapsedNanoseconds at command-buffer completion). Then attack render→render / dispatch→dispatch fence bubbles.

## Run 56: HB_MVK_NO_GPU_TIMESTAMPS=1 (MoltenVK c0147bd3, builds-mvk-ts/), same KMMH downwind
- Switch works: no "Record GPU Counter Sample" encoders; 309 encoders/frame (run 55: 350).
- Not a measurable win. Under trace: 203 frames / 5.56 s = 36.5 fps (run 55: 42), but the frames carried more work:
  83 render passes (71), 88 dispatches (78), GPU busy 12.4 ms/frame (10.0). Scene or game-side detail change; can't separate them in one run.
- Idle per frame 15.0 ms (13.9): 100–1000 µs in-buffer gaps 8.5 ms, command-buffer boundary gaps 4.9 ms. render→render avg 159 µs, dispatch→dispatch 127 µs.
- Query copies got dearer on the CPU: CopyQueryPoolResults encoder time 78 ms/s (46); the CPU-timestamp path copies through a compute encoder per call (47/frame).
- HUD without trace: 56.8 fps on the runway, 49.5 fps climbing (GPU 14.6 ms, interval 20.2 ms).
- Network (nettop, 10 s on downwind): 5 KB/s in, 6 KB/s out, 16 TCP connections; 1.5 MB total since launch. Not a factor at KMMH.
Next target: the in-buffer pass-to-pass gaps (barrier fences: vkd3d barriers → MoltenVK per-stage MTLFence waits) and the submit-thread waits.

## Run 57: HB_MVK_BARRIERSTAT=1 (MoltenVK 5c95cf51, builds-mvk-barrierstat/), timestamps back on GPU, KMMH downwind
Per second in flight (steady):
- ~18.8k vkCmdPipelineBarrier, carrying ~7.2k memory + ~40.5k image barriers (~13.6k to GENERAL), 0 buffer barriers.
- All outside render passes (inRender 0, rpRestart 0); every one goes through MoltenVK's fence path (setBarrier) and ends the open encoder:
  endCompute ~5.1k/s (all dispatch→barrier, i.e. compute encoder split by a barrier), endBlit ~4.1k/s, no encoder open ~9.7k/s.
- Stage pairs (V1 F2 C4 X8): 7>7 (V|F|C → V|F|C) ~21k/s dominates; then 8>8 ~5k, 7>5 ~4.4k, 7>2 ~3.7k, 2>7 ~3.5k, f>f ~2.3k.
- ~1.86k barriers/s have dst HOST + HOST_READ, and each walks every device resource (~3.2k) under _rezLock: ~6M resource visits/s,
  all no-ops on unified memory (needsHostReadSync is false when isUnifiedMemoryGPU).
Submit thread (vkd3d_queue, sample 5 s): 65% busy, all inside vkQueueSubmit → MoltenVK encoding (encoding is deferred to submit).
  AGX encoder creation 15%, beginMetalRenderPass 14%, draw encode 13%, endCurrentMetalEncoding 11%, barrier encode 9% (host-resource walk ~5%), dispatch 6%.
Reading: GPU passes serialize because a D3D12-style broad barrier sits between almost every pair of Metal encoders; the command-buffer boundary gaps
are the GPU waiting for single-threaded submit-time encoding.
Candidates, one at a time: (a) MVK_CONFIG_PREFILL_METAL_COMMAND_BUFFERS (encode on the recording threads; config only);
(b) skip the host-resource walk on unified memory (safe, small CPU win); (c) keep one compute encoder across compute→compute barriers with
memoryBarrierWithScope instead of splitting; (d) HB_MVK_UNTRACKED.
- HUD (no trace): 56.3 fps (GPU 14.2 ms, interval 17.8) and 48.2 fps (GPU 16.1, interval 20.8). At ~50 fps: ~375 barrier commands, ~810 image + ~145 memory barriers, ~100 compute-pass splits and ~37 host-resource walks per frame.

## Run 58: MVK_CONFIG_PREFILL_METAL_COMMAND_BUFFERS=1 (+ MAX_ACTIVE_METAL_COMMAND_BUFFERS_PER_QUEUE=512), MoltenVK 5c95cf51
- Black screen. The game kept running (680% CPU, ~2.8k barriers/s like run 57's loading phase) and vkQueuePresentKHR was
  presenting drawables (sample), but nothing visible. Likely: deferred prefill encodes at vkEndCommandBuffer, so a command buffer
  that writes the swapchain image binds a drawable at record time, not in acquire/present order. Pipeline compile failures in the log
  were the known GS 973aeb89b6c11d0c ones. Prefill as-is is not usable with vkd3d-proton here; quit by the user.

## Run 59: HB_MVK_SKIP_HOST_WALK=1 HB_MVK_COMPUTE_BARRIER_MERGE=1 (MoltenVK 354323a3, builds-mvk-barriermerge/), KMMH downwind
- Counters: hostLoops 0; merged = every compute-split barrier (~4.3k/s); ~16k barrier cmds/s. No crash, clean exit after 749 s.
- HUD (no trace): 52.4 fps, GPU 13.95 ms, interval 19.1 ms (run 57: 56.3/14.2 and 48.2/16.1 at other moments).
- Submit thread (5 s sample): 50% busy (run 57: 65%); barrier encode 5% (9%), dispatch 2% (6%), compute encoder creation 1% (2.5%).
- Metal trace (trace-run59-downwind.trace), vs run 55 (both traced, GPU timestamps on):
  44.6 fps (42.0); compute encoders 14/frame (78); encoders 319/frame (350); GPU busy 10.9 ms/frame (10.0; 77 vs 71 render passes);
  GPU idle 11.6 ms/frame (13.9): in-buffer 100–1000 µs gaps 3.6 ms (6.9), command-buffer boundary >1 ms gaps 4.8 ms (4.0);
  dispatch→dispatch gaps gone from the top list (run 55: 483 ms per 5.6 s).
- Remaining: boundary waits (GPU waiting for the next submit: CopyQueryPoolResults→BeginRendering avg 2.0 ms, 1.7/frame) ~4.8 ms/frame;
  timestamp blit gaps ~3.1 ms/frame; render→render avg 149 µs (16/frame).
Next candidate: commit partial MTLCommandBuffers during a large vkQueueSubmit so the GPU starts while MoltenVK keeps encoding.
- Run 59 visuals: no flicker or corruption seen by the user with HB_MVK_COMPUTE_BARRIER_MERGE=1.
- Game settings (UserCfg.opt): windowed borderless 1512x982 (display 3024x1964), AntiAliasing TAA (DLSSMode AUTO / FSRMode BALANCED inactive),
  PrimaryScaling 1.0, FrameGeneration NONE, VSync 1, FrameLimiter 0, Preset Low, Terrain LoDFactor 0.25,
  DynamicSettings 1 with TargetFrameRate 30: the game changes detail on the fly, so traced runs are not drawing equal work
  (run 56/59 had more render passes). Turn DynamicSettings off for A/B runs.

## Run 60: + HB_MVK_EARLY_COMMIT=1, MAX_ACTIVE_METAL_COMMAND_BUFFERS_PER_QUEUE=256 (MoltenVK c09d55a4, builds-mvk-earlycommit/)
- Counters on downwind: ~1.8k vkQueueSubmit/s with ~7.1k VkCommandBuffers; ~1.65k/s have >1 command buffer, ~60/s have waits;
  ~5.3k early commits/s (so ~7.1k MTLCommandBuffers/s instead of ~1.8k). Clean exit after 727 s.
- Trace (trace-run60-downwind.trace) vs run 59: 40.1 fps traced (44.6); GPU idle 13.1 ms/frame (11.6); busy 11.9 ms/frame (10.9).
  >1 ms boundary gaps fell to 4.0 ms/frame (4.8) but 100–1000 µs gaps across command buffers rose to 3.3 ms/frame (1.6):
  each extra MTLCommandBuffer boundary costs ~150–260 µs of GPU idle (CopyQueryPoolResults→Record GPU Counter Sample, n 3050, avg 259 µs).
  Net worse with N=1. Unlabelled "Blit Command 0/1" encoders appeared (~48/frame).
- Settings note: user was asked to run with Dynamic Settings and VSync off from run 60 on (not confirmed in the log).
Verdict: drop HB_MVK_EARLY_COMMIT (N=1). A larger N might balance, but GPU-side cost per command buffer boundary is high on this path.
- Run 60 correction: user confirms Dynamic Settings and VSync were off; HUD (no trace) hovered 59–60 fps. The traced number (40 fps) is likely biased by trace overhead per MTLCommandBuffer (4x as many). Verdict on early commit pending an untraced A/B with the same settings (run 61 = run 59 line).

## Run 61: run 59 line (merge + skip host walk, no early commit), Dynamic Settings off, VSync off
- HUD on downwind (no trace): 57.3 fps, GPU 15.1 ms, interval 17.4 ms. Run 60 (early commit) by the user's reading: 59–60 fps.
  Counters: ~1.75–2.1k submits/s (run 60 ~1.8k): same frame rate within noise. Early commit: no clear gain; leave it off.
- Thermal: pmset -g thermlog recorded no warning during the run; no kernel "Thermal Budget" or thermalmonitord lines in the unified log
  for runs 57–61 (may not be logged on macOS 27.3). MacGameFix fans helper not installed; FH6 fix (MGF_FANS=max) is the test if wanted.
- Clean exit after 791 s.

## Run 62 (no GPU timestamps, MoltenVK c09d55a4): hang, fixed in 2ddbf4ca
- Black screen after ~10 s; hb-barrierstat stopped, all vkd3d queue threads waiting. Sample: scratch/sample-run62-black.txt.
- Cause: compute-barrier merge waited on the current Copy fence slot; with emulated timestamps the query-copy reuses that compute encoder and later updates the same Copy slot → encoder waits on its own signal.
- Fix: merge now marks each waited stage dirty (`mvkEnableFlags(fenceSlots.updateDirtyBits, 1 << i)`), as setBarrier does, so the next update rotates to a fresh slot.
- Build: builds-mvk-mergefix (2ddbf4ca), backup of c09d55a4 in launchers/2537590/pre-mvk-mergefix/. Same run 62 launch line.
- Run 62b (2ddbf4ca, run 62 line): no hang. 588 s of barrierstat, merged = endCompute (~4.1k/s), ~1.7k submits/s, ~6.6k cmdbufs/s. Clean exit (status 0) after 640 s, healthy. HUD from 6 screenshots (18:05–18:08, approach at Mammoth):
  fps 52.3 / 59.6 / 48.9 / 63.8 / 46.9 / 55.6 (mean 54.5); GPU ms 14.0 / 14.4 / 20.3 / 13.6 / 14.2 / 17.1 (median 14.3); interval 19.1 / 16.8 / 20.5 / 15.7 / 21.3 / 18.0 (mean 18.6).
  vs run 61 (one reading): 57.3 fps, GPU 15.1, interval 17.4. Verdict: no measurable gain from HB_MVK_NO_GPU_TIMESTAMPS; within noise. Keep timestamps on (faithful).
  Note: interval often exceeds GPU time by 2–7 ms (e.g. GPU 14.2 / interval 21.3), so those frames are limited by the CPU/submit side, not GPU work.

## Lab repo (2026-12-03 ~18:30)
- Everything above now lives in ~/Workspace/msfs2024-lab (local git, commit 8d884ba, tag current-2026-12-03):
  patch series on recorded bases, the 26 binaries by checksum, five stacks (run49-msync, run51-mapjit,
  run54-mvk-tail-v2, run61-barrier-merge, current) and tools/stack.sh status / install <stack> [-n] / stock.
- From here on its notes/findings.md is the log; this file stops here.

## Run 63: CPU probe on KMMH downwind (stack current, run 61 line), 2026-12-03 18:33
- New probe: tools/probes/cpu-probe.sh (10 s `sample` + `vmmap -wide`, sample-threads.py maps "<unknown binary>"
  frames to PE images or FEX's code cache by address). Game process = the one whose args start `S:\steamapps\...`
  (the launcher sh and NotProton's steam.exe bridge also name the exe).
- Process 477% CPU, 132 threads: not short of cores.
- Critical path: one unnamed game thread (2836092) 90.4% busy; 95% of that is translated x86 code (FEX code cache,
  697 distinct leaf addresses in 889 samples, hottest 2.9%: real work, not a spin), 3% FEX dispatcher/compiler
  (xtajit64.dll). Its other 7%: blocked in wineserver round trips from NtDeviceIoControlFile (server_ioctl_file;
  1/3 then wait in server_wait_for_object). Device not identified (sample cannot unwind past the syscall).
- Never reaches d3d12/dxgi/MoltenVK in its stacks: game-side work (simulation / frame preparation), not submission.
- vkd3d_queue 51.9% busy (AGX encoding 42%, MoltenVK 24%): has headroom, not the limit.
- LongWorkerThreads 0-4: 43-58% busy; their blocking reads are wineserver calls for registry lookups
  (NtOpenKeyEx, NtQueryValueKey) during flight.
- Second unnamed thread (2836178) 45% busy, 28% of it inside FEX (xtajit64.dll): likely translation work.
- Highball FEX 0018 (hardware TSO per thread) is in the installed FEX, so translated code carries no ordering barriers.
- Reading: frames are bound by one game thread running at emulated speed (busy + server round trips ~97%), which is
  why the frame interval exceeds GPU time by 2-7 ms.
- HUD screenshots (run 63, current stack, timestamps on): 18:32:43 67.0 fps, GPU 12.8 ms, interval 14.9;
  18:33:03 (during the sample) 63.0 / 12.2 / 15.9; 18:34:13 61.0 / 12.6 / 16.4. Best readings so far, but the scene
  varies run to run. Interval still 2-4 ms above GPU time: CPU-bound, as the sample shows.
- Clean exit (status 0), healthy after 624 s.

## Run 64: where the hot thread's wineserver time goes (stack run64-ioctlstat), 2026-12-03 19:05
- Stack run64-ioctlstat = current + ntdll.so fd22ecee (wine 0010, `HB_IOCTLSTAT=1`: per-second counts of
  NtDeviceIoControlFile / NtFsControlFile by control code, with wineserver time and calling threads).
- Downwind at KMMH, 10 s sample: hot game thread (2863764) 73.1% busy, blocked in `read` (wineserver replies) in 233
  samples. Second thread (2863833) 69.7% busy, 29% of it FEX/_sigtramp.
- 30 s of hb-ioctlstat lines over the same downwind leg (wineserver time includes waiting for the async to finish):

  | code | what | calls/s | wineserver ms/s | max ms | threads |
  |---|---|---|---|---|---|
  | 000b0195 | IOCTL_HID_SET_OUTPUT_REPORT | 80.9 | 62.3 | 32.5 | all on the hot thread |
  | 00012024 | IOCTL_AFD_POLL | 137.8 | 38.2 | 47.8 | hot thread 116/s, 2863803 22/s |
  | 00120490 | Wine AFD code | 34.1 | 3.4 | 16.6 | 2863128 |
  | 00012087 | AFD event select | 14.9 | 3.4 | 15.3 | 2863803 |

- The HID device: an Xbox Series X controller on USB (hidutil: 045e:0b12; Wine enumerated it as
  `HID\VID_045E&PID_0B13&IG_00`, the XInput interface). The game has xinput1_4.dll, hid.dll and dinput8.dll loaded.
  Wine's XInputSetState (dlls/xinput1_3/main.c HID_set_state) already skips unchanged motor speeds, and dinput force
  feedback goes through WriteFile, not this ioctl, so the game really changes rumble ~81 times a second in flight.
  Each change is a synchronous HidD_SetOutputReport: wineserver -> winedevice (hidclass -> winebus) -> macOS USB
  write, and the game's thread waits for the whole trip (mean 0.77 ms, worst 32.5 ms). On Windows XInputSetState
  does not wait on the device like this.
- AFD_POLL: the hot thread's socket polls, mean 0.28 ms each, almost all one server round trip.
- Together ~100 ms of every second on the frame-limiting thread is spent waiting on wineserver for these two.
- Next: A/B with rumble off (or the controller unplugged), then a Wine change that hands XInput output reports to a
  worker (latest value wins) so XInputSetState returns at once; then look at AFD_POLL.
- Clean exit (status 0), healthy after 695 s.

## Run 65 setup: XInput rumble off the game's thread (Wine 0011), built 2026-12-03 ~19:10
- dlls/xinput1_3/main.c (shared by xinput1_1/1_2/1_3/1_4/uap): XInputSetState stores the motor speeds, marks the
  controller pending and wakes a `wine_xinput_output` thread (condition variable on xinput_cs, no server call when
  the worker is busy), which builds and sends the latest report; values arriving during a send are coalesced.
  Enable/disable still send on the caller's thread so motors stop before a controller is disabled or closed.
  output_cs (taken only with xinput_cs held) keeps the device handle and buffers alive during the worker's send.
  `HB_XINPUT_SYNC=1` keeps the old synchronous path for A/B.
- Built in build-arm64-gfx, llvm-strip --strip-debug (the recipe that reproduces advapi32 c3b2a458): xinput1_1
  869b483e, 1_2 e981095f, 1_3 ffc48c44, 1_4 093c56db, uap 57b5ba93. Stock (NotProton, runner = clone = prefix):
  096320a1, 1bcb4707, b5c663b6, 6f6666d2, 9fba1c0d. Every stack now lists the XInput DLLs (older ones: stock).
- Stack run65-xinput-async = run64-ioctlstat + these; same launch line as run 64.
- Expect in hb-ioctlstat: 000b0195 moves from the hot thread to one other thread; fps/interval vs run 63/64.

## Run 65: XInput rumble off the game thread (stack run65-xinput-async), 2026-12-03 19:14
- Works: every IOCTL_HID_SET_OUTPUT_REPORT (000b0195) of the run came from the wine_xinput_output thread, none from
  a game thread. While rumble was active (47 s, take-off roll and climb): 93-95 calls/s, 31-42 ms/s, max 1.5 ms
  (one 15.8 ms), all on the worker. Rumble then stopped (none in the last ~80 s before the sample).
- HUD on the KMMH runway 27 hold, same spot as run 64's 18:50 screenshot:
  run 64 (sync rumble, controller rumbling): 55.2 fps, GPU 12.0 ms, interval 18.1 ms, spiky frame graph;
  run 65 (async): 75.1 fps, GPU 13.2 ms, interval 13.3 ms, flat frame graph. One screenshot each.
- Downwind 10 s sample (19:15:42, no rumble at that moment): hot game thread 2899692 93.7% busy (run 64: 73.1%),
  blocked in wineserver reads in 48 samples (run 64: 233). wine_xinput_hid_update and wine_xinput_output idle.
- Remaining wineserver time on the hot thread: AFD_POLL 00012024, 116 calls/s overall (hot thread ~97/s), 47.7 ms/s
  in all, max 49.3 ms.
- Reading: at the hold the frame interval now equals GPU time (13.3 vs 13.2 ms): the GPU is the limit there again,
  not the game thread. The hot thread is still ~94% busy, so CPU headroom is small; AFD_POLL is the next CPU item.
- Clean exit (status 0), healthy after 909 s.
- Late in run 65 the user tried the Medium preset: about 41 fps (user's reading, no screenshot), against about 75 on
  Low. Back to Low for the next measurements.
- 19:26: installed `current` (= run 65 without the counter).

## Run 66: Metal System Trace at the Medium preset (stack current), KMMH downwind, 2026-12-03 19:55
- HUD (19:52, Medium): 36.6 fps, GPU 17.6 ms, interval 27.3 ms; 41.4 fps, GPU 16.3 ms, interval 24.2 ms. Frame
  interval is 8-10 ms above GPU time: not GPU-bound on shader work.
- Trace (5.45 s, scratch run66-medium/): 189 frames = 34.7 fps (28.8 ms). GPU busy (union) 53% = 15.2 ms/frame;
  idle 13.7 ms/frame. Fragment 214, Compute 214, Vertex 103 ms/s, adding up to the union again: stages never overlap.
- 342 encoders a frame: 98 "Record GPU Counter Sample" blits + 49 CopyQueryPoolResults blits (timestamp queries,
  43% of all encoders), 83 render passes, 16 dispatch encoders, 17 CopyBuffer.
- Idle gaps (2.59 s): >1 ms command-buffer boundaries 0.98 s (5.2 ms/frame, GPU waiting for the next submit);
  100-1000 us 1.35 s. By neighbours: render->render 691 ms (avg 170 us); CopyQueryPoolResults->render 572 ms
  (avg 2.5 ms, the boundaries); CopyQueryPoolResults->counter sample 557 ms (avg 471 us); counter sample->render
  175 ms. Gaps touching timestamp encoders ~1.5 s of 2.59 s.
- Encoding on the vkd3d_queue thread: 562 ms/s, of which counter-sample blits 137 and query copies 48 (a third).
- Reading: at Medium the timestamp machinery (one fenced blit per vkCmdWriteTimestamp, MoltenVK's only way on
  Apple GPUs) is the largest single cause of GPU idle time, and its values reach the game wrong (run 47: end < start).
  Run 56/62b found no gain from HB_MVK_NO_GPU_TIMESTAMPS on Low, but the game thread (rumble stall) limited those
  runs. Next: run 67 = same files, HB_MVK_NO_GPU_TIMESTAMPS=1, Medium, same spot.
- Clean exit (status 0), healthy after 750 s.

## Run 67: Medium, HB_MVK_NO_GPU_TIMESTAMPS=1 (stack run67-no-gpu-ts), KMMH downwind, 2026-12-03 20:07
- Switch active: no "Record GPU Counter Sample" encoders in either trace.
- HUD (20:07, before the traces): 38.5 fps, GPU 21.2 ms, interval 26.0 ms; 40.6 fps, GPU 19.1 ms, interval 24.6 ms.
  Run 66: 36.6 / 41.4 fps, GPU 17.6 / 16.3 ms, interval 27.3 / 24.2 ms. Within noise on the HUD; HUD GPU time higher.
- Trace A (~20:07:30): a stall, 34 frames in 5.0 s (6.8 fps), GPU busy 7%; 22 gaps of ~208 ms each between
  consecutive vkCmdCopyQueryPoolResults encoders across command buffers. CPU sample right after: hot game thread 93%
  busy, LongWorkerThreads 1-3 at 79-82% (run 65: 51-58%), so the game was also loading. Cause not separated:
  scenery streaming, or query copies waiting for CPU timestamps (available only at command-buffer completion).
- Trace B (20:08:19): 241 frames in 5.58 s = 43.2 fps (run 66 under trace: 34.7), GPU busy 60% (53%),
  215 encoders/frame (342), command-buffer boundary gaps 3.1 ms/frame (5.2). Gaps now: render->render 765 ms
  (avg 172 us), CopyQueryPoolResults->render 670 ms (avg 921 us, ~3/frame), CopyQueryPoolResults->CopyQueryPoolResults
  294 ms.
- Reading: under trace +24% fps and fewer bubbles, but the HUD readings do not show a clear gain and trace A caught a
  200 ms-per-frame stall bordered by query copies. Not promoted. Query copies are now the timestamp-related gap.
- Clean exit (status 0), healthy after 668 s.

## Timestamp queries, read in the code (2026-12-03 ~20:30): what the game gets, and what it costs
- vkd3d-proton (command.c): D3D12 EndQuery(TIMESTAMP) = vkCmdResetQueryPool(1) + vkCmdWriteTimestamp2(ALL_COMMANDS);
  ResolveQueryData = vkCmdCopyQueryPoolResults(64_BIT | WAIT). Run 66's encoder order shows the game resolves right
  after each timestamp: 13,139 sample boundaries in the trace (~70 a frame), 1 or 2 samples each, followed by the
  resolve blit 70% of the time.
- MoltenVK default (GPU counters): Apple GPUs only sample at encoder boundaries, so each timestamp is queued and, when
  the current encoder ends, gets its own blit encoder (one sample attachment) that waits on a fence for the previous
  encoder and fills 1 byte; the copy adds a resolveCounters blit. Values are taken after the preceding encoder, so
  their order is right; the cost is 2 extra encoders and a fence wait per timestamp (run 66: ~1.5 s of 2.6 s of GPU
  idle in 5.45 s touched these encoders).
- HB_MVK_NO_GPU_TIMESTAMPS=1 (CPU timestamps): the value is written by the command buffer's completion handler, but
  vkCmdCopyQueryPoolResults copies _timestamps[] into the command buffer when it is ENCODED (getResultBuffer memcpy /
  setComputeBytes), i.e. before that command buffer runs. The game therefore receives the slot's previous value
  (an earlier frame's, or 0), and every timestamp of one command buffer has the same value. Not faithful; run 67's
  premise ("start <= end") was wrong. Drop it as a default candidate.
- A faithful, cheaper design for the GPU path: sample at the END of the encoder that precedes the timestamp, instead of
  in a fenced dummy blit after it. Every encoder in a command buffer with timestamp commands carries an
  endOfEncoder (render: endOfFragment) sample into a MoltenVK-owned counter ring; vkCmdWriteTimestamp maps its query
  to the last ended encoder's slot (dummy blit only when no encoder precedes it in the command buffer); the copy's
  blit resolves from the ring. Same values as today (end of the previous encoder), without the extra encoders and
  fence waits. Upper bound on the gain: run 67 trace B (no sample blits) 43.2 vs 34.7 fps under trace.
- Measurement problem: single HUD screenshots did not separate runs 66 and 67. Before the rewrite, add presents per
  second (and timestamps per second) to the hb-barrierstat line, so an A/B compares the mean fps of a whole leg.

## Run 69 setup: timestamps from end-of-encoder samples (MoltenVK 0026, 3f6702ec), built 2026-12-03 ~20:45

`HB_MVK_TS_ENCODER_END=1` (stack run69-ts-encoder-end), the faithful replacement for `HB_MVK_NO_GPU_TIMESTAMPS`:

- One device-wide `MTLCounterSampleBuffer` ring (up to 32768 samples; `hb-tsring:` at start-up). In a command buffer with
  timestamps, every render, compute and blit encoder MoltenVK opens samples the GPU timestamp at its end into its own
  ring slot (render: end of fragment; compute and blit: end of encoder).
- `vkCmdWriteTimestamp` inside an open encoder takes that encoder's slot; between encoders, the slot of the encoder that
  just ended. Default MoltenVK samples at the next encoder boundary too, so the value means the same thing: GPU time
  when the work recorded before it is done. Only a timestamp with no sampled encoder before it (start of a command
  buffer, or after a transfer command's own render encoder) still gets its own sample blit encoder.
- A query copy ends the open encoder first if a query it copies maps to that encoder's slot or still waits for a sample
  blit, then resolves the ring slots from a blit encoder that waits on the stage-counters fence (the encoders that took
  the samples update it when they end). This also closes default MoltenVK's latent case where a copy could share a blit
  encoder with, and resolve before, the sample blit of the query it copies.
- Host reads (`vkGetQueryPoolResults`) get the ring value captured at command-buffer completion, before the query is
  marked available.
- `hb-framestat:` now ends with `(encoder-end N, sample-blit N, copy-ended-encoder N)`: how many timestamps mapped, fell
  back, and how many copies had to end an encoder.

Expected from run 66's trace: most of the 147 timestamp and copy encoders a frame at Medium go away, with their fence
waits. Risk: a copy that ends the open encoder splits it, which costs an encoder boundary of its own; the counter shows
how often. Check in the run: no `hb-tsring: 0`, timestamps mostly encoder-end, fps vs run68-framestat over the leg.

## Run 68: baseline at Medium (stack run68-framestat, run59 line), KMMH downwind, 2026-12-03 20:38

hb-framestat over the leg (145 s, from 30 s before the trace until the user left the flight): mean 47.4 fps, first 60 s
52.9 fps; fps fell steadily from ~59 to ~35 over the leg as the view got heavier, so compare legs second by second, not
only by mean. About 100 timestamp queries a frame.
Metal trace (tools/probes/trace-run68-medium.trace, 6.3 s, 319 frames): 314 encoders a frame, of which 91.7 sample
blits and 45.2 query-copy blits; GPU busy 69% (union). Biggest idle gaps by neighbour: render->render 600 ms,
copy->sample-blit 305 ms, sample-blit->render 181 ms, sample-blit->copy 75 ms over the trace.

## Run 69: HB_MVK_TS_ENCODER_END=1 (MoltenVK 3f6702ec) at Medium, KMMH downwind, 2026-12-03 20:51 - ring refused

`hb-tsring: 0 samples`: the ring was never made, so every timestamp kept its sample blit, and the copy path still
ended the open encoder for each copy with a pending sample (copy-ended-encoder ~1500/s) and added a fence wait to every
copy blit. Leg: 127 s, mean 43.1 fps (first 60 s 41.0) against run 68's 47.4 (52.9). Not a test of the design.

Why, measured with a small Metal program on the M5 Pro: one `MTLCounterSampleBuffer` holds at most 32 KB (4096
timestamps; "Invalid sample buffer length ... Expected range: 8 -> 32768"), and a process gets at most 32 of them
(the 33rd fails with "Cannot allocate sample buffer", at any size). The ring asked for 32768 first (too big), and by
the time it tried 4096 down to 1024 (on the first encoder of a command buffer with timestamps) the game's query pools
held all 32: MoltenVK gives every timestamp pool its own sample buffer, and none failed (no "Could not create
MTLCounterSampleBuffer" in the log, while other [mvk-error] lines do reach it).

Fix (next build): the ring is made when the first timestamp pool is, before that pool's own buffer, at 4096 samples at
most; with no ring the whole mode is off (no copy-side encoder ends or fence waits). `hb-tspool:` lines log each pool's
sample buffer and how many are live, to see whether the game needs all 32 (then one pool would fall back to emulated
timestamps, which a later build should avoid by sub-allocating pools from shared buffers).

## Run 70: HB_MVK_TS_ENCODER_END=1 with a working ring (MoltenVK 9c809379), Medium, KMMH downwind, 2026-12-03 21:05 - worse; dropped

- `hb-tsring: 4096 samples`. `hb-tspool:` shows the game makes exactly 32 timestamp pools of 1024 queries, so with the
  ring the 32nd got no sample buffer and fell back to emulated (CPU, stale) timestamps: not faithful as built.
- Only ~20% of timestamps mapped to an encoder-end sample (about 800/s of 4000/s); ~80% come before any Metal encoder
  of their VkCommandBuffer (MoltenVK makes a fresh MVKCommandEncoder per command buffer), so they kept sample blits.
  ~1480 copies a second ended an open encoder.
- fps: ~39 at the start of the leg where run 68 had ~59; most of the leg 26-48 (notes/run70-framestat.txt).
- Trace (6.9 s, deleted after analysis, 256 frames = 37 fps): GPU busy 52% (run 68: 69%), 281 encoders a
  frame (68 sample blits, 43 copies). Idle gaps 3.30 s over the trace (run 68: 1.96 s). The growth is mostly between
  plain render encoders: render->render 5567 gaps, 1118 ms (run 68: 3527, 600 ms), plus render->sample-blit 233 ms
  (39 ms). That is the counter sample at the end of every render encoder, not the copies: on the M5 Pro a stage-boundary
  counter sample costs an encoder-boundary drain of its own, the same thing that makes MoltenVK's sample blits costly.

Verdict: sampling on every encoder costs more than the sample blits it saves. HB_MVK_TS_ENCODER_END stays in the
series as a recorded dead end (off unless set); do not use run69/run70. Timestamps on Apple GPUs cost a drain per
sample point however they are placed, so the remaining lever is fewer copies/samples, not cheaper ones.

## Run 71: HB_FAULT_FASTPATH=1 (Wine 0012, ntdll.so cd7ae8c8), load-time A/B, 2026-12-04
- Why: B-20 (direct continue) was checked first against the run 51 activation sample: `raise` is about 1% of busy
  samples, so it was not ported. The same sample has the two loading workers at 50-85% of their busy time in the
  signal path, mostly pthread mutex wait/drop under the SEGV handler (virtual_mutex in virtual_handle_fault).
- Fix: a write fault on committed pages that are not writable, copy-on-write, guard or write-watched is an access
  violation in every branch of the handler, so it is answered from the page protection bytes without the lock.
- Method: one installed build (stack run71-fault-fastpath), two launches that differ by HB_FAULT_FASTPATH only
  (lines run71-fault-base / run71-fault-fastpath), both with HB_FAULTSTAT=1. tools/probes/load-timeline.py follows
  the log and writes a row a second (timeline-run71-base.tsv, timeline-run71-fast.tsv). Launch to takeoff at KMMH,
  C172. Menu time differs between the runs, so only the fault bursts are compared.
- Result: 5.16 M of 5.32 M faults (97%) took the fast path.
  - Start-up burst: 17,972 faults/s without, 17,874/s with. No gain: the lock does not set the pace there.
  - Flight load, heaviest burst: 1.01 M faults in 35 s at 6 fps without (741-776 s); 0.98 M in 21 s at 42 fps with
    (295-316 s). Same work, 40% less time, and the picture keeps moving.
  - First to last flight-load burst: 110 s without, 50 s with, but the menu path differed; not a clean number.
  - One pair of runs. Repeat before quoting the 14 s.
- Side finding: the geometry-shader pipeline failures are not a loading cost. Without the fast path they ran at
  about 160/s for three minutes at about 80 fps while the world map was on screen: about two failed builds a
  frame, retried every frame (28,363 in the baseline run, 2,067 in the shorter second run). HB_VKD3D_GS_FASTFAIL
  would save CPU on that screen, not load time. This corrects the 2026-12-04 brief (3.6, 5).
- Open: what sets the pace of the start-up phase (about 3.5 minutes at a steady 18k faults/s, 60 fps).

## Run 72: repeat of the fast path, and CPU samples of the start-up phase, 2026-12-04 12:56
- Same stack and line as run 71's fast run. tools/probes/startup-sample.sh took a 10 s sample at 90 s and at 160 s
  (each pauses the game: the two gaps in timeline-run72-fast.tsv).
- Fast path repeat: heaviest flight-load burst 1.00 M faults in 24 s at 36 fps (run 71: 21 s at 42 fps with, 35 s
  at 6 fps without).
- Start-up phase (both samples agree): no thread is saturated. Busiest is ACE: WinMain_Z at about 80% of a core;
  the process uses 4-5 cores. Its time: about 45% in Wine memory calls under the syscall dispatcher (decommit_pages
  10%, set_protection 6%, allocate_virtual_memory 6%, futex_wait 8%), about 32% translated game code, about 25% at
  _sigtramp+0 (kernel signal delivery, about 14 us a fault at 18k/s), under 1% in segv_handler/virtual_handle_fault.
  Other busy threads: a threadpool worker 70% (memmove), Render Thread 60-65%, METhread:4K.mp4 50-55% (the start
  screen's 4K video).
- The frame rate is exactly 60 for the whole phase (135-240 before, about 130 after) and the fault rate is the
  same in every run (16.7k-19k/s, about 300 a frame). Hypothesis, not proven: the game does a fixed slice of loading
  per frame under a 60 fps cap, so the phase is a fixed number of frames. To test: the game's V-Sync and Frame Rate
  Limit settings, and the display's refresh rate.
- Follow-up, read in the code (2026-12-04): what caps the start-up phase at 60.0 fps.
  - Settings: V-Sync off, no frame-rate limit in the game; the built-in display is ProMotion. macOS reports the
    current mode as 120 Hz, and winemac passes CGDisplayModeGetRefreshRate through (display.c:163), so Wine reports 120.
  - vkd3d-proton's frame limiter (SetTargetFrameRate) is never set: no "Set target frame rate" line in the log,
    though other info lines of that file print.
  - The log has "DxgiOutput::WaitForVBlank: Inaccurate" once, first at about 26 s. DXVK's dxgi emulates it by
    sleeping to the next multiple of the display mode's refresh period (upstream dxgi_output.cpp). So the game
    paces its own start-up loop on vblanks, and the exact 60.0 is that emulation.
  - Not known: whether the game waits two vblanks at 120 Hz (its own design, same on Windows), or one vblank of a
    mode DXVK believes is 60 Hz (ours to fix). Test: set the Mac's display to 60 Hz and launch. 30 fps in the
    start-up phase means the former, 60 fps the latter.

## Run 73: Highball 6d12171 in MoltenVK (three fixes, HB_MVK_LENIENT_INTERFACES), 2026-12-04 13:45
- MoltenVK f884df7b = series 0028 (HB_MVK_TS_ENCODER_END removed), 0029 (draw ID at its allocation's offset; present
  tells the swapchain before releasing the image; pipeline cache size for both call forms), 0030
  (HB_MVK_LENIENT_INTERFACES). Stack run73-mvk-lenient (the variable set); run73-mvk-fixes is the same files without it.
- One launch, 1,121 s: start-up, a Cessna at KMMH, reload as the A320 at LAX, a resolution change and a fullscreen
  toggle in flight, then circling.
- "output of type float4 is not compatible with a MTLPixelFormatR32Uint color attachment": 0 (25 in the 2026-12-03
  A320 flight from LAX). Not proof that the switch replaced the format: each replacement is logged as a warning and
  the line has MVK_CONFIG_LOG_LEVEL=1 (errors only). Next launch: level 2 once.
- Other failed pipelines unchanged: 19,134 geometry-shader (`locn1`; 1,542 in start-up, exactly as run 72, the rest
  while the world map was up) and 33 `locn10..20`. The switch covers neither.
- Resolution change and fullscreen toggle: no error, no lost device, 32-35 fps after (A320 circling LAX, FSR Balanced).
- Load: same shape as run 72 (first frame 19 s; start-up failures ended about a minute later).
- Pipeline cache: the switch gave a second file (UUID word 80000001 instead of 00000001), written once at 3.5 min
  and exactly the size of the old one (227,439,278 bytes; contents differ). So the libraries are the same set with the
  same MSL: no vertex shader here reads an undescribed attribute, and only the color-attachment half of the switch
  matters for this game. Both files stay (same hb5 tag).
- Not done: seeing what the seven-target pass holds. The probes here record timing, not target contents; it needs a
  Metal frame capture or the user's eye.
- User's eye (A320 at LAX, day; yesterday's flight was at night): nothing visibly different, felt the same. So the
  25 pipelines draw nothing obvious in daylight, and the switch broke nothing visible. A night comparison is open.

## Run 74: geometry-shader fast-fail, MAP_JIT fallback fix, memory probe, MoltenVK warnings, 2026-12-04 14:14
- Stack run74-gs-fastfail: run73-mvk-lenient + ntdll.so ea5cb303 (Wine 0013); line adds HB_VKD3D_GS_FASTFAIL=1 and
  MVK_CONFIG_LOG_LEVEL=2. One launch, 949 s: start-up, A320 at LAX, take-off, climb to 16,000 ft over cloud.
- B-07, decided from run 73's log before the launch: the two geometry-shader pipelines that "compiled" there
  (VS 98bbdcdb / PS a108aeba and VS b6b92cb0 / PS 6f422ce8, both GS 973aeb89, line lists) have no render target in
  their logged state; b6b92cb0 / 6f422ce8 with a target is the pair that fails. A pipeline without a target draws
  nothing, so fast-fail loses nothing visible. This is the pipeline run 53 kept fast-fail off for.
- Result: 0 "Render pipeline compile failed" lines in the whole run (19,167 in run 73). vkd3d refused between 1,024
  and 2,047 geometry-shader pipelines (it prints every 1,024). The 33 `locn10..20` failures did not appear either;
  not known whether those pipelines carry a geometry shader or were not built on this route.
- No world-map fps figure: this run did not stay on the map, and run 73 held 54-58 fps on it while failing about
  225 builds a second, so the gain there is a few fps at most. The saving is the CPU of the failed compiles.
- B-15, proven: 50 warnings, 25 for fragment output 0 and 25 for output 1, "does not match the kind of color
  attachment format VK_FORMAT_R32_UINT; using MTLPixelFormatR32Float". So the 25 pipelines write float into two
  R32_UINT targets of the seven. What they draw is still not identified.
- Other warnings seen at level 2 (there before, hidden at level 1): 6,455 "Blending is enabled for attachment with
  format VK_FORMAT_R32_UINT, which does not support it" (2 for R8_UINT) and 4,668 "Metal does not support disabling
  primitive restart". Not looked into; level 2 is too noisy to keep.
- B-03: hb-mapjit never printed (the fallback did not run). tools/tests/mapjit-race.c, six threads mapping and
  unmapping against a loop of remaps, 8 s each: old fallback, hole taken 1,973 times, 1,966 foreign mappings
  overwritten; new fallback, taken 2,583 times, all refused, 0 overwritten. In ntdll the refusal stops the process.
- B-16, first numbers (tools/probes/mem-probe.sh, mem-run74.tsv; settings as flown, FSR Balanced): DXVK's device
  report says heap 48.0 GiB, budget 37.44 GiB. Footprint 5-6 GB in start-up, 30-31.7 GB from flight load on, flat
  for 10 minutes of flight; graphics memory (IOAccelerator + IOSurface) 2.1-2.4 GB; the Mac's free memory 22-28%;
  swap unchanged at 1.87 GB. So about 29 GB of the footprint is not graphics memory. What it is (the game's own
  heaps, FEX code caches, Wine) is the next thing to find before any cap: a device-memory cap acts on 2.4 GB of it.
- Image softness the user saw at the start of the flight: the swapchain was 1352x878 stretched to the 1512x982
  screen, from FullScreenResolution 1352 878 / FullscreenBorderless 1 left in UserCfg.opt by run 73's resolution
  and fullscreen test. Set back to 1512x982 in the game; sharp again. Not the build. fps before the fix is not
  comparable with other runs. After it: mean 38.5 fps over the last 435 s (take-off and climb).

## Run 75: where the 31 GB is (B-16), JFK at night, 2026-12-04 14:52
- Stack current (run 74's files, MVK_CONFIG_LOG_LEVEL=1). 1,220 s; 0 failed pipeline builds. FSRMode was PERFORMANCE
  in UserCfg.opt for this run (BALANCED before).
- tools/probes/mem-breakdown.sh in flight (memb-run75-footprint.txt, memb-run75-vmmap.txt), footprint 31.0 GB:
  - 19 GB "Owned physical footprint (unmapped) (graphics)", 599 regions (about 32 MB each): GPU memory that is not
    mapped into the process;
  - 2.3 GB IOAccelerator (graphics), 8,518 regions;
  - 7.4 GB Untagged: the game's own memory and the emulator's (vmmap: 2.8 GB resident, 4.5 GB compressed or swapped);
  - 1.6 GB other owned unmapped, 0.8 GB malloc, mapped files 14 MB dirty / 157 MB clean.
- So graphics memory is about 21.3 GB of 31, not 2.4 GB: run 74's probe summed only the IOAccelerator and IOSurface
  lines. mem-probe.sh now adds every "(graphics)" line; mem-run74.tsv and mem-run75.tsv have the old, low column.
- ROLLINGCACHE.CCC (declared 16 GiB, 4.9 GB on disk) is not held in memory: cleared as a suspect.
- The line tells the game a video memory budget of 18 GB (dxgi.maxVideoMemoryBudget=18432; the device itself reports
  heap 48 GiB, budget 37.44 GiB) and the process holds about 21 GB of graphics memory. The Mac is at 21% free with
  5.5 GB of the game compressed or swapped. Not yet known: how much of the 19 GB is in use by the game and how much
  is allocation granularity (32 MB blocks) in vkd3d-proton or MoltenVK.
- Flight load-in: from 640 s to 740 s the frame rate was 1-4 fps while the footprint went from 9 GB to 32 GB, then
  44.0 fps mean for the remaining 387 s. The user took the stall for the recorders; they sample every 30 s.
- Next: the same flight with a smaller budget (12 GB) to see whether graphics memory follows it, and what happens
  to the load-in stall and to flight fps. A smaller budget is what a PC with a smaller card would report.
- Night look at the 25 lenient pipelines (JFK): asked, no answer recorded yet.
- Night look, user (JFK): the lights looked good all around; screenshots taken. FSR Performance was the user's
  experiment. With run 73's day check this closes the visual side of B-15: nothing looks wrong with the switch on.
  The user's hunch: the game ignores the budget and 12 GB will change nothing.

## Run 76: video memory budget 12 GB instead of 18 GB (B-16), JFK again, 2026-12-04 15:25
- current's files; line msfs2024-launch-options-run76-budget-12g.txt (dxgi.maxVideoMemoryBudget=12288, logged as
  read). Same flight as run 75, FSR Performance. The game was quit at 576 s; no crash report, 0 failed pipelines.
- Memory did not follow the budget: footprint 32.8 GB, graphics 22-23 GB (mem-run76.tsv, the corrected column),
  the Mac at 19-23% free. Run 75 at 18 GB: 31-32.8 GB and about 21.3 GB. The user's hunch was right.
- Frame rate: 57-62 fps in the menus, then 1-2 fps from 300 s (flight load-in) until the game was quit 270 s later.
  Run 75 at 18 GB: 1-4 fps for about 100 s, then 44 fps. So the smaller budget made the stall at least 2.7 times
  longer; whether it would have ended is not known. No memory snapshot was taken.
- sample-run76-slow.txt, 5 s during the stall: busiest are the game's own threads in translated code (an unnamed
  thread 93%, ACE: LongWorkerThread 12 90%, another 66%, LongWorkerThread 5 59%, WinMain_Z 43%); vkd3d_queue 42%;
  35 submits a second. Not a translation-layer hot spot.
- Reading: the game holds what its content needs (about 21-23 GB here) whatever budget it is told, and a budget
  below that makes it work harder, most likely evicting and reloading. Then 18 GB is already below what it holds, and
  run 75's 100 s stall may be the same effect. Test that follows: a budget above what it holds (24 GB or more), and
  see whether the stall shrinks and whether the memory held grows. The 18432 came with Highball's recipe.
- A warm cache did not help: this was the second visit to JFK and the stall was longer, so the stall in run 75 was
  not mainly first-visit streaming.

## Run 77: video memory budget 28 GB (B-16), JFK again, 2026-12-04 15:45
- current's files; line msfs2024-launch-options-run77-budget-28g.txt (dxgi.maxVideoMemoryBudget=28672). 928 s,
  0 failed pipelines, FSR Performance.
- Memory unchanged again: footprint 32.8 GB, graphics 21.8-23 GB, free memory 24-29%. Snapshot
  (memb-run77-*.txt): 19 GB unmapped graphics in 600 regions (run 75 at 18 GB: 599), 2.3 GB IOAccelerator,
  8.1 GB Untagged, 1,641 MB other unmapped in 3,294 regions (run 75: 1,641 MB, 3,294).
- Load-in stall: 3 fps from 300 s to 390 s, about 90 s (18 GB: about 100 s; 12 GB: over 270 s and not ended).
  39.1 fps mean for the 516 s after 400 s.
- So across 12, 18 and 28 GB the memory held is the same, and the stall is the same at 18 and 28. The budget is not
  what sizes the pool, and 18 GB is not too low. Only a budget far under what is held (12 GB) hurts.
- 600 blocks of about 32 MB, the same count at every budget, is a pool sized once. Suspect (not tested): the
  adapter's reported video memory. The device reports one heap of 48.0 GiB, the whole Mac; 19.2 GB is 40% of it.
  DXVK's dxgi has dxgi.maxDeviceMemory (and maxSharedMemory) for what the adapter reports. Test: 16 GB there and
  count the blocks. If the pool follows, the rule for other Macs is a share of the Mac's memory (the user's idea),
  which is what a PC with a separate card looks like to the game.
- Decision for run 78 (user): report half the Mac's memory as video memory, half as RAM: dxgi.maxDeviceMemory=24576
  on this 48 GB machine, budget left at 18432.

## Run 78: adapter reports 24 GB of video memory (B-16), JFK again, 2026-12-04 16:10
- current's files; line msfs2024-launch-options-run78-devmem-24g.txt (dxgi.maxDeviceMemory=24576, budget 18432; both
  logged as read). FSR Performance.
- Snapshot in flight (memb-run78-*.txt): 19 GB unmapped graphics in 539 regions (600 and 599 before), 2.3 GB
  IOAccelerator, 7.3 GB Untagged, 852 MB other unmapped in 1,712 regions (1,641 MB in 3,294 before). Footprint
  32.8 GB. So the pool does not follow the adapter's reported memory either.
- Load-in stall 3 fps for about 60-70 s (660-720 s), then about 42 fps.
- Read in MoltenVK (MVKDeviceMemory.mm): every VkDeviceMemory that is not a dedicated allocation gets an MTLHeap
  (placement type) of its full size when it is allocated. The blocks are about 32 MB, private storage, which is
  what "owned, unmapped, graphics" is. The Metal HUD in the user's screenshots shows "Metal: 6.2 GB" against
  "App: 32.8 GB". Hypothesis: the 19 GB is heap capacity that vkd3d-proton asked for in chunks, charged in full,
  and only partly used. To test: count the heaps, their sizes and MTLHeap.usedSize.

## Run 79, first attempt: the new counter crashed the game, 2026-12-04 17:03
- MoltenVK 3b3cad05 (first 0031). 148 s in, hbMemStatPrint sent -length to a texture: NSInvalidArgumentException,
  "-[AGXG17XFamilyTexture length]: unrecognized selector". MVKDeviceMemory keeps _mtlBuffer and _mtlTexture in one
  union; memory that exports an MTLTexture holds a texture there. My bug. Fixed in 0031 (the same test the
  destructor uses, plus respondsToSelector guards); 3b3cad05 removed from bin/. Not the user's settings.
- Seen before the crash: vkd3d log_memory_budget lines print with VKD3D_DEBUG=warn, e.g. "Memory heap #0
  [DEVICE_LOCAL], size 49152 MiB, budget: 38338 MiB, usage: 532 MiB".

## Run 79: counters, no memory settings, lossless allowed (B-16), JFK again, 2026-12-04 17:10
- Stack run79-memstat (MoltenVK d44a5719 = 0031 fixed); line msfs2024-launch-options-run79-memstat.txt: no
  DXVK_CONFIG at all, VKD3D_CONFIG adds log_memory_budget, VKD3D_DEBUG=warn, HB_MVK_NO_LOSSLESS=0. FSR Performance.
- The run 78 hypothesis is wrong. Vulkan device memory is small:
  - hb-memstat in flight: VkDeviceMemory 645-708, 5.1-6.0 GB (232 dedicated, 1.1 GB); MTLHeap 441-490,
    4.0-5.0 GB (64 MB x 31-45, 4 MB x 260-291, 16 MB x 41-43); nearly every heap has one whole-size MTLBuffer
    placed in it, so MTLHeap.usedSize reads 0 and says nothing. Peak over the run: 6.2 GB.
  - MTLDevice.currentAllocatedSize 5.9-6.9 GB, peak 7.2 GB. vkd3d reports heap #0 size 49152 MiB, budget
    38338 MiB, usage = currentAllocatedSize; its peak 7,208 MiB. vkd3d made 1,452 device allocations, 11.7 GB in
    all over the run; budgeted type 0 peak 4.2 GB.
  - Yet the process is charged 21.7-23.2 GB of graphics memory (mem-run79.tsv), 18.6 GB of it "owned unmapped
    (graphics)" in 533 regions (memb-run79-*.txt). Footprint 31-32.8 GB as before.
- Where the gap is, from the driver's own counters (ioreg IOAccelerator PerformanceStatistics, system wide):
  - during the flight load-in: "In use system memory" 26.2 GB, "Alloc system memory" 29.6 GB;
  - 4 minutes later in flight: in use 7.5 GB, allocated 28.0 GB, parameter buffers 1.0 GB.
  So about 19 GB was in use for a short time while the flight loaded, was given back, and the driver keeps it
  allocated to the process. In flight the game needs about 7.5 GB of GPU memory, which agrees with
  currentAllocatedSize. Timeline: graphics 2.3 GB at 213 s, 11.6 GB at 306 s, 23.2 GB at 397 s, while
  VkDeviceMemory went 3 to 5.7 GB. The stall (2 fps, 360-510 s) is the same period.
- Not yet known: what used the 19 GB for that short time. It is not VkDeviceMemory, and it never showed in
  currentAllocatedSize at vkd3d's sampling (every allocation). Not the lossless setting (same size with
  HB_MVK_NO_LOSSLESS=0 as with 1). Candidates: Metal objects MoltenVK makes outside VkDeviceMemory while
  textures are uploaded (staging buffers, replaceRegion on private textures, depth/stencil textures made from the
  device), or driver side copies. Next: count those in MoltenVK during the load-in and log the driver counters
  every few seconds beside them.
- Consequences for the cap the user wants in MoltenVK (HB_MVK_DEVICE_MEMORY_PERCENT style, memoryHeaps[0].size
  and heapBudget[0]): still right for other Macs, since the heap size shown to the game today is all of RAM
  (49152 MiB) and the budget 38 GB. But it will not shrink the 19 GB: the game only holds 6-7 GB of Vulkan
  memory. heapUsage[0] = currentAllocatedSize matches what is in use (7.5 GB); it does not include the 19 GB the
  driver holds back. Counting that as usage would tell the game it uses 3 times what it does.
- Frame rate after the stall: 36-40 fps at JFK at night, 93-107 in the menus.

## Run 80: the 19 GB found and removed (B-16): tile buffers of the attachment-less render pass, JFK, 2026-12-04 22:55
- Found by the user outside this session (tools/probes/footprint-menu.*, footprint-flight.*, heap-*.txt,
  metal-res*.trace): in flight the process owns unmapped graphics regions of 3,072, 2,304 and 2,176 MiB, two of
  each (14.75 GiB), and 3,304 blocks of 512 KiB (1,652 MiB); none of them in the menus. They are the driver's tile
  buffers for vkd3d-proton's render pass without attachments (D3D12 draws that only write UAVs): 16384x16384, which
  MoltenVK capped at 64 layers (Highball 0011, 2^34 pixel-layers). One set for each of two render contexts, wired
  until exit, not in MTLDevice.currentAllocatedSize. This corrects run 79's reading (a load-in transient).
- Patches (the user's): MoltenVK 0032 lowers the cap to 2^28 pixel-layers and counts samples; vkd3d-proton 0012
  gives such a pass the bounding box of the D3D12 viewports as render area. Review change to 0012: the bound is also
  applied after vkd3d interrupts a pass (VKD3D_RENDERING_SUSPENDED is vkd3d's own state there, the pass starts
  again with a plain vkCmdBeginRendering and would go back to 16384x16384).
- Stack run80-tile-memory: MoltenVK 74cf5497, d3d12core 756ec888, line as run 79.
- Two failed starts first, my packaging: "unimplemented function d3d12core.dll.D3D12GetInterface". The new
  d3d12core.dll lacked Wine's builtin marker (README, Rebuilding). I first blamed the strip option; wrong.
- Result in flight at JFK, against run 79:
  - footprint 15-16 GB (31-32.8); graphics 7.5 GB (21.7-23.2); unmapped graphics 4.6-4.8 GB in 516-532 regions
    (18.6 GB in 533); no unmapped region of 200 MiB or more; other unmapped 142 MB (1,641 MB).
  - driver: allocated 13.7 GB (28.0), in use 7.6 GB (7.5), parameter buffers 0.26 GB (1.0).
  - Vulkan device memory 5.5 GB, as before.
  - load-in: slowest 30 s averaged 21 fps (2 fps for about 150 s in run 79); 44-45 fps in flight (36-40).
- Visual check (user, JFK at night): looks great, nothing missing. More testing planned for 2026-12-05 before this
  becomes current.

## Run 81: daylight fullscreen Medium/High validation of run80-tile-memory, JFK/Manhattan A320, 2026-12-05 13:23
- Stack run80-tile-memory (same binaries and line as run 80), A320neo at KJFK in daytime (scattered clouds),
  fullscreen 1512x982 throughout, starting on Medium (FSR 2 Balanced), stepping up to High mid-flight over
  Jamaica Bay / Manhattan, then TAA at the end. 883 s followed (mem-run81-day-presets.tsv,
  timeline-run81-day-presets.tsv).
- Result: 0 MoltenVK/vkd3d/Wine errors, 0 failed pipeline builds, 7,105,752 faults (6,607,291 fast = 93.0%).
  - Flight load-in burst (310-340 s, 1.06 M faults, 97.8% fast): averaged 23.2 fps (no 2-minute 2 fps stall).
  - Memory (mem-run81-day-presets.tsv):
    - Medium (337-523 s): footprint 15-16 GB, graphics 6.9-7.4 GB, Mac free 59-60%, swap delta 0 MB.
    - High (554-772 s): footprint 17 GB, graphics 7.8-8.4 GB, Mac free 56-57%, swap delta 0 MB.
    - Final step / TAA (804-866 s): footprint 17-18 GB, graphics 8.6-9.1 GB, Mac free 54%, swap delta -8 MB.
    - hb-memstat: MTLDevice.currentAllocatedSize 7.4-8.38 GB (matches process graphics footprint closely; the
      16 GB hidden AGX tile-buffer leak stays gone across High and mid-flight preset changes).
  - Frame rate and Metal HUD screenshots (all fullscreen 1512x982, Direct, Game Mode On):
    - JFK runway roll (Medium, 13:31:04): 24.81 fps, GPU 29.87 ms, interval 40.31 ms, Metal 6.89 GB, App 16.61 GB.
    - Climb over JFK/Jamaica Bay (High, 13:32:42): 31.39 fps, GPU 18.66 ms, interval 31.86 ms, Metal 7.79 GB, App 18.17 GB.
    - Banking over Lower Manhattan (High, 13:35:48): 26.75 fps, GPU 21.15 ms, interval 37.39 ms, Metal 8.11 GB, App 18.29 GB.
    - 30 s averages: 30-48 fps on Medium (341-526 s), 26-36 fps steady on High over NYC (558-743 s).
  - Visual check (user + screenshots): cockpit glass displays, clouds, shadows, sunlit water reflections, runway
    markings, and Manhattan skyline all render cleanly with no missing elements or clipping from vkd3d-proton 0012;
    HB_MVK_NO_LOSSLESS=0 ran the whole 15 min session with zero freezes.
- New performance lead spotted in the High-preset HUD screenshots: GPU busy time is only 18.7-21.2 ms (47-54 fps
  of GPU capacity), while frame interval is 31.9-37.4 ms (13-16 ms gap vs 2-3 ms on Low/Medium in runs 65-74).
  Candidates to check next: CPU draw-call/vkd3d submission cost at High, timestamp query copy encoder bubbles
  (B-18), or diagnostic logging overhead (VKD3D_DEBUG=warn / hb-memstat / HB_FAULTSTAT) now removable via release.
- Decision: promoted run80-tile-memory to current (tagged current-2026-12-05, old current saved as
  current-2026-12-04) and added the clean release stack (B-02, no HUD or counters).

## Run 82: SimConnect auto-capture of High-preset 13-16 ms gap, JFK/NYC A320, 2026-12-05 14:03
- Built pure-Python macOS SimConnect TCP client (tools/probes/simconnect-probe.py, unprivileged local port 50500
  added to SimConnect.xml) to auto-trigger flight-probe.sh (5 s CPU sample) + gpu-trace.sh (5 s Metal System Trace)
  hands-free once airborne above 500 ft AGL & 60 kt IAS for 5 s.
- Trigger fired at 14:03:06 (40.6627, -73.7992, 651 ft AGL, 242.7 kt IAS, A320neo V2, High preset, fullscreen).
- Full flight (timeline-run82-nyc-high.tsv, 272 s in flight): avg 24.8 fps, med 27.0, p10 12.8, p90 32.0. 0 failed pipelines.
- 5 s Metal System Trace (trace-run82-nyc-high.trace, 136 frames = 25.6 fps / 39.1 ms/fr):
  - GPU busy (union) 55% = 21.6 ms/fr; GPU idle 45% = 17.5 ms/fr:
    - diff_cb_cpu_starved: 1,213 ms = 8.92 ms/fr (289 of 291 >=1 ms cross-CB gaps = 1,071.6 ms were CPU-starved,
      GPU waiting for vkd3d_queue to finish encoding/committing the next command buffer).
    - same_cb bubbles: 1,098 ms = 8.07 ms/fr, dominated by vkCmdBeginRendering -> vkCmdBeginRendering (666.6 ms =
      4.90 ms/fr, 2,059 gaps averaging 324 us, Fragment -> Vertex serial drain) + timestamp blits.
    - diff_cb_queued_early: 72 ms = 0.53 ms/fr.
- 5 s CPU sample (sample-run82-nyc-high.txt, vkd3d_queue 302/504 = 60% busy, 188/504 waiting on game):
  - MVKDevice::encodeGPUAddressableBuffers + MVKUseResourceHelper::bindAndResetGraphics took 87/242 (36%) of all
    MVKCommandEncoder::encode CPU time — hashing all ~450 BDA buffers into std::unordered_map (operator new) and
    calling useResources:ReadWrite on Vertex|Fragment every render pass despite _residencySet already covering them.
  - MVKDevice::flushDeferredReleases() inside vkQueuePresentKHR took 30/302 (10%) of vkd3d_queue synchronously
    deallocating AGXTexture objects while holding _deferredReleaseLock (also stalling ACE: Render Thread).

## Run 83: HB_MVK_UNTRACKED=1 single-variable A/B against Run 82, JFK/NYC A320, 2026-12-05 15:36
- Identical binaries and launch line to Run 82, adding only HB_MVK_UNTRACKED=1 (MoltenVK 0021, previously untested).
- SimConnect auto-trigger fired at 15:36:48 (40.6577, -73.7895, 744 ft AGL, 204.6 kt IAS, A320neo V2, High, fullscreen).
- Result (0 errors, 0 failed pipelines, visually identical — zero flicker or corruption reported by user):
  - In-flight FPS (282 s): avg 26.6 fps (was 24.8), med 29.8 (was 27.0, +10.4%), p90 36.0 (was 32.0, +12.5%).
  - 5 s Metal trace (161 frames / 5.44 s): 29.6 fps (was 25.6, +15.6%).
  - >=1 ms cross-CB GPU starvation gaps dropped 90%: 7 gaps = 125 ms (0.78 ms/fr) vs 291 gaps = 1,076 ms (7.91 ms/fr).
  - Remaining bottlenecks isolated cleanly:
    - CPU (sample-run83-untracked.txt): encodeGPUAddressableBuffers + bindAndResetGraphics is still 87/284 (31%) of
      MVKCommandEncoder::encode, and flushDeferredReleases is 9/10 of vkQueuePresentKHR -> MoltenVK 0033 + 0034.
    - GPU (55% busy, 2,001 ms in 100-1000 us intra-CB gaps): vkCmdBeginRendering -> vkCmdBeginRendering is still 288 us
      avg, proving it comes from MoltenVK's explicit 7>7 MTLFence barriers (waitForFence beforeStages: Vertex) and
      timestamp blit/copy encoders (B-18), not AGX automatic hazard tracking.
- Decision: HB_MVK_UNTRACKED=1 added to current and release launch lines.

## Run 84: MoltenVK 0033-0034 (HB_MVK_SKIP_BDA_USE_RES=1, HB_MVK_ASYNC_DEFER_RELEASE=1), JFK/NYC A320 High, 2026-12-05 16:14
- Stack run84-mvk-cpu: MoltenVK b89d445b built on db660224 (preserves the 217 MB hb5 pipeline cache UUID, zero shader
  recompile, first frame at 21 s), adding:
  - 0033 (`HB_MVK_SKIP_BDA_USE_RES=1`): skips `MVKDevice::encodeGPUAddressableBuffers()` when `MTLResidencySet` is
    active (all BDA buffers/heaps are already resident via `makeResident()` and all barriers emit explicit `MTLFence`s).
  - 0034 (`HB_MVK_ASYNC_DEFER_RELEASE=1`): extracts expired deferred Metal objects under `_deferredReleaseLock`
    (keeping synchronous `_residencySet` removal/commit) and dispatches `[obj release]` to a per-device serial GCD
    queue via `dispatch_async_f`, drained synchronously in `~MVKDevice()`.
- Result (0 errors, 0 failed pipelines, visually clean):
  - 5 s takeoff trace (164 presents / 5.35 s): **30.7 fps** (`32.6 ms/fr`, +20.0% vs Run 82's 25.6 fps). Airborne
    CAM 2/3 FPS: avg 29.7, med 30.6, p90 37.0 (vs Run 82's 26.4 / 27.4 / 33.0).
  - `vkd3d_queue` CPU dropped almost in half: `68.1%` (Run 82) / `65.1%` (Run 83) -> `43.3%` (`MVKCommandEncoder::encode`
    `48.1%` -> `27.2%`, 0 BDA hits, 0 `bindAndReset` hits; `flushDeferredReleases` on `vkd3d_queue` dropped `30`/`9` -> `1`).
  - **Major GPU surprise:** removing per-encoder `useResources:ReadWrite` on ~450 BDA buffers (`0033`) obliterated
    intra-CB GPU serialization (`same_cb` idle dropped 96%, from `11.7 ms/fr` in Run 83 -> `0.46 ms/fr`; `Fragment -> Vertex`
    avg `107.5 us` -> `1.8 us`; `Compute -> Vertex` avg `188.0 us` -> `7.2 us`). GPU busy rose `56.0%` -> `62.2%`
    (`20.3 ms/fr` = ~49 fps of GPU capacity).
  - **New bottleneck exposed:** 96% of remaining GPU idle is now `diff_cb` (`11.9 ms/fr`, 0 `ca-client-buffer-wait`
    drawable waits). Per-frame timeline shows a ~20 ms silence on `vkd3d_queue` after the 3D scene CBs before the final
    4 tiny UI/Present CBs arrive, leaving a 5-9 ms dead GPU hole before every Present while `ACE: WinMain_Z` (~52% busy,
    41% `NtWaitForSingleObject`, 5.6% `NtUserPeekMessage -> wine_server_call`) and `ACE: Render Thread` (23% busy, 77%
    `NtWaitForSingleObject`) sync.
  - **Two follow-ups spotted:**
    1. `com.moltenvk.deferred-release` on `QOS_CLASS_UTILITY` ran on E-cores under Game Mode, causing 126/227 samples of
       `_os_unfair_lock` priority-inversion wakes against P-core texture creation -> bump to `QOS_CLASS_USER_INITIATED`.
    2. Metal HUD jumped from `10.26 GB` (runway 31R) to `18.31 GB` (`App: 28.63 GB`) in two ~3.83 GB `hb-memstat` steps
       during climb while `VkDeviceMemory` held flat (`7,777 MB`). Confirmed pre-existing in Run 82 (`Metal: 17.89 GB`,
       `App: 27.99 GB`, trace `17.70 GiB`) on `74cf5497` (not caused by 0033/0034; `0032` + `vkd3d 0012` still holding).

## Run 85: MoltenVK 0034 P-core QoS + 0035 non-VkDeviceMemory memory hunt, JFK/NYC A320 High, 2026-12-05 16:51
- Stack run85-memhunt: MoltenVK `0664a264` (`0034` bumped to `QOS_CLASS_USER_INITIATED` + `0035` extending `hb-memstat`
  with live standalone textures / depth-stencil fallbacks / descriptor pools / buffer pools / deferred-release queue
  and `hb-bigalloc` / `hb-memjump` logging under `HB_MVK_BARRIERSTAT=1`). Note: first build `ac7a5eed` had a
  use-after-free calling `getMTLDevice()` after `[mtlCmdBuff commit]` (fixed by caching `hbDev` before `commit`).
- Result (0 errors, 0 failed pipelines, first frame at 21 s):
  - `com.moltenvk.deferred-release` CPU dropped **20x** (`227` -> `11` samples) on `QOS_CLASS_USER_INITIATED`.
  - **Culprit caught red-handed (94% of `currentAllocatedSize` accounted for):**
    `VkDeviceMemory 5,153 MB (MTLHeap) + standTex 942 MB (depthFB only 14 MB) + descPool 647 MB + bufPool 3,586 MB (3,055 buffers!) = 10,328 MB vs currentAllocatedSize 10,957 MB`.
  - `MVKMTLBufferAllocationPool` (`bufPool`) grew monotonically (`2,049 -> 3,586 MB`, including `12 x 32 MB` buffers in a
    single 5 s burst during takeoff) and never shrank: each of vkd3d-proton's dozens of `VkCommandPool`s owned 3 private
    `MVKMTLBufferAllocator`s, every temp tessellation/staging buffer was pinned into the queue-wide `MTLResidencySet` via
    `makeResident()` forever, defeating `MTLPurgeableStateVolatile` until `vkDestroyCommandPool` (exit).

## Run 86: MoltenVK 0036 (HB_MVK_TRIM_BUFPOOL=1) + audit & promotion to current/release, JFK/NYC A320 High, 2026-12-05 17:16
- Stack run86-trim-bufpool: MoltenVK `bac3faa7` (`0036`: shares the 3 thread-safe `MVKMTLBufferAllocator`s on `MVKDevice`
  instead of per `VkCommandPool`, and evicts excess idle 1-to-1 `>=512 KiB` buffers outside the pool lock via
  `removeResidency` + `release`, reusing empty tracker slots). Also fixed `simconnect-probe.py` `footprint` PID lookup.
- Result (788 s, 0 errors, 0 failed pipelines, first frame at 21 s):
  - **`bufPool` dropped 22x:** `3,055` buffers (`3,586 MB`) -> **`245` buffers (`160 MB`)**, zero `32 MB` `bufPool` spikes.
  - **Process footprint back to `18 GB`** (`footprint-run86-trim-bufpool.txt`: `6,956 MB` unmapped graphics + `2,414 MB`
    IOAccelerator = `9.37 GB` total graphics vs `28.6 GB` App / `18.3 GB` Metal in Run 84); trace `currentAllocatedSize`
    `9.64 GiB` median (`7.7 GB` at rest).
  - GPU busy `61.4%` (`21.8 ms/fr`), `same_cb` still `0.58 ms/fr`, `diff_cb` `13.1 ms/fr` (the next performance target).
  - Spotted mild churn from `maxIdle = 2/1` (`addMTLBuf = 10` on `vkd3d_queue`, `deferQ` transiently holding 2-4 GB of
    evicted buffers across the 3 s window).
- **Post-Run 86 audit & promotion (`MoltenVK 3aa93e03`):**
  - Tuned `0036` idle caps to `16` (`<=2 MB`), `8` (`4-8 MB`), `2` (`>=16 MB`) (`<=248 MB` worst-case across all buckets,
    eliminating steady-state `addMTLBuf`/`deferQ` churn).
  - Gated all `0035` tracking behind `mvkHighballBarrierStat()` (zero overhead on `release`) and excluded aliased texture
    views / heap sub-allocations from `mvkDeferredAllocSize` so `deferQ` reports real unshared bytes.
  - Verified patches `0001-0036` apply cleanly from scratch on `db660224` and match `3aa93e03` byte-for-byte.
  - Promoted `3aa93e03` + `HB_MVK_SKIP_BDA_USE_RES=1 HB_MVK_ASYNC_DEFER_RELEASE=1 HB_MVK_TRIM_BUFPOOL=1` to `current`
    and `release`.

## Runs 87-91: Release baseline, HB_MVK_NO_GPU_TIMESTAMPS=1, staggered-submit A/B, and FEAT_AFP investigation, JFK/NYC A320 High, 2026-12-05
- **Run 87 (`run87-release`, JFK 31L `hdg 299`):** Clean `release` stack on MoltenVK `3aa93e03` (`MTL_HUD_ENABLED=0`,
  `HB_MVK_BARRIERSTAT=0`, `HB_FAULTSTAT=0`). Footprint `19 GB`, trace `22.14 fps` (`med dt 40.2 ms`), GPU `21.5 ms/fr`
  (`49%` busy), `same_cb 0.38 ms`, `diff_cb 23.0 ms`, `vkd3d_enc 15.4 ms/fr` (`35.2` submits/fr), `WinMain_Z 80.4%`
  active (`19.0 ms` pre-Present silence).
- **Run 88 (`run88-no-gpu-ts`, JFK 31L `hdg 299`):** Added `HB_MVK_NO_GPU_TIMESTAMPS=1` (`0020`). Trace jumped to
  `26.5 fps` (`med dt 35.8 ms`), GPU `26.1 ms/fr` (`68.9%` busy), `same_cb 0.20 ms`, `diff_cb 11.6 ms`, pre-Present
  silence `14.61 ms`, secondary `vkd3d_queue` dropped `19-34 -> 3` samples, footprint `19 GB`. Clean win on High NYC.
- **Run 89 (`run89-staggered-submit`):** Tested removing `,no_staggered_submit` from `VKD3D_CONFIG`. **Regressed:**
  `vkd3d_queue` encode jumped `25.4% -> 39.2%`, `same_cb` regressed 6x (`0.20 -> 1.22 ms`), trace dropped to `23.2 fps`.
  **Verdict: keep `no_staggered_submit`.**
- **Runs 90 & 91 (`FEX_HOSTFEATURES=disableafp`):**
  - CPU sampling of `ACE: WinMain_Z` (pegged `98.9-100%` during pre-Present silence) exposed its #1 and #2 hottest PCs
    inside FEX `xtajit64.dll` (`a6e116bc`): `ExitFunctionEC+0x1c` (immediately after `msr fpcr`: 28 `WinMain_Z` / 62
    all-thread hits) and FEX Dispatcher `FillSpecialRegs` re-entry `msr fpcr` (17 `WinMain_Z` / 34 all-thread hits) —
    **14-20% of `WinMain_Z` active CPU** burned toggling `FPCR.AH` on every ARM64EC transition.
  - Run 90 (`disableafp`, JFK 22R ocean `hdg 222`): `30.6 fps`, `ExitFunctionEC`/`FillSpecialRegs` `0/0`, `17 GB`.
  - Run 91 (`disableafp` + `no-gpu-ts`, JFK 31L `hdg 299`, apples-to-apples vs Run 88): `25.6 fps` (`med 36.9 ms`, GPU
    `25.8 ms`, `WinMain_Z 77.9%`, silence `14.33 ms`, `20 GB`) — **net wash**: disabling `FEAT_AFP` eliminated the
    `msr fpcr` stalls but forced slower software SSE NaN/min/max fixups in JIT codegen.

## Run 92: FEX xtajit64.dll keep-AFP patch (`4c9bf4ce`), JFK/NYC A320 High, 2026-12-05
- Disassembly of `a6e116bc-xtajit64.dll` showed `FillSpecialRegs` (`0x1800b3088`) already guards `msr fpcr` with
  `if (cur_fpcr == target_fpcr) skip`. Only `ExitFunctionEC` (`file offset 0x124688`) unconditionally clears `FPCR.AH`.
- Built `bin/4c9bf4ce-xtajit64.dll` via `tools/patch-xtajit64-keepafp.py` (single-instruction patch at `0x124688`:
  `0xd53b4411` `mrs x17, fpcr` -> `0x14000007` `b +0x1c`), keeping `FPCR.AH=1` across ARM64EC calls so **both** exit
  and re-entry skip serializing `msr fpcr` while retaining full hardware `FEAT_AFP` in JIT code.
- Result (JFK 22R -> right turn `300-312`, apples-to-apples vs Run 90, 0 crashes/glitches):
  - **All-time high High-preset NYC trace: `33.41 fps`** (`med dt 29.05 ms`, `p10 25.4 ms = 39.4 fps`, min `22.9 ms = 43.7 fps`,
    `p90 33.5 ms` vs `38.2 ms`), GPU `71.3%` (`21.45 ms/fr`), `same_cb 0.26 ms`, **`diff_cb 8.39 ms/fr`** (all-time low),
    `ExitFunctionEC`/`FillSpecialRegs` `1/1`, airborne `31.0-32.8 med / 36-41 p90 / 44 peak`, footprint `19 GB`.
  - Profile exposed two further targets: (1) 538 `wine_server_call` samples across threads (~50% from 4 `ACE` threads
    spamming `NtCreateTimer`/`NtSetTimer`/`NtClose`, backing up `WinMain_Z` `NtUserPeekMessage` and `vkd3d_queue`
    `NtUserGetAncestor`), and (2) 19 `vkd3d_queue` samples in `MVKTimestampQueryPool::encodeDirectCopyResults` still
    opening a `MTLBlitCommandEncoder` under `HB_MVK_NO_GPU_TIMESTAMPS=1`.

## Runs 93-96: MoltenVK 0037 (direct query copy) + Wine 0014 (`HB_LOCAL_TIMER=1`) + clean release validation, JFK/NYC A320 High, 2026-12-05
- **MoltenVK `0037` (`e09c9152-libMoltenVK.dylib`):** Under `HB_MVK_NO_GPU_TIMESTAMPS=1`, `encodeDirectCopyResults` copies
  `_timestamps[firstQuery..]` directly into `MTLStorageModeShared` `destBuffer.contents` (bounds-checked, falls back to
  blit for Private buffers), avoiding encoder breaks and temp buffers while preserving the `db660224` `hb5` cache UUID.
- **Wine `ntdll.so` `0014` (`de7bb972-ntdll.so`, `HB_LOCAL_TIMER=1`):** 512-slot generation-checked, waiter-refcounted
  process-local waitable timer table in `ntdll.so` (`pthread_cond_timedwait_relative_np`) with lazy promotion to
  `wineserver` (`hb_local_timer_promote`) for multi-waits, alertable waits, APCs, `NtDuplicateObject`, `NtQueryObject`,
  and `NtSignalAndWaitForSingleObject`, plus `hb-timerstat:` under `HB_FAULTSTAT=1`.
- **Run 93 (`run93-timers-qcopy`, JFK 31L `hdg 302-313`):** `30.38 fps` (`med 31.4 ms`, GPU `64.2%` / `21.25 ms/fr`,
  `same_cb 0.23 ms`, `diff_cb 11.62 ms`, `vkd3d_enc 12.51 ms/fr`), `encodeDirectCopyResults = 0`, `~288` timers/s kept
  off `wineserver`, all 4 `ACE` timer threads `0` `wineserver` hits. Caught `wine_threadpool_timerqueue` spinning at
  `34.8%` CPU (`288` `wineserver` calls).
- **Run 94 (`run94-timers-fixed`, JFK 31L low `513->989 ft AGL`, `hdg 302`):** Fixed `create_timer` empty
  `object_attributes` in `hb_lt_promote_locked` and `MAXLONGLONG` overflow. Hit **all-time high GPU busy `73.8%`**
  (`27.49 ms/fr`), `27.03 fps`, `diff_cb 9.48 ms`, `WinMain_Z` `NtUserPeekMessage` dropped `6.7% -> 4.2%`, `vkd3d_queue`
  `NtUserGetAncestor` `10 -> 1`, `hb-timerstat` `~282/s` (`promote=2` at boot), `20 GB`. Disassembly of stock CrossOver
  `41303` `ea5cb303-ntdll.so` found the root cause of the `wine_threadpool_timerqueue` spin: `crossover-sources-20261111`
  (`41069`) lacked `41303`'s 1-line `NtSetTimer` floor clamp (`expire >= -0x4000000000000000LL`), causing
  `rel_now - MAXLONGLONG` to underflow inside `41303`'s `wineserver`. Also hoisted `HANDLE resolved[MAXIMUM_WAIT_OBJECTS]`
  to function scope in `NtWaitForMultipleObjects`.
- **Run 95 (`run95-timers-clamped`, `de7bb972-ntdll.so`, JFK 04L/04R `hdg 30`):**
  - **`wine_threadpool_timerqueue` busy CPU dropped `12.3% (38/309, 289 wineserver)` -> `0.0% (0/289, 9 wineserver)`**.
  - `hb-timerstat`: `~285` create/set/wait/close per sec offloaded, **`promote=0`** steady-state; `NtCreateTimer`
    `wineserver` hits `102 -> 0`.
  - Airborne flying FPS (`t=390..479s`): **`med 31.0-32.6`, `p90 36.0-41.5`, `max 45.9`**. Low-AGL 5 s trace (`512->793 ft`):
    `26.41 fps` (`28.47 fps` excl. two `208/253 ms` scenery streaming hitches), `med 34.09 ms`, `p10 29.66 ms`, footprint
    `19 GB` (`21.9 GB` peak, down from `26.7 GB` in Run 92), `0` failed pipelines.
- **Run 96 (`run96-release`, clean release, JFK 04L/04R `hdg 28-30`):** Zero HUD/counters (`libMTLHud = 0`,
  `libMetalMetricsInterpose = 0`), footprint `20 GB`. Even under +28% heavier GPU load (`27.64 ms/fr`, `67.6%` busy) and
  +47% more submits/fr (`51.8` vs `35.2` over Jamaica Bay/Queens terrain+water tessellation), trace hit `24.46 fps`
  (`26.04 fps` excl. two streaming hitches, `med 37.62 ms`) and cut **`diff_cb` CPU gaps by 45% vs Run 87**
  (`23.0 -> 12.67 ms/fr`).
- **Remaining High NYC bottleneck noted:** M5 Pro GPU active time is now `21.5-27.6 ms/fr` (`36-46 fps` hardware ceiling
  at High preset, fed `60-74%` busy vs `49%` in Run 87). On `vkd3d_queue`, terrain/water tessellation in
  `MVKCmdDrawIndexed::encode` (`kMVKGraphicsStageTessControl`: compute encoder + `getTempMTLBuffer` + render-pass restart)
  accounts for up to `33%` of `vkd3d_queue` over heavy water/terrain scenes.
- **Promoted `4c9bf4ce-xtajit64.dll` + `e09c9152-libMoltenVK.dylib` + `de7bb972-ntdll.so` (`HB_MVK_NO_GPU_TIMESTAMPS=1 HB_LOCAL_TIMER=1`) to `current` and `release`.**
