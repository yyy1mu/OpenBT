import json,sys
from pathlib import Path

def edges(v,guard,end):
    if type(v)!=int or not 0<=v<2**32: raise ValueError('word')
    a,b=v&65535,v>>16
    if not (a==b==0 or 1<=a<=b<=62500) or end!=(b!=62500): raise ValueError('edges')
    if (guard and 2002 in (a,b)) or (not guard and not a<=2002<=b): raise ValueError('guard')
    return dict(first_low_ns=a*10 if a else None,last_low_ns=b*10 if b else None,guard_high=guard,end_high=end)

def decode(t):
    if t['status'] not in (1,2,3) or t['duration']!=62500: raise ValueError('incomplete')
    h=t['header']
    if h&1023 != (t['source']<<4 | t['target']<<7 | 2): raise ValueError('identity')
    out=dict(source=t['source'],target=t['target'],window_ns=625000,guard_ns=20020)
    for i,k in enumerate(('rx','tx')):
        out[k]=edges(t[k],bool(h&(4096<<i)),bool(h&(1024<<i)))
    return out

if __name__=='__main__':
    data=json.load(sys.stdin)
    print(json.dumps([decode(t) for t in data['trials']],indent=2))
