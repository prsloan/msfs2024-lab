#!/bin/sh
# usage: flight-probe.sh <label>   -- 5 s rates + 5 s sample of the game, summarised
lab=${1:-x}; S=$(dirname "$0"); P=$(pgrep -f 'S:\\steamapps\\common\\MSFS2024\\FlightSimulator2024.exe' | head -1)
[ -n "$P" ] || { echo "game not running"; exit 1; }
echo "pid $P  $(date +%T)"; ps -o utime=,time= -p $P | awk '{print "cpu user/total so far:",$1,$2}'
top -l 2 -s 5 -pid $P -stats pid,cpu,threads,faults,csw,pageins 2>/dev/null | grep "^$P" | tail -1 | awk '{printf "last 5s: cpu %s%%  faults +%s  csw +%s\n",$2,$4,$5}'
ps -E -p $P -o command= | tr ' ' '\n' | grep -E "^(WINEDEBUG|MVK_CONFIG_LOG_LEVEL)=" | tr '\n' ' '; echo
sample $P 5 -f $S/sample-$lab.txt >/dev/null 2>&1
python3 - $S/sample-$lab.txt <<'PY'
import re,sys,collections
L=open(sys.argv[1]).read().split('\n')
# per-thread busy: total samples minus samples whose leaf is a blocking syscall
block=("read ","__ulock_wait2","__psynch_cvwait","swtch_pri","__workq_kernreturn","__select","mach_msg2_trap","semaphore_timedwait_trap","semaphore_wait_signal_trap","__psynch_mutexwait","poll ","kevent","__semwait_signal","start_wqthread")
threads=collections.OrderedDict(); cur=None; stack=[]
for l in L:
    if l.startswith('Total number in stack'): break
    m=re.match(r'^(\s*)(\d+)\s+(Thread_\d+.*)$',l)
    if m: cur=m.group(3)[:60]; threads[cur]=[int(m.group(2)),0,collections.Counter()]; stack=[]; continue
    m=re.match(r'^([\s+!:|]*)(\d+)\s+(.*)$',l)
    if not m or cur is None: continue
    d,n,name=len(m.group(1)),int(m.group(2)),m.group(3)
    while stack and stack[-1][0]>=d: stack.pop()
    stack.append((d,n,name))
# leaf detection: second pass using top-of-stack per thread is complex; approximate via indentation leaves
cur=None; prev=None; leaves=collections.defaultdict(collections.Counter)
rows=[]
for l in L:
    if l.startswith('Total number in stack'): break
    m=re.match(r'^(\s*)(\d+)\s+(Thread_\d+.*)$',l)
    if m: cur=m.group(3)[:60]; rows.append((cur,None,None,None)); continue
    m=re.match(r'^([\s+!:|]*)(\d+)\s+(.*)$',l)
    if m and cur: rows.append((cur,len(m.group(1)),int(m.group(2)),m.group(3)))
for i,(t,d,n,name) in enumerate(rows):
    if d is None: continue
    nxt=rows[i+1] if i+1<len(rows) else (None,None,None,None)
    if nxt[0]!=t or nxt[1] is None or nxt[1]<=d:
        leaves[t][name]+=n
out=[]
for t,(tot,_,_) in threads.items():
    busy=sum(v for k,v in leaves[t].items() if not k.startswith(block))
    if busy>0: out.append((busy,tot,t,leaves[t]))
out.sort(reverse=True)
print("busiest threads (busy samples / total):")
for busy,tot,t,lv in out[:8]:
    top=[ (re.sub(r'\s+\(in ','(',k)[:48],v) for k,v in lv.most_common(12) if not k.startswith(block)][:3]
    print(f"  {busy:5d}/{tot:5d} {t[:40]}  top: {top}")
cat=collections.Counter()
for busy,tot,t,lv in out:
    for k,v in lv.items():
        if k.startswith(block): continue
        if 'AGX' in k or 'agx::' in k or 'MTL' in k or 'Metal' in k: cat['Metal/AGX']+=v
        elif '<unknown binary>' in k: cat['JIT/PE code']+=v
        elif any(s in k for s in ('_sigtramp','sigmask','mprotect','mmap','vm_protect','sigreturn')): cat['signals/mprotect']+=v
        else: cat['native: '+k.split('  (')[0][:30]]+=v
tb=sum(cat.values()) or 1
print("busy split:", ", ".join(f"{k} {100*v/tb:.0f}%" for k,v in cat.most_common(8)))
PY
