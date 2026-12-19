import ctypes as c,sys,subprocess
from types import SimpleNamespace
import adapter as a
if len(sys.argv)==1:
    for mode in 'plain secure early stale wrong_page mismatch failed retry old_session'.split():
        subprocess.run([sys.executable,'-EB',__file__,mode],check=True)
    print('USB28_QUERY_HANDOFF_PASS 9')
    sys.exit()
mode=sys.argv[1]
lib=c.CDLL('../peer25.so');lib.output.restype=c.c_void_p
lib.start(5 if mode=='failed' else 0)
def send(packet):
    for v in packet:n=lib.feed_byte(v)
    return c.string_at(lib.output(),n) if n>0 else b''
if mode=='old_session':
    for previous in (0x4f424326,0x4f424327):
        assert not send(a.frame(1,a.COMMAND,previous)) and not lib.launches()
    assert send(a.frame(1,a.COMMAND,0x4f424328))==a.frame(1,a.EVENT,0x4f424328)
    sys.exit()
p=SimpleNamespace(challenge=b'~}\x00\n\xff\x80A');pages=[]
for seq in range(1,208 if mode=='early' else 212):
    p.seq=seq
    if seq==211 and mode=='wrong_page':p.seq=210
    packet=a.frame(seq,a.command(p));response=send(packet)
    if mode=='wrong_page' and seq==211:break
    if mode=='retry' and seq==211:assert send(packet)==response
    event=a.decode(p,response)
    if seq>1:pages.append(event[15:])
if len(pages)==210:
    r=a.summary(pages)
    assert r['outcome']==('session_failed' if mode=='failed' else 'captured')
challenge=p.challenge if mode!='mismatch' else b'ABCDEFG'
packet=a.frame(208,bytes.fromhex('0116fc08')+challenge+b'\3') if mode in ('early','stale') else a.frame(212,bytes.fromhex('0116fc08')+challenge+b'\3') if mode=='plain' else a.secure_launch(challenge)
reply=send(packet);expected={'plain':1,'secure':2,'retry':2}.get(mode,0)
assert lib.launches()==expected,mode
if expected:assert reply==a.frame(212,bytes.fromhex('040e3a0116fc00')+challenge+b'\1\5'+bytes(7)+bytes.fromhex('a7ac803f01282800670167016701')+bytes(24))
send(packet);assert lib.launches()==expected
