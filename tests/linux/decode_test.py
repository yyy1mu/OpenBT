import ctypes as c,sys,subprocess,struct
from adapter import summary
if len(sys.argv)==1:
    for m in (0,1,2,3,4,9,11,12):subprocess.run([sys.executable,'-EB',__file__,str(m)],check=True)
    print('USB28_DECODE_PASS modes=8')
    sys.exit()
m=int(sys.argv[1]);lib=c.CDLL('../peer25.so');lib.start(m);buf=(c.c_ubyte*8)();pages=[]
for i in range(210):
    assert lib.obc_probe_report(i,buf)==0
    pages.append(bytes(buf))
def reject(p):
    try:summary(p)
    except ValueError:return
    raise AssertionError('accepted bad snapshot')
if m==4:reject(pages);sys.exit()
r=summary(pages);print(m,r['outcome'],len(r['trials']))
assert r['outcome']=={0:'captured',1:'late',2:'lost',3:'safety_failed',9:'cleanup_failed',11:'cancelled',12:'coverage_insufficient'}[m]
if m==0:
    assert len(r['trials'])==36 and len(r['series_raw'])==176
    for bad in (bytes.fromhex('2900000000010201'),bytes(8),bytes.fromhex('1800000000010000'),bytes.fromhex('0000000003000000')):
        q=pages.copy();q[24]=bad;reject(q)
    for n in range(210):reject(pages[:n])
    for i in range(36):
        p=9+5*i if i<3 else 41+5*(i-3)
        for j in (p,p+2):
            q=pages.copy();q[j]=struct.pack('<Q',int.from_bytes(q[j],'little')^(1 if j==p else 1<<48));reject(q)
    q=pages.copy();q[41:46],q[46:51]=q[46:51],q[41:46];reject(q)
if m in (1,2):
    assert len(r['trials'])==1
    for i in range(41,206):
        q=pages.copy();q[i]=b'\1'+bytes(7);reject(q)
import json
from report import report
def replay(r):return report('USB28_READBACK_COMPLETE '+json.dumps(r)+' ANALOG_TX_UNMEASURED')
assert replay(r)['outcome']==r['outcome']
try:replay(dict(r,rc=999))
except ValueError:pass
else:raise AssertionError('changed readback')

if m==11:
    assert r['session']=='skipped'
    q=pages.copy()
    for i in (1,4):q[i]=q[i][:4]+struct.pack('<i',-140)
    assert summary(q)['outcome']=='cancelled'
    q[25]=bytes([1])+q[25][1:]; reject(q)
if m==0:
    q=pages.copy();q[25]=bytes([0])+q[25][1:];q[24]=bytes.fromhex('000000007f000000');reject(q)
    q=pages.copy();q[0]=b'USB21'+q[0][5:];reject(q)
