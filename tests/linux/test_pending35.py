import unittest
from time import monotonic
from unittest.mock import patch
from test_bond33 import BindingPort, KEY, STARTUP
from air import Channel, acl, CREDIT, FINISH
from adapter import frame
import radio


class Probe(BindingPort):
    def __init__(self, samples):
        super().__init__('ok', True)
        self.samples = iter(samples)
        self.base = self.now = monotonic()
        self.sent_count = 0

    def getsockopt(self, *args):
        if args != (274,4,2):
            return super().getsockopt(*args)
        ms,level,size = next(self.samples)
        self.now = self.base + ms/1000
        return bytes([level,size])

    def link_factory(self,key,note):
        return Channel(bond=True,key=key)

    def hid_step(self,link,note,dispatch_one):
        return self.sent_count == 2

    def probe_due(self,link,note):
        link.acked = link.seen = self.returned = False
        link.token = bytes([42])*19
        return True

    def send(self,data):
        self.sent_count += 1
        return super().send(data)

    def transfer(self,ep,buf,t):
        b = bytes(buf)
        if len(self.writes)!=8 or b==frame(self.start,bytes.fromhex('0115fc00')):
            return super().transfer(ep,buf,t)
        if not self.returned:
            assert b==frame(8,acl(64,self.sent),self.stream)
            self.returned=True
            self.add(CREDIT)
        else:
            assert b==frame(9,FINISH,self.stream)
            self.writes.append(b)
            self.end(0)
        return len(buf)

    def exercise(self):
        with patch('adapter.secrets.token_bytes',side_effect=lambda n:bytes([91])*n),patch('radio.monotonic',lambda:self.now):
            return radio.run(self,STARTUP,self,bond=True,key=KEY,discovery=self,ack_watch=True,start_diag=True)


class PendingTests(unittest.TestCase):
    def test_confirmed_then_repeat(self):
        p = Probe([(693,4,0),(698,4,16),(1164,4,16)])
        try:
            result = p.exercise()
        except ValueError as exc:
            self.fail(str(exc))
        self.assertTrue(result)
        self.assertEqual(p.sent_count,2)

    def test_late_or_unresolved_initial(self):
        for size in (0,16):
            p = Probe([(0,4,0),(250,4,size)])
            with self.assertRaisesRegex(ValueError,'confirmation expired'):p.exercise()
            self.assertEqual(p.sent_count,0)
            self.assertIn('stopped=1 status=68',' '.join(p.logs))

    def test_downgrade_after_confirmation(self):
        for level,size in [(4,0),(3,16),(4,15)]:
            with self.subTest(level=level,size=size):
                p = Probe([(0,4,0),(5,4,16),(471,level,size)])
                with self.assertRaisesRegex(ValueError,'security unconfirmed'):p.exercise()
                self.assertEqual(p.sent_count,1)
                self.assertIn('stopped=1 status=68',' '.join(p.logs))
