import struct
import unittest
from unittest.mock import patch
import adapter
from test_radio import Port, frame, run, success_trace
from test_stop import DeadlinePort


class ReadbackTests(unittest.TestCase):
    ok = (40, 359, 359, 359)
    startup = dict(outcome='captured', stopped=True, session='passed', rc=0, windows=[dict(task=4)])
    def test_session(self):
        self.assertEqual(adapter.SESSION, 0x4f424328)
        self.assertEqual(frame(1, bytes.fromhex('0115fc00')).hex(), '7e012843424f0100000004000115fc00a506b1677e')
        with self.assertRaises(ValueError):
            adapter.secure_launch(bytes.fromhex('2843424f010203'))

    def trial(self, codes, error=None, *, version=0x28, cut=0, legacy=False, stopped=1):
        class Mock(Port):
            def end(self,rc):
                body = bytes([rc]) + self.challenge + bytes([stopped]) + bytes.fromhex('0500000000c7077fa7ac803f01')
                if not legacy:
                    body += bytes([version]) + struct.pack('<4H', *codes) + success_trace()
                h = bytes.fromhex('040e') + bytes([len(body)+3]) + bytes.fromhex('0116fc') + body
                self.events.append(frame(212,h[:len(h)-cut]))
        p=Mock('ok')
        if error:
            with self.assertRaisesRegex(RuntimeError,error): run(p,self.startup,p)
        else:
            self.assertTrue(run(p,self.startup,p))
        return ' '.join(p.logs)

    def test_complete(self):
        log=self.trial(self.ok)
        self.assertIn('tx_atten_mdB start=10000,89750 stop=89750,89750',log)
        self.assertIn('attempt=1 outcome=1 signals=3f samples=172',log)

    def test_bad_start_fails_trial(self):
        for i in (0,1):
            for v in (0, 41, 358, 0xffff, 360):
                with self.subTest(channel=i,value=v):
                    values=list(self.ok);values[i]=v
                    log=self.trial(values,'air trial failed')
                    value=str(v*250) if v<=359 else 'unknown'
                    self.assertIn('start='+ (value+',89750' if i==0 else '10000,'+value)+' stop=89750,89750',log)
                    self.assertNotIn('TX STOP UNCONFIRMED',log)

    def test_bad_stop_never_accepted(self):
        for i in (2,3):
            for v in (0,40,358,360,0xffff):
                with self.subTest(channel=i,value=v):
                    values=list(self.ok);values[i]=v
                    log=self.trial(values,'TX STOP UNCONFIRMED')
                    value=str(v*250) if v<=359 else 'unknown'
                    self.assertIn('stop='+(value+',89750' if i==2 else '89750,'+value),log)
                    self.assertIn('TX STOP UNCONFIRMED',log)
        self.trial(self.ok,'TX STOP UNCONFIRMED',stopped=0)

    def test_invalid_or_old_receipt(self):
        for kw in (dict(version=0x26),dict(version=0x27),dict(cut=1),dict(legacy=True)):
            p=DeadlinePort('ok')
            h=bytes.fromhex('040e3a0116fc10')+p.challenge+bytes.fromhex('010500000007000000a7ac803f01282800670167016701')+bytes(24)
            if 'version' in kw: h=h[:28]+bytes([kw['version']])+h[29:]
            if 'cut' in kw: h=h[:-1]
            if 'legacy' in kw: h=h[:2]+b'\x19'+h[3:28]
            packet=frame(212,h)
            p.prefix,p.tail=packet[:7],packet[7:]
            with self.subTest(**kw),patch('radio.monotonic',lambda:p.now),patch('adapter.time.monotonic',lambda:p.now):
                with self.assertRaisesRegex(RuntimeError,'TX STOP UNCONFIRMED'):run(p,self.startup,p,agent=p)
                self.assertNotIn('stopped=1',' '.join(p.logs))
