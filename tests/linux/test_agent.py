import unittest
from time import monotonic
from unittest.mock import patch
from bluez_agent import CompareAgent, DEVICE, Rejected

class AgentTests(unittest.TestCase):
    def setUp(self):
        self.a = CompareAgent(None, ':1.4')
        self.results = []
        self.a.arm(monotonic()+1)

    def request(self, device=DEVICE, sender=':1.4', value=0):
        self.a.RequestConfirmation(device,value,lambda: self.results.append(True),
                                   lambda exc: self.results.append(isinstance(exc,Rejected) and False),sender)

    def test_linux_first(self):
        self.request()
        self.assertFalse(self.results)
        self.assertTrue(self.a(0,monotonic()+1))
        self.assertEqual(self.results,[True])
        self.assertIsNone(self.a.pending)
        with self.assertRaises(RuntimeError): self.a(0,monotonic()+1)

    def test_usb_first(self):
        with patch.object(self.a,'pump',side_effect=lambda:self.request(value=999999)):
            self.assertTrue(self.a(999999,monotonic()+1))
        self.assertEqual(self.results,[True])

    def test_reject(self):
        self.request()
        self.assertFalse(self.a(1,monotonic()+1))
        self.assertEqual(self.results,[False])

    def test_origin(self):
        self.request(device=DEVICE.replace('hci0','hci1'))
        self.request(sender=':1.5')
        self.request(value=1000000)
        self.assertEqual(self.results,[False]*3)
        self.assertIsNone(self.a.pending)

    def test_cancel(self):
        self.request()
        self.a.Cancel(':1.4')
        with self.assertRaises(RuntimeError): self.a(0,monotonic()+1)
        self.assertIsNone(self.a.pending)

    def test_expire(self):
        self.request()
        with self.assertRaises(TimeoutError): self.a(0,monotonic()-1)
        self.assertEqual(self.results,[False])
        self.assertIsNone(self.a.pending)

    def test_duplicate(self):
        self.request(); self.request()
        self.assertEqual(self.results,[False,False])
        with self.assertRaises(RuntimeError): self.a(0,monotonic()+1)

class AgentRadioTests(unittest.TestCase):
    def test_directed_pair(self):
        from radio import run
        from test_radio_secure import SecurePort, CANCEL
        from adapter import frame
        for mode in ('ok','mismatch','cancel','early_stop'):
            with self.subTest(mode=mode), patch('adapter.secrets.token_bytes',side_effect=lambda n: bytes([91])*n):
                p=SecurePort(mode)
                result=dict(outcome='captured',stopped=True,session='passed',rc=0,windows=[dict(task=4)])
                agent=CompareAgent(None,':1.4')
                results=[]
                def pump():
                    if agent.deadline and not agent.pending and not agent.closed and len(p.writes)==2:
                        if mode=='cancel': agent.Cancel(':1.4')
                        elif mode=='early_stop':
                            if not p.events: p.end(68)
                        else: agent.RequestConfirmation(DEVICE,123456+(mode=='mismatch'),lambda:results.append(True),lambda e:results.append(False),':1.4')
                agent.pump=pump
                if mode=='ok':
                    self.assertTrue(run(p,result,p,agent=agent))
                    self.assertEqual(results,[True])
                else:
                    with self.assertRaises((RuntimeError,ValueError)):run(p,result,p,agent=agent)
                    self.assertIsNone(p.sent)
                    if mode=='mismatch':self.assertEqual(results,[False])
                    if mode=='cancel':self.assertEqual(p.writes[-1],CANCEL)
                self.assertIn('stopped=1',' '.join(p.logs))
                self.assertNotIn('123456',' '.join(p.logs))
