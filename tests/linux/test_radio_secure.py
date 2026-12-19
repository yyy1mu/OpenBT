from test_radio import Port, frame, run, unittest, patch, complete, request, signal_frame, FINISH, acl, CREDIT
from air import PEER
from time import monotonic

CANCEL = frame(212, bytes.fromhex('0115fc00'))
STREAM = 0x4030201

class SecurePort(Port):
    configured = checked = False
    calls = 0

    def setsockopt(self, level, key, value):
        assert not self.connects and not self.writes and (level,key,value)==(274,4,bytes([4,0]))
        self.configured = True

    def getsockopt(self, *args):
        if args == (274,4,2):
            self.checked = True
            return bytes([3 if self.mode=='weak' else 4, 15 if self.mode=='short' else 16])
        return super().getsockopt(*args)

    def confirm(self, number, deadline):
        self.calls += 1
        assert number == 123456 and 9 < deadline-monotonic() <= 10
        if self.mode == 'timeout': raise TimeoutError()
        return self.mode != 'mismatch'

    def transfer(self, ep, buf, t):
        b = bytes(buf)
        if b == CANCEL: return super().transfer(ep,buf,t)
        self.writes.append(b)
        n = len(self.writes)
        if n == 1:
            assert self.configured and b==frame(212,bytes.fromhex('0116fc38')+self.challenge+b'\3'+bytes([91])*48)
            self.add(bytes.fromhex('04ff051805000000')); self.add(request)
        elif n == 2:
            assert b == frame(1,bytes.fromhex('01090407')+PEER+b'\1',STREAM)
            self.add(bytes([4,51,10])+PEER+(123456).to_bytes(4,'little'))
        elif n == 3:
            rejected = self.mode=='mismatch'
            assert b == frame(2,bytes([1,45 if rejected else 44,4,6])+PEER,STREAM)
            if rejected: self.end(68); return len(buf)
            self.add(bytes([4,14,10,1,44,4,0])+PEER)
            self.add(complete if self.mode=='plain' else complete[:-1]+b'\1')
            if self.mode!='missing': self.add(bytes([4,8,4,0,1,0,2]))
            self.add(signal_frame(10,2,b'\2\0'))
        elif n == 4: self.add(CREDIT);self.add(signal_frame(2,3,b'\1\x10\x40\0'))
        elif n == 5: self.add(CREDIT)
        elif n == 6:
            self.add(signal_frame(4,4,b'A\0\0\0'));self.add(CREDIT);self.add(signal_frame(5,1,b'A'+bytes(5)))
        elif n == 7: self.add(CREDIT)
        elif n == 8:
            assert b==frame(7,acl(64,self.sent),STREAM); self.returned=True;self.add(CREDIT)
        else:
            assert b==frame(8,FINISH,STREAM); self.end(0)
        return len(buf)

class SecureTests(unittest.TestCase):
    def test_run(self):
        for mode in ('ok','split','weak','short','missing','plain','timeout','mismatch'):
            with self.subTest(mode=mode), patch('adapter.secrets.token_bytes',side_effect=lambda n: bytes([91])*n):
                p=SecurePort(mode)
                result=dict(outcome='captured',stopped=True,session='passed',rc=0,windows=[dict(task=4)])
                if mode in ('ok','split'):
                    self.assertTrue(run(p,result,p,confirm=p.confirm))
                    self.assertTrue(p.checked and p.sent)
                else:
                    with self.assertRaises((ValueError,OSError,RuntimeError)): run(p,result,p,confirm=p.confirm)
                    self.assertIsNone(p.sent)
                    if mode!='mismatch': self.assertEqual(p.writes[-1],CANCEL)
                self.assertEqual(p.calls,1)
                self.assertIn('stopped=1',' '.join(p.logs))
                self.assertNotIn('123456',' '.join(p.logs))

    def test_stale_stop(self):
        class Stale(SecurePort):
            def confirm(self, number, deadline):
                self.events.append(frame(212,bytes.fromhex('040e3a0116fc44')+self.challenge+bytes.fromhex('010400000000c7077fa7ac803f01282800670167016701')+bytes(24)))
                return True
        p=Stale('stale')
        result=dict(outcome='captured',stopped=True,session='passed',rc=0,windows=[dict(task=4)])
        with patch('adapter.secrets.token_bytes',side_effect=lambda n: bytes([91])*n):
            with self.assertRaises(RuntimeError): run(p,result,p,confirm=p.confirm)
        self.assertEqual(p.writes[-1], CANCEL)
        self.assertIn('stopped=1 status=68 task=5',' '.join(p.logs))
        self.assertNotIn('stopped=1 status=68 task=4',' '.join(p.logs))
