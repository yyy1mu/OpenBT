import unittest
from struct import pack, unpack
from air import CREDIT, PSM, acl, signal_frame
from test_bond33 import KEY, ASK, DONE, CHANGE, request, complete
from sdp34 import Server, RECORD, pdu
from l2cap34 import Link, Fragments, split

ALL = bytes.fromhex('3503191124ffff35050a0000ffff')

class ServiceTests(unittest.TestCase):
    def test_full_lookup(self):
        server=Server(); part=b'\0'; data=b''
        for tid in range(1,20):
            res=server.reply(pdu(6,tid,ALL+part),48)
            self.assertLessEqual(len(res),48)
            self.assertEqual(res[:5],pack('>BHH',7,tid,len(res)-5))
            n=int.from_bytes(res[5:7],'big');data+=res[7:7+n];part=res[7+n:]
            self.assertEqual(part[0],len(part)-1)
            if part==b'\0':break
        self.assertTrue(1<tid<19);self.assertEqual(part,b'\0')
        self.assertIn(b'OmniCore Keyboard',data)
        for h in ('0900013503191124','190100090011','190100090013','0902020840','05010906a101'):
            self.assertIn(bytes.fromhex(h),data)
        self.assertEqual(data[-len(RECORD):],RECORD)
    def test_search_and_select(self):
        s=Server();query=bytes.fromhex('3503191124000100')
        self.assertEqual(s.reply(pdu(2,1,query),100),pdu(3,1,bytes.fromhex('000100010001000000')))
        self.assertEqual(s.reply(pdu(2,2,query.replace(b'\x24',b'\x01')),100),pdu(3,2,bytes(5)))
        res=s.reply(pdu(4,3,bytes.fromhex('00010000ffff350309010000')),100)
        self.assertIn(b'OmniCore Keyboard',res);self.assertNotIn(bytes.fromhex('190100090011'),res)
        self.assertEqual(s.reply(pdu(4,4,bytes.fromhex('00010001ffff350309010000')),100),pdu(1,4,b'\0\2'))
    def test_invalid(self):
        s=Server();part=s.reply(pdu(6,1,ALL+b'\0'),48);token=part[7+int.from_bytes(part[5:7],'big'):]
        self.assertEqual(s.reply(pdu(6,2,ALL.replace(b'\x24',b'\x01')+token),48),pdu(1,2,b'\0\5'))
        for raw in (b'',ALL,ALL+b'\x01\xff',ALL+b'\0\0',ALL[:5]+b'\0\6'+ALL[7:]+b'\0'):
            self.assertEqual(Server().reply(pdu(6,9,raw),48)[0],1)
        self.assertEqual(s.reply(pdu(6,3,ALL),48)[:1],b'\1')
        self.assertEqual(s.reply(pdu(6,3,ALL)[:-2],48),pdu(1,3,b'\0\4'))

class LinkTests(unittest.TestCase):
    def test_fragments(self):
        for n in (0,1,23,24,48,80,672):
            data=bytes(i%251 for i in range(n));rx=Fragments();packets=list(split(65,data))
            self.assertEqual(len(packets),(n+30)//27)
            for i,h in enumerate(packets):
                self.assertEqual(h[2],16 if i else 32);self.assertLessEqual(len(h),32)
                self.assertEqual(rx.feed(h),(65,data) if i==len(packets)-1 else None)
    def test_malformed(self):
        a,b=split(65,bytes(24))
        for seq in ((b,), (a,a), (a,b[:-1]), (a,b[:3]+b'\2\0xx'),(a[:5],),(a[:1]+b'\2'+a[2:],),(a[:5]+b'\xff\xff'+a[7:],)):
            rx=Fragments()
            with self.assertRaises(ValueError):
                for h in seq:rx.feed(h)
    def setUp(self):
        self.log=[];self.ch=Link(KEY,self.log.append)
        for h in (request,ASK,DONE,complete[:-1]+b'\1',CHANGE):self.ch.event(h)
    def open(self,psm,remote):
        e=self.ch.event;h=e(signal_frame(2,3,pack('<HH',psm,remote)))
        local,src,result,status=unpack('<HHHH',h[13:]);self.assertEqual((src,result,status),(remote,0,0))
        cfg=e(CREDIT);self.assertEqual(cfg[9],4)
        self.assertIsNone(e(signal_frame(4,5,pack('<HH',local,0))))
        self.assertEqual(e(CREDIT)[9],5)
        self.assertIsNone(e(signal_frame(5,cfg[10],pack('<HHH',local,0,0))))
        self.assertIsNone(e(CREDIT));return local
    def test_channels(self):
        e=self.ch.event;e(signal_frame(10,1,b'\2\0'));e(CREDIT)
        echo=self.open(PSM,64);sdp=self.open(1,65);self.assertNotEqual(echo,sdp)
        h=e(acl(sdp,pdu(6,9,ALL+b'\0')));rx=Fragments()
        self.assertIsNone(rx.feed(h))
        for part in split(echo,self.ch.token):self.assertIsNone(e(part))
        complete=[]
        while self.ch.flight:
            self.assertFalse(self.ch.acked);h=e(CREDIT)
            if h:
                msg=rx.feed(h)
                if msg:complete.append(msg)
        self.assertEqual(complete[0][0],65);self.assertIn(b'OmniCore Keyboard',complete[0][1])
        self.assertEqual(complete[1],(64,self.ch.token));self.assertTrue(self.ch.acked)
        self.assertEqual(e(signal_frame(6,7,pack('<HH',sdp,65)))[9],7);e(CREDIT)
        with self.assertRaises(ValueError):e(acl(sdp,b'abc'))
    def test_refuse_hid_and_unknown(self):
        for psm in (17,19,7):
            h=self.ch.event(signal_frame(2,1,pack('<HH',psm,64)))
            self.assertEqual(unpack('<HHHH',h[13:]),(0,64,2,0));self.ch.event(CREDIT)
        with self.assertRaises(ValueError):self.ch.event(CREDIT)


XML = b"""Searching for HID ...
<record>
<attribute id="0x0000"><uint32 value="0x00010000"/></attribute>
<attribute id="0x0001"><sequence><uuid value="0x1124"/></sequence></attribute>
<attribute id="0x0004"><sequence><sequence><uuid value="0x0100"/><uint16 value="0x0011"/></sequence><sequence><uuid value="0x0011"/></sequence></sequence></attribute>
<attribute id="0x000d"><sequence><sequence><sequence><uuid value="0x0100"/><uint16 value="0x0013"/></sequence><sequence><uuid value="0x0011"/></sequence></sequence></sequence></attribute>
<attribute id="0x0100"><text value="OmniCore Keyboard"/></attribute>
<attribute id="0x0202"><uint8 value="0x40"/></attribute>
</record>"""

class DiscoveryTests(unittest.TestCase):
    def test_validate(self):
        from discover34 import inspect_search
        self.assertTrue(inspect_search(XML))
        for word in (b'OmniCore Keyboard', b'0x1124', b'0x0011', b'0x0013', b'0x00010000',b'0x40',b'0x000d'):
            self.assertFalse(inspect_search(XML.replace(word,b'xxxxx')))
        for bad in (XML+XML,XML[:-3],XML.replace(b'0x0013',b'0x0011'),b''):
            self.assertFalse(inspect_search(bad))

    def test_fresh_only(self):
        from discover34 import Search
        import radio
        from test_watch import STARTUP
        from test_bond33 import BindingPort
        p=BindingPort('ok',True)
        with self.assertRaises(ValueError):radio.run(p,STARTUP,p,discovery=Search())
        self.assertFalse(p.writes)

    def test_blueZ_record(self):
        import ctypes as c
        lib=c.CDLL('libbluetooth.so.3')
        lib.sdp_extract_pdu.argtypes=[c.c_char_p,c.c_int,c.POINTER(c.c_int)]
        lib.sdp_extract_pdu.restype=c.c_void_p
        lib.sdp_record_free.argtypes=[c.c_void_p]
        lib.sdp_get_string_attr.argtypes=[c.c_void_p,c.c_uint,c.c_char_p,c.c_int]
        n=c.c_int();record=lib.sdp_extract_pdu(RECORD,len(RECORD),c.byref(n))
        self.assertTrue(record)
        try:
            self.assertEqual(n.value,len(RECORD))
            name=c.create_string_buffer(128)
            self.assertEqual(lib.sdp_get_string_attr(record,0x100,name,len(name)),0)
            self.assertEqual(name.value,b'OmniCore Keyboard')
        finally:
            lib.sdp_record_free(record)

    def test_search_waits_for_close(self):
        from discover34 import Search
        from unittest.mock import Mock, patch
        from pathlib import Path
        import tempfile
        log=[];link=Mock(ready=True,rx=Mock(continued=3),tx_continued=3,token=bytes(80),peak=2,sdp_requests=1,channels={66:Mock(psm=1)})
        process=Mock(returncode=0);process.poll.return_value=0
        process.communicate.return_value=(XML,None)
        with tempfile.TemporaryDirectory(dir='.') as tmp,patch('live.ROOT',Path(tmp)),patch('subprocess.Popen',return_value=process):
            s=Search();self.assertFalse(s.step(link,log.append));self.assertFalse(s.step(link,log.append))
            link.channels={};self.assertTrue(s.step(link,log.append));s.close()
            self.assertTrue((Path(tmp)/'keyboard.xml').is_file())


class SecurityTests(unittest.TestCase):
    def test_security_wait(self):
        import radio
        from unittest.mock import patch
        from test_bond33 import BindingPort, STARTUP
        class Port(BindingPort):
            reads=0
            def getsockopt(self,*args):
                if args!=(274,4,2):return super().getsockopt(*args)
                self.reads+=1
                if self.mode=='slow' and self.reads>1:return bytes([4,16])
                return {'slow':bytes([4,0]),'stalled':bytes([4,0]),'low':bytes([3,16]),
                        'short':bytes([4,15]),'bad':bytes([4])}[self.mode]
            def send(self,data):
                assert self.mode=='slow' and self.reads==2
                return super().send(data)
        for mode in ('slow','low','short','bad','stalled'):
            with self.subTest(mode=mode),patch('adapter.secrets.token_bytes',side_effect=lambda n:bytes([91])*n):
                p=Port(mode,True)
                args=dict(bond=True,key=KEY,ack_watch=True,start_diag=True)
                if mode=='slow':
                    self.assertTrue(radio.run(p,STARTUP,p,**args))
                    self.assertTrue(p.sent)
                else:
                    with self.assertRaises(ValueError):radio.run(p,STARTUP,p,**args)
                    self.assertIsNone(p.sent)
                    self.assertIn('stopped=1',' '.join(p.logs))
                    if mode!='stalled':self.assertEqual(p.reads,1)
                logs=' '.join(p.logs)
                self.assertIn('BT_SECURITY',logs)
                self.assertNotIn(KEY.hex(),logs)
                self.assertNotIn(p.challenge.hex(),logs)

    def test_no_exception_content(self):
        from discover34 import failure_site
        try:
            raise ValueError('do-not-log-this')
        except ValueError as exc:
            detail=failure_site(exc)
        self.assertIn('ValueError',detail)
        self.assertIn('test_usb34.py',detail)
        self.assertNotIn('do-not-log-this',detail)
