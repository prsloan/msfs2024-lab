import sys, collections, re
sys.path.insert(0, sys.argv[1])
from xtrows import rows
d=sys.argv[2]
enc={}; cbl=collections.Counter(); encfr={}
lab_count=collections.Counter(); per_frame=collections.defaultdict(collections.Counter)
for r in rows(d+'/t55-metal-application-encoders-list.xml'):
    eid=r['encoder-id'][1] or r['encoder-id'][0]
    lab=(r['encoder-label'][1] or '')
    fr=r['frame-number'][1]
    enc[eid]=lab; lab_count[lab]+=1; per_frame[fr][lab]+=1
nfr=len(per_frame)
print('frames(app):',nfr,'encoders:',sum(lab_count.values()),'per frame %.1f'%(sum(lab_count.values())/max(nfr,1)))
for l,c in lab_count.most_common(25): print('  %7.1f/frame  %s'%(c/nfr,l))
ch_time=collections.Counter(); lab_time=collections.Counter(); ivs=[]
unk=0; n=0
for r in rows(d+'/t55-metal-gpu-intervals.xml'):
    if (r['process'][1] or '').find('wine')<0: continue
    if r['state'][1]!='Active': continue
    s=int(r['start'][0]); du=int(r['duration'][0]); ch=r['channel-name'][1]
    eid=r['encoder-id'][1] or r['encoder-id'][0]
    lab=enc.get(eid)
    if lab is None: unk+=1; lab='?'
    n+=1
    ch_time[ch]+=du; lab_time[(ch,lab)]+=du; ivs.append((s,s+du))
ivs.sort(); busy=0; cur=None
for a,b in ivs:
    if cur is None or a>cur[1]:
        if cur: busy+=cur[1]-cur[0]
        cur=[a,b]
    else: cur[1]=max(cur[1],b)
if cur: busy+=cur[1]-cur[0]
span=(ivs[-1][1]-ivs[0][0])
print('intervals',n,'unmatched',unk,'span %.2fs busy(union) %.2fs = %.0f%%'%(span/1e9,busy/1e9,100*busy/span))
for ch,t in ch_time.most_common(): print('  channel %-10s %.1f ms/s'%(ch,t/1e6/(span/1e9)))
print('top (channel,label) by GPU time, ms per second:')
for (ch,l),t in lab_time.most_common(25): print('  %7.2f  %-9s %s'%(t/1e6/(span/1e9),ch,l))
