from pathlib import Path
import unittest
from struct import pack
from air import CREDIT, acl, signal_frame
import test_usb34 as base
from test_bond33 import KEY, ASK, DONE, CHANGE, request, complete
from l2cap34 import split
from hid35 import Keyboard


class HidTests(unittest.TestCase):
    open = base.LinkTests.open

    def setUp(self):
        self.log = []
        self.ch = Keyboard(KEY, self.log.append)
        self.e = self.ch.event
        for h in (request, ASK, DONE, complete[:-1]+b'\1', CHANGE):
            self.e(h)

    def enable(self):
        cid = self.open(4097, 64)
        for h in split(cid, self.ch.token):
            self.e(h)
        while self.ch.flight:
            self.e(CREDIT)
        self.ch.enable_hid()

    def connect(self):
        self.enable()
        self.ctrl = self.open(17, 78)
        self.intr = self.open(19, 83)
        self.assertTrue(self.ch.idle)

    def test_gate(self):
        with self.assertRaises(ValueError): self.ch.enable_hid()
        def refused(psm):
            out = self.e(signal_frame(2, 3, pack('<HH', psm, 75)))
            self.assertEqual(out[13:], bytes.fromhex('00004b0002000000'))
            self.e(CREDIT)
        refused(17)
        self.enable()
        refused(19)
        self.open(17, 78)
        self.assertFalse(self.ch.hid_ready)
        with self.assertRaises(ValueError): self.ch.one()

    def test_control(self):
        self.connect()
        for query, expected in [('60','a001'), ('71','00'), ('70','03'), ('4100','a10000000000000000'),
                                ('4101','02'), ('49 00 02 00','a10000'), ('52 03','00'), ('42','a203'),
                                ('52','04'), ('80','a000'), ('90 0b','00'), ('80','a00b'), ('43','03')]:
            out = self.e(acl(self.ctrl,bytes.fromhex(query)))
            self.assertEqual(out, acl(78, bytes.fromhex(expected)),query)
            self.assertIsNone(self.e(CREDIT))
        self.assertIsNone(self.e(acl(self.intr,b'\xa2\x07')))
        self.assertEqual(self.e(acl(self.ctrl,b'B')), acl(78,b'\xa2\x07'))
        self.e(CREDIT)
        self.assertTrue(self.ch.idle)
        self.assertFalse(self.ch.released)

    def test_only_one_press_with_release_on_credit(self):
        self.connect()
        self.assertEqual(self.ch.one(), acl(83,bytes.fromhex('a1 00 00 1e 00 00 00 00 00')))
        with self.assertRaises(ValueError): self.ch.one()
        self.assertIsNone(self.e(acl(self.ctrl,b'\x60')))
        self.assertEqual(self.e(CREDIT), acl(83,b'\xa1'+bytes(8)))
        self.assertFalse(self.ch.released)
        self.assertEqual(self.e(CREDIT), acl(78,b'\xa0\1'))
        self.assertTrue(self.ch.released)
        self.assertIsNone(self.e(CREDIT))
        with self.assertRaises(ValueError): self.ch.one()

    def test_suspend_and_disconnect(self):
        self.connect()
        self.assertIsNone(self.e(acl(self.ctrl,b'\x13')))
        with self.assertRaises(ValueError): self.ch.one()
        self.assertIsNone(self.e(acl(self.ctrl,b'\x14')))
        self.assertTrue(self.ch.hid_ready)
        self.assertEqual(self.e(signal_frame(6,7,pack('<HH',self.intr,83)))[9],7)
        self.e(CREDIT)
        with self.assertRaises(ValueError): self.ch.one()

    def test_disconnect_before_credit_discards_stale_report(self):
        self.connect()
        self.ch.one()
        self.e(signal_frame(6,7,pack('<HH',self.intr,83)))
        self.assertEqual(self.e(CREDIT)[9],7)
        self.assertIsNone(self.e(CREDIT))
        self.assertFalse(self.ch.released)


class HostTests(unittest.TestCase):
    def test_evidence_is_for_bound_connected_hid(self):
        from keyboard35 import profile
        props = dict(Address='02:82:00:C0:DE:42', Adapter='/org/bluez/hci0', Connected=True,
                     Blocked=False, Paired=True, Bonded=True, ServicesResolved=True,
                     UUIDs=['00001124-0000-1000-8000-00805f9b34fb'])
        self.assertTrue(profile(props))
        for name, bad in [('Connected',False), ('ServicesResolved',False), ('Blocked',True), ('Bonded',False),
                          ('Paired',False), ('Address','unrelated'), ('Adapter','wrong')]:
            with self.assertRaises(RuntimeError) if name!='ServicesResolved' else self.subTest(name=name):
                self.assertFalse(profile(dict(props, **{name:bad})))
        self.assertFalse(profile(dict(props,UUIDs=[])))

    def test_only_new_target_bluetooth_keyboard(self):
        from keyboard35 import keyboard_event
        import tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);dev=root/'event97/device';(dev/'id').mkdir(parents=True)
            (dev/'capabilities').mkdir();(dev/'capabilities/key').write_text('0 0 40000004')
            def props(path):return 'ID_INPUT_KEYBOARD=1\n'
            for bus,addr in [('0003','02:82:00:c0:de:42'), ('0005','other'), ('0005','02:82:00:c0:de:42')]:
                (dev/'id/bustype').write_text(bus);(dev/'uniq').write_text(addr)
                self.assertIsNone(keyboard_event(root,lambda path:'ID_INPUT=1'))
                got=keyboard_event(root,props)
                self.assertEqual(got,'event97' if bus=='0005' and addr!='other' else None)
            (dev/'capabilities/key').write_text('40000000')
            self.assertIsNone(keyboard_event(root,props))

    def test_manual_never_uses_pipe(self):
        import os
        from keyboard35 import local_tty
        r,w=os.pipe()
        try:
            os.write(w,b'YES\n')
            self.assertFalse(local_tty(r))
        finally:
            os.close(r);os.close(w)

    @unittest.skipUnless((Path(__file__).resolve().parents[2]/'archive-usb34r/live34r-01/trial').is_file(), 'private USB34R capture not distributed')
    def test_verified_startup_only_for_34r(self):
        from keyboard35 import startup34r
        from pathlib import Path
        prior=Path(__file__).resolve().parents[2]/'archive-usb34r/live34r-01'
        self.assertEqual(startup34r(prior)['session'],'passed')
        with self.assertRaises(ValueError):startup34r(prior.parent.parent/'archive-usb33r/live33r-01')
