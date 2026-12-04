import sys, xml.etree.ElementTree as ET
def rows(path):
    cols=None; ids={}
    for ev,el in ET.iterparse(path, events=('end',)):
        if el.tag=='schema':
            cols=[c.findtext('mnemonic') for c in el.findall('col')]
        elif el.tag=='row':
            out={}
            for i,ch in enumerate(list(el)):
                if i>=len(cols): break
                # collect ids in subtree
                for sub in ch.iter():
                    sid=sub.get('id')
                    if sid is not None:
                        ids[sid]=(sub.text if len(sub)==0 else None, sub.get('fmt'))
                if ch.tag=='sentinel': v=(None,None)
                elif ch.get('ref') is not None: v=ids.get(ch.get('ref'),(None,None))
                else: v=(ch.text if len(ch)==0 else None, ch.get('fmt'))
                out[cols[i]]=v
            yield out
            el.clear()
if __name__=='__main__':
    for i,r in enumerate(rows(sys.argv[1])):
        if i>=int(sys.argv[2]): break
        print({k:(v[1] or v[0]) for k,v in r.items()})
