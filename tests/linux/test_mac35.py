import unittest
from unittest.mock import Mock, patch
import air, bond33, radio
from test_bond33 import KEY, CHANGE, request, complete
from test_watch import STARTUP
from test_radio import Port
from adapter import frame
MAC='02:00:00:00:00:22'
ADDR=bytes.fromhex('220000000002')

class MacTest(unittest.TestCase):
    def test_no_default_or_wildcard(self):
        for address in ('','00:00:00:00:00:00','FF:FF:FF:FF:FF:FF',air.TARGET,MAC+':00',MAC[:-1]):
            p=Port('bad')
            with self.assertRaises(ValueError):radio.run(p,STARTUP,None,key=KEY,ack_watch=True,start_diag=True,bond=True,external=address)
            self.assertFalse(p.writes)
    def test_isolated(self):
        vault=Mock();vault.get_locked.return_value=False;vault.search_sync.return_value=[]
        bond33.Vault(vault,peer=MAC).read()
        self.assertEqual(vault.search_sync.call_args.args[1],dict(local=air.TARGET,peer=MAC,type='08'))
        self.assertEqual(bond33.ATTRS['peer'],air.SOURCE)
    def test_wrong_hci_address(self):
        ch=air.Channel(bond=True,key=KEY,peer=ADDR)
        with self.assertRaises(ValueError):ch.event(request)
        self.assertEqual(ch.event(request.replace(air.PEER,ADDR)),bytes.fromhex('0109040722000000000201'))
        with self.assertRaises(ValueError):ch.event(bytes([4,23,6])+air.PEER)
    def test_no_socket(self):
        class Board(Port):
            def transfer(self,ep,buf,t):
                self.writes.append(bytes(buf))
                if len(self.writes)==1:self.add(bytes.fromhex('04ff051805000000'));self.add(request)
                else:self.events.append(frame(212,bytes.fromhex('040e3a011afc44')+self.challenge+bytes.fromhex('010500000000c7077fa7ac803f01282800670167016701')+bytes(24)))
                return len(buf)
        p=Board('reject')
        with patch('radio.secrets.token_bytes',side_effect=lambda n:bytes([91])*n),patch('socket.socket',side_effect=AssertionError),self.assertRaisesRegex(ValueError,'connection request'):
            radio.run(p,STARTUP,None,key=KEY,bond=True,start_diag=True,ack_watch=True,external=MAC)
        self.assertEqual(p.writes,[frame(212,bytes.fromhex('011afc3e')+p.challenge+b'\5'+bytes([91])*48+ADDR),frame(212,bytes.fromhex('0115fc00'))])
        self.assertIn('stopped=1',' '.join(p.logs))
    def test_enroll_and_reconnect(self):
        from mac35 import MacLink
        from test_usb34 import LinkTests
        from air import CREDIT,acl
        for enroll in (False,True):
            ch=MacLink(MAC,None if enroll else KEY,print,(lambda n:n==789123) if enroll else None,hid=not enroll)
            e=ch.event
            e(request.replace(air.PEER,ADDR))
            if enroll:
                self.assertEqual(e(bytes([4,51,10])+ADDR+(789123).to_bytes(4,'little')),bytes([1,44,4,6])+ADDR)
                e(bytes([4,14,10,1,44,4,0])+ADDR)
            else:
                self.assertEqual(e(bytes([4,23,6])+ADDR),bytes([1,11,4,22])+ADDR+KEY)
                e(bytes([4,14,10,1,11,4,0])+ADDR)
            e(complete[:-1].replace(air.PEER,ADDR)+b'\1');e(CHANGE)
            if enroll:e(bytes([4,24,23])+ADDR+KEY+b'\10')
            self.ch=ch;cid=LinkTests.open(self,air.PSM,64)
            with patch('mac35.monotonic',side_effect=[10+i for i in range(6)]):
                for i in range(1 if enroll else 6):
                    token=b'M35?'+bytes([i])+bytes(range(12))
                    self.assertEqual(e(acl(cid,token)),acl(64,token));e(CREDIT)
                    self.assertFalse(ch.done)
                    with self.assertRaises(ValueError):e(acl(cid,token))
            self.assertEqual(ch.enabled,not enroll);self.assertFalse(ch.used)
            if not enroll:
                LinkTests.open(self,17,65);LinkTests.open(self,19,66)
                self.assertTrue(ch.hid_ready)
            e(acl(cid,b'M35!'+token[4:]));self.assertTrue(ch.done)

    def test_usb_to_external_echo(self):
        from test_bond33 import BindingPort
        from air import CREDIT, FINISH, acl, signal_frame
        from test_watch import report
        import struct
        class External(BindingPort):
            def transfer(self,ep,buf,t):
                b=bytes(buf);n=len(self.writes);self.writes.append(b)
                if b==frame(212,bytes.fromhex('0115fc00')):
                    self.events.clear();self.end(68)
                elif not n:
                    assert b==frame(212,bytes.fromhex('011afc3e')+self.challenge+bytes([5 if self.reconnect else 4])+bytes([91])*48+ADDR)
                    self.add(bytes.fromhex('04ff051805000000'));self.add(request.replace(air.PEER,ADDR))
                elif n==1:
                    assert b==frame(1,bytes.fromhex('01090407')+ADDR+b'\1',self.stream)
                    self.add(bytes([4,23,6])+ADDR if self.reconnect else bytes([4,51,10])+ADDR+(123456).to_bytes(4,'little'))
                elif n==2:
                    assert b==frame(2,bytes([1,11,4,22])+ADDR+KEY if self.reconnect else bytes([1,44,4,6])+ADDR,self.stream)
                    self.add(bytes([4,14,10,1,11 if self.reconnect else 44,4,0])+ADDR)
                    self.add(complete[:-1].replace(air.PEER,ADDR)+b'\1');self.add(CHANGE)
                    if not self.reconnect:self.add(bytes([4,24,23])+ADDR+KEY+b'\10')
                    self.add(signal_frame(2,3,b'\1\x10\x40\0'))
                elif n==3:self.add(CREDIT)
                elif n==4:
                    self.add(signal_frame(4,4,b'A\0\0\0'));self.add(CREDIT);self.add(signal_frame(5,1,b'A'+bytes(5)))
                elif n==5:
                    self.add(CREDIT);self.add(acl(65,b'M35?'+bytes(13)))
                elif n<6+self.need:
                    serial=n-6;body=bytes([serial])+bytes(12)
                    assert b==frame(n,acl(64,b'M35?'+body),self.stream)
                    self.add(CREDIT)
                    self.add(acl(65,b'M35!'+body if serial+1==self.need else b'M35?'+bytes([serial+1])+bytes(12)))
                elif n==6+self.need:
                    assert b==frame(n,FINISH,self.stream);self.end(0)
                elif n==7+self.need:
                    assert b==frame(213,bytes.fromhex('0118fc08')+self.route)
                    self.events.append(report(route=self.route,seq=213))
                else:
                    assert b==frame(214,bytes.fromhex('0119fc08')+self.route)
                    data=struct.pack('<BiI8I5B',24,0,0,1,2,3,4,2,2,2,2,6,6,4,6,67)
                    self.events.append(frame(214,bytes.fromhex('040e3a0119fc00')+self.route+data))
                return len(buf)
        for reconnect in (True,False):
            p=External('ok',reconnect);p.need=6 if reconnect else 1
            with patch('mac35.monotonic',side_effect=range(6)),patch('radio.secrets.token_bytes',side_effect=lambda n:bytes([91])*n),patch('socket.socket',side_effect=AssertionError):
                result=radio.run(p,STARTUP,None,key=KEY if reconnect else None,confirm=None if reconnect else p.confirm,
                                bond=True,start_diag=True,ack_watch=True,external=MAC)
            log=' '.join(p.logs)
            self.assertEqual(result,True if reconnect else KEY)
            self.assertIn('MAC_PAGE_READY',log);self.assertIn('stop=89750,89750',log)
            self.assertIn('sc_start stage=queued error=0',log)
            for token in ('123456',KEY.hex(),'BT_SECURITY',p.challenge.hex()):self.assertNotIn(token,log)

    def test_no_input(self):
        from mac35 import MacLink
        ch=MacLink(MAC,KEY,lambda s:None,None)
        for command in (b'\x41',b'\x49\x08\0'):
            self.assertEqual(ch.control(command),b'\x03')
        with self.assertRaises(RuntimeError):ch.one()

    def test_hid_requires_opt_in(self):
        from mac35 import MacLink
        with self.assertRaises(ValueError):MacLink(MAC,None,print,lambda n:False,hid=True)
        ch=MacLink(MAC,KEY,print,None)
        self.assertFalse(ch.accepts(17))

    def test_incomplete_enrollment(self):
        import mac35,tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as root:
            path=Path(root)/'host';path.mkdir()
            vault=Mock();vault.read.return_value=None
            with patch('mac35.live.ROOT',path),patch('mac35.terminal'),patch('mac35.check_usb',return_value=('2-2',None,12)),patch('mac35.bond33.Vault',return_value=vault),patch('mac35.pair.load'),patch('mac35.pair._claim',side_effect=RuntimeError('air trial failed')):
                with self.assertRaises(RuntimeError):mac35.execute((2,68),MAC,True)
                vault.save.assert_not_called()
                self.assertIn('CHECK_MAC_BINDING',next(Path(root).glob('mac35-*/trial')).read_text())
                with self.assertRaisesRegex(RuntimeError,'cold boot'):mac35.execute((2,68),MAC,True)
