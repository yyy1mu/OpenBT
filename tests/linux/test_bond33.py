import unittest
from unittest.mock import patch
from air import Channel, PEER, CREDIT, FINISH, acl, signal_frame
from adapter import frame
from test_radio import request, complete, success_trace
from test_radio_secure import SecurePort
from test_watch import STARTUP, report
import radio
import struct

KEY=bytes(range(16))
ASK=bytes([4,23,6])+PEER
ANSWER=bytes([1,11,4,22])+PEER+KEY
DONE=bytes([4,14,10,1,11,4,0])+PEER
NOTIFY=bytes([4,24,23])+PEER+KEY+b'\x08'
CHANGE=bytes([4,8,4,0,1,0,2])

class BindingPort(SecurePort):
    def __init__(self,mode,reconnect=False,seq=211):
        super().__init__(mode)
        self.seq=seq
        self.start=seq+1
        self.task=5+(seq-211)//4
        self.reconnect=reconnect
        self.stream=int.from_bytes(self.challenge[:4],'little')
        self.route=self.challenge[:4]+self.task.to_bytes(4,'little')
    def add(self,h):
        self.counter+=1
        self.events.append(frame(self.counter,h,self.stream))
    def end(self,rc):
        self.events.append(frame(self.start,bytes.fromhex('040e3a011afc')+bytes([rc])+self.challenge+bytes([self.mode!='unsafe'])+self.route[4:]+bytes.fromhex('00c7077fa7ac803f01282800670167016701')+success_trace(True)))
    def transfer(self,ep,buf,t):
        b=bytes(buf);self.writes.append(b);n=len(self.writes)
        if b==frame(self.start,bytes.fromhex('0115fc00')):
            self.events=[];self.end(68)
        elif n==1:
            assert self.configured and b==frame(self.start,bytes.fromhex('011afc3e')+self.challenge+bytes([5 if self.reconnect else 4])+bytes([91])*48+PEER)
            self.add(bytes.fromhex('04ff0518')+self.route[4:]); self.add(request)
        elif n==2:
            assert b==frame(1,bytes.fromhex('01090407')+PEER+b'\1',self.stream)
            self.add(ASK if self.reconnect and self.mode!='fallback' else bytes([4,51,10])+PEER+(123456).to_bytes(4,'little'))
        elif n==3:
            assert b==frame(2,ANSWER if self.reconnect else bytes([1,44,4,6])+PEER,self.stream)
            self.add(DONE if self.reconnect else bytes([4,14,10,1,44,4,0])+PEER)
            self.add(complete[:-1]+b'\1');self.add(CHANGE)
            if not self.reconnect:self.add(NOTIFY if self.mode!='badtype' else NOTIFY[:-1]+b'\x07')
            self.add(signal_frame(10,2,b'\2\0'))
        elif n==4:self.add(CREDIT);self.add(signal_frame(2,3,b'\1\x10\x40\0'))
        elif n==5:self.add(CREDIT)
        elif n==6:self.add(signal_frame(4,4,b'A\0\0\0'));self.add(CREDIT);self.add(signal_frame(5,1,b'A'+bytes(5)))
        elif n==7:self.add(CREDIT)
        elif n==8:
            assert b==frame(7,acl(64,self.sent),self.stream);self.returned=True;self.add(CREDIT)
        elif n==9:
            assert b==frame(8,FINISH,self.stream);self.end(0)
        elif n==10:
            assert b==frame(self.start+1,bytes.fromhex('0118fc08')+self.route)
            self.events.append(report(route=self.route,seq=self.start+1))
        else:
            assert b==frame(self.start+2,bytes.fromhex('0119fc08')+self.route)
            data=struct.pack('<BiI8I5B',24,0,0,1,2,3,4,2,2,2,2,6,6,4,6,67)
            self.events.append(frame(self.start+2,bytes.fromhex('040e3a0119fc00')+self.route+data))
        return len(buf)

class BondTests(unittest.TestCase):
    def test_flow(self):
        for mode,reconnect,seq in [('ok',False,211),('split',True,215),('ok',True,211),('fallback',True,215),('weak',True,211),('badtype',False,211),('unsafe',False,211)]:
            with self.subTest(mode=mode),patch('adapter.secrets.token_bytes',side_effect=lambda n:bytes([91])*n):
                p=BindingPort(mode,reconnect,seq)
                args=dict(bond=True,key=KEY if reconnect else None,confirm=None if reconnect else p.confirm,ack_watch=True,start_diag=True)
                if mode in ('ok','split'):
                    result=radio.run(p,STARTUP,p,**args)
                    self.assertEqual(result,True if reconnect else KEY)
                    self.assertEqual(p.calls,int(not reconnect));self.assertTrue(p.checked and p.sent)
                    self.assertEqual(len(p.writes),11)
                else:
                    with self.assertRaises((ValueError,RuntimeError)):radio.run(p,STARTUP,p,**args)
                self.assertIn('stopped=',' '.join(p.logs))
                for value in ('123456',KEY.hex(),p.challenge.hex()):self.assertNotIn(value,' '.join(p.logs))
    def test_reject(self):
        for h in (ASK[:-1]+b'\0',NOTIFY,complete,CHANGE):
            ch=Channel(bond=True,key=KEY);ch.event(request)
            with self.assertRaises(ValueError):ch.event(h)
        for key in (b'',bytes(16),KEY[:-1]):
            with self.assertRaises(ValueError):Channel(bond=True,key=key)


class LifeTests(unittest.TestCase):
    def test_storage(self):
        import bond33
        from unittest.mock import Mock
        collection=Mock();collection.get_locked.return_value=False
        vault=bond33.Vault(collection)
        collection.search_sync.return_value=[]
        self.assertIsNone(vault.read())
        item=Mock();item.get_locked.return_value=False
        item.get_secret.return_value.get_text.return_value=KEY.hex()
        def create(coll,schema,attrs,label,value,flags,cancel):
            self.assertEqual(value.get_text(),KEY.hex())
            self.assertEqual(int(flags),0)
            self.assertEqual(attrs['type'],'08')
            collection.search_sync.return_value=[item]
            return item
        with patch('bond33.create',side_effect=create) as op:
            vault.save(KEY);self.assertEqual(vault.read(),KEY)
            with self.assertRaises(RuntimeError):vault.save(KEY)
            self.assertEqual(op.call_count,1)
        for bad in ('', '0'*32, '0'*30,'z'*32):
            item.get_secret.return_value.get_text.return_value=bad
            with self.assertRaises(RuntimeError):vault.read()
        collection.search_sync.return_value=[item,item]
        with self.assertRaises(RuntimeError):vault.read()
        collection.get_locked.return_value=True
        with self.assertRaises(RuntimeError):vault.read()
    def test_cycle(self):
        import bond33
        from unittest.mock import Mock
        for first,stored,fail in [(True,None,False),(False,KEY,False),(True,KEY,False),(False,None,False),(True,None,True)]:
            vault=Mock();vault.read.return_value=stored
            def save(k):vault.read.return_value=k
            vault.save.side_effect=save
            def trial(port,boot,key):
                if fail:raise RuntimeError('failed stop')
                return True if key is not None else KEY
            p=Mock();p.seq=211
            with patch('bond33.trial',side_effect=trial) as run,patch('bond33.require_peer'),patch('bond33.wait_idle'),patch('bond33.advance') as step:
                if fail or first==(stored is not None):
                    with self.assertRaises(RuntimeError):bond33.cycle(p,STARTUP,vault,first)
                    vault.save.assert_not_called();step.assert_not_called()
                else:
                    bond33.cycle(p,STARTUP,vault,first)
                    self.assertEqual(vault.save.call_count,int(first));step.assert_called_once()
                    self.assertEqual([c.args[2] for c in run.call_args_list],[stored,KEY])
    def test_advance(self):
        import bond33
        from unittest.mock import Mock
        for bad in (False,True):
            p=Mock();p.seq=211;p.challenge=bytes(range(7));fresh=b'abcdefg'
            data=frame(215,bytes.fromhex('040e140114fc00')+fresh+b'\xd1'+bytes(8))
            p.read.side_effect=[TimeoutError(),data[:7],data[7:]+bytes(bad)]
            with patch('bond33.secrets.token_bytes',return_value=fresh),patch('radio.write') as write:
                if bad:
                    with self.assertRaises(ValueError):bond33.advance(p,{'snapshot':'00'*8})
                    self.assertEqual(p.seq,211)
                else:
                    bond33.advance(p,{'snapshot':'00'*8})
                    self.assertEqual((p.seq,p.challenge),(215,fresh))
                write.assert_called_once_with(p,frame(215,bytes.fromhex('0114fc08')+fresh+b'\xd1'))
