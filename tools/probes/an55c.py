import sys, collections
sys.path.insert(0, sys.argv[1])
from xtrows import rows
d=sys.argv[2]
enc={}
for r in rows(d+'/t55-metal-application-encoders-list.xml'):
    enc[r['encoder-id'][1] or r['encoder-id'][0]]=(r['encoder-label'][1] or '').replace(' BlitEncoder','').replace(' RenderEncoder','').replace(' ComputeEncoder','')
ivs=[]
for r in rows(d+'/t55-metal-gpu-intervals.xml'):
    if 'wine' not in (r['process'][1] or '') or r['state'][1]!='Active': continue
    s=int(r['start'][0]); ivs.append((s,s+int(r['duration'][0]),enc.get(r['encoder-id'][1] or r['encoder-id'][0],'?'),r['channel-name'][1]))
ivs.sort(); cur=None; pair=collections.Counter(); pairn=collections.Counter()
for a,b,l,ch in ivs:
    if cur is None: cur=[a,b,l]; continue
    if a>cur[1]:
        g=a-cur[1]
        if g>=20000: pair[(cur[2],l)]+=g; pairn[(cur[2],l)]+=1
        cur=[a,b,l]
    elif b>cur[1]: cur[1]=b; cur[2]=l
print('gaps>=20us by (before -> after), total ms over trace')
for k,v in pair.most_common(15): print('  %8.1f ms  n=%5d  avg %4.0f us  %s -> %s'%(v/1e6,pairn[k],v/pairn[k]/1e3,k[0],k[1]))
