import unittest
import struct
from unittest.mock import patch
import radio
from adapter import frame
from test_watch import WatchPort, STARTUP, ROUTE, REQUEST, CANCEL

CMD = frame(214,bytes.fromhex('0119fc08')+ROUTE)
BASE = bytes.fromhex('040e3a0119fc00')+ROUTE
DATA = struct.pack('<BiI8I5B',19,-116,0x80830160,300,40000,0,0,2,16384,0,0,6,5,0,0,0)
class StartPort(WatchPort):
    response=(frame(213,bytes.fromhex('040e040118fc0c')),)
    start=(frame(214,BASE+DATA),)
    def transfer(self,ep,buf,t):
        if bytes(buf)==CMD:
            assert ep==2 and self.writes[-1]==REQUEST and not self.events
            self.writes.append(CMD);self.events.extend(self.start);return len(buf)
        return super().transfer(ep,buf,t)
    def read(self,t):
        if self.writes[-1]==CMD:
            assert 0<t<=0.25
            if not self.events: raise TimeoutError()
            return self.events.pop(0)
        return super().read(t)

def trial(p):
    with patch('adapter.secrets.token_bytes',side_effect=lambda n:bytes([91])*n):
        try: radio.run(p,STARTUP,p,confirm=p.confirm,ack_watch=True,start_diag=True)
        except RuntimeError as exc:
            assert str(exc) in ('air trial failed','TX STOP UNCONFIRMED')
        else: raise AssertionError('unexpected air success')
    assert CANCEL not in p.writes
    log=' '.join(p.logs)
    assert '123456' not in log and '5b'*16 not in log and p.challenge.hex() not in log
    return log

class StartTests(unittest.TestCase):
    def test_start_after_missing_ack(self):
        packet=frame(214,BASE+DATA)
        for i in range(1,len(packet)):
            p=StartPort('watch');p.start=(packet[:i],packet[i:]);log=trial(p)
            self.assertEqual(p.writes[3:],[REQUEST,CMD]);self.assertIn('ack_watch unavailable',log)
            for token in ('sc_start stage=handoff error=-116','handoff_polls=16384','handoff_ticks=40000','first_fault=0x80830160','cfg=5','probe=0x00'):
                self.assertIn(token,log)
    def test_bad_reports(self):
        for raw,status in [((), 'timeout'),((frame(214,bytes.fromhex('040e040119fc0c')),),'unavailable'),((frame(214,bytes.fromhex('040e040119fc01')),),'unsupported'),((frame(213,BASE+DATA),),'invalid'),((frame(214,BASE[:-1]+b'x'+DATA),),'invalid'),((frame(214,BASE+b'\0'+DATA[1:]),),'invalid'),((frame(214,BASE+DATA[:-1]),),'invalid'),((frame(214,BASE+DATA[:25]+b'\xff'*4+DATA[29:]),),'invalid')]:
            p=StartPort('watch');p.start=raw;self.assertIn('sc_start '+status,trial(p))
    def test_stop_and_transport_guard(self):
        p=StartPort('watch');p.stop_codes=(359,358);self.assertNotIn('sc_start',trial(p));self.assertEqual(len(p.writes),3)
        p=StartPort('watch');p.response=(frame(213,bytes.fromhex('040e040118fc01')),);self.assertNotIn('sc_start',trial(p));self.assertNotIn(CMD,p.writes)

    def test_tx_rearmed(self):
        for stage, error in ((7,-5),(8,0)):
            raw=struct.pack('<BiI8I5B',16+stage,error,0,1,1,1,1,2,1,1,2,6,6,4,6,67)
            plain=radio.start_result(BASE+raw,ROUTE)
            marked=radio.start_result(BASE+bytes([raw[0]|128])+raw[1:],ROUTE)
            self.assertEqual(marked,plain+' tx_rearmed=1')
        for bad in (0x93,0x96,0x99,0xd7):
            with self.assertRaises(ValueError):
                radio.start_result(BASE+bytes([bad])+DATA[1:],ROUTE)
