import sys, collections
sys.path.insert(0, sys.argv[1])
from xtrows import rows
d=sys.argv[2]
thr_t=collections.Counter(); lab_t=collections.Counter(); cbs=collections.defaultdict(lambda:[1e30,0]); span=[1e30,0]
for r in rows(d+'/t55-metal-application-encoders-list.xml'):
    s=int(r['start'][0]); du=int(r['duration'][0])
    thr_t[r['thread'][1]]+=du; lab_t[r['encoder-label'][1]]+=du
    span[0]=min(span[0],s); span[1]=max(span[1],s+du)
sp=(span[1]-span[0])/1e9
print('encode span %.2fs'%sp)
for t,v in thr_t.most_common(8): print('  %7.1f ms/s  %s'%(v/1e6/sp,t))
for t,v in lab_t.most_common(8): print('  %7.1f ms/s  %s'%(v/1e6/sp,t))
# GPU idle gaps
ivs=[]
for r in rows(d+'/t55-metal-gpu-intervals.xml'):
    if 'wine' not in (r['process'][1] or '') or r['state'][1]!='Active': continue
    s=int(r['start'][0]); ivs.append((s,s+int(r['duration'][0]),r['cmdbuffer-id'][1] or r['cmdbuffer-id'][0]))
ivs.sort(); gaps=[]; cur=None
for a,b,c in ivs:
    if cur is None: cur=[a,b,c]; continue
    if a>cur[1]: gaps.append((a-cur[1], cur[2]!=c)); cur=[a,b,c]
    else:
        if b>cur[1]: cur[1]=b; cur[2]=c
tot=sum(g for g,_ in gaps)
print('gaps',len(gaps),'total %.2fs'%(tot/1e9))
for lo,hi in [(0,5e3),(5e3,2e4),(2e4,1e5),(1e5,1e6),(1e6,1e9)]:
    sel=[g for g,_ in gaps if lo<=g<hi]; x=[g for g,c in gaps if lo<=g<hi and c]
    print('  %8.0f-%8.0f us: n=%6d total %.3fs  (cross-cmdbuf n=%d %.3fs)'%(lo/1e3,hi/1e3,len(sel),sum(sel)/1e9,len(x),sum(x)/1e9))
