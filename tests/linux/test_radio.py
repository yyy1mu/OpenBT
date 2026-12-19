import unittest, errno, struct
from unittest.mock import patch
from air import acl,signal_frame,CREDIT,FINISH,TARGET,PSM
from adapter import frame
from test_air import request,complete
from radio import run

def success_trace(secure=False):
    return struct.pack('<iI12BHH',0,1000,0,7 if secure else 8,0,31 if secure else 15,3,1,98,0,99,0,0,0,6,5)

class Peer:
    sent=None
    connects=0
    def connect_ex(self,addr):
        assert addr==(TARGET,PSM) and self.ready
        self.connects+=1
        return errno.EINPROGRESS
    def getpeername(self):return TARGET,PSM
    def getsockopt(self,*args):return 0
    def send(self,data):
        self.sent=data;self.add(acl(65,data));return len(data)
    def recv(self,n):
        if not self.returned:raise BlockingIOError()
        return self.sent if self.mode!='wrong' else b'x'
class Port(Peer):
    challenge=b'\x01\x02\x03\x04abc';seq=211
    def __init__(self,mode):
        self.mode=mode;self.logs=[];self.note=self.logs.append;self.events=[];self.counter=0;self.writes=[];self.ready=False;self.returned=False
    def add(self,h):
        self.counter+=1;self.events.append(frame(self.counter,h,0x4030201))
    def end(self,rc):
        trace=bytes(24) if rc else success_trace(getattr(self,'configured',False))
        self.events.append(frame(212,bytes.fromhex('040e3a0116fc')+bytes([rc])+self.challenge+bytes([self.mode!='unsafe'])+bytes.fromhex('0500000000c7077fa7ac803f01282800670167016701')+trace))
    def transfer(self,ep,buf,t):
        b=bytes(buf);self.writes.append(b);n=len(self.writes)
        if b==frame(212,bytes.fromhex('0115fc00')):self.events=[];self.end(68)
        elif n==1:
            assert b==frame(212,bytes.fromhex('0116fc08')+self.challenge+b'\3')
            if self.mode=='early':self.end(3)
            else:self.add(bytes.fromhex('04ff051805000000'));self.add(request)
        elif n==2:
            assert b==frame(1,bytes.fromhex('0109040711000000000201'),0x4030201)
            self.add(complete);self.add(signal_frame(10,2,b'\2\0'))
        elif n==3:self.add(CREDIT);self.add(signal_frame(2,3,b'\1\x10\x40\0'))
        elif n==4:self.add(CREDIT)
        elif n==5:self.add(signal_frame(4,4,b'A\0\0\0'));self.add(CREDIT);self.add(signal_frame(5,1,b'A'+bytes(5)))
        elif n==6:self.add(CREDIT)
        elif n==7:
            assert b==frame(6,acl(64,self.sent),0x4030201);self.returned=True;self.add(CREDIT)
        else:assert b==frame(7,FINISH,0x4030201);self.end(0)
        return len(buf)
    def read(self,t):
        if not self.events:raise TimeoutError()
        self.ready=True
        if self.mode=='interrupt' and len(self.writes)==2:raise InterruptedError()
        b=b''.join(self.events);self.events=[]
        if self.mode=='split' and len(b)>9:self.events.append(b[9:]);return b[:9]
        return b
class Tests(unittest.TestCase):
    def test_flow(self):
        for mode in ['ok','split','wrong','unsafe','early','interrupt','failed']:
            with self.subTest(mode=mode):
                p=Port(mode);result=dict(outcome='captured',stopped=True,session='passed',rc=int(mode=='failed'),windows=[dict(task=4)])
                if mode in ('ok','split'):self.assertTrue(run(p,result,p))
                else:
                    with self.assertRaises((ValueError,OSError,RuntimeError)):run(p,result,p)
                self.assertEqual(p.connects,int(mode not in ('failed','early')))
                if mode=='failed':self.assertFalse(p.writes)
                if mode in ('wrong','interrupt'):self.assertEqual(p.writes[-1],frame(212,bytes.fromhex('0115fc00')))
                if mode not in ('unsafe','failed'):self.assertIn('stopped=1',' '.join(p.logs))
if __name__=='__main__':unittest.main()
