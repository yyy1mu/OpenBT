import unittest
from unittest.mock import patch
from pathlib import Path
from tempfile import TemporaryDirectory
from air import acl, CREDIT
import test_usb35
from keyboard35 import Host


class RetryTests(unittest.TestCase):
    def test_explicit_confirmation_only(self):
        from keyboard35 import confirmed
        for raw in [b'yes\n',b'YES\n',b'Yes\n']:
            self.assertTrue(confirmed(raw))
        for raw in [b'',b'yes',b'y\n',b' yes\n',b'yes\n1',b'\n',b'no\n']:
            self.assertFalse(confirmed(raw))

    def test_reused_trial_never_claims_usb(self):
        import discover34
        with TemporaryDirectory() as folder:
            marker=Path(folder)/'trial';marker.write_bytes(b'original')
            with patch('live.ROOT',Path(folder)),patch('live.idle',side_effect=AssertionError):
                with self.assertRaisesRegex(RuntimeError,'already recorded'):
                    discover34.execute((2,62),False)
            self.assertEqual(marker.read_bytes(),b'original')

    def test_probe_credit_and_replay(self):
        t=test_usb35.HidTests();t.setUp();t.connect();link=t.ch
        link.next_probe(1)
        token=link.token
        self.assertFalse(link.acked)
        self.assertEqual(link.event(acl(65,token)),acl(64,token))
        with self.assertRaises(ValueError):link.next_probe(2)
        self.assertIsNone(link.event(CREDIT));self.assertTrue(link.acked)
        link.next_probe(2)
        self.assertNotEqual(token,link.token)
        with self.assertRaises(ValueError):link.event(acl(65,token))

    def test_no_probe_during_manual_release(self):
        t=test_usb35.HidTests();t.setUp();t.connect();link=t.ch
        link.one()
        with self.assertRaises(ValueError):link.next_probe(1)
        self.assertEqual(link.event(CREDIT),acl(83,b'\xa1'+bytes(8)))
        link.event(CREDIT)
        with self.assertRaises(ValueError):link.next_probe(1)

    def test_no_reuse_or_old_usb(self):
        from one35 import new_instance
        with TemporaryDirectory() as folder:
            path=Path(folder)
            self.assertFalse(new_instance(path,(2,62),1752772))
            self.assertFalse(new_instance(path,(2,63),1752772))
            self.assertTrue(new_instance(path,(2,63),1752812))
            (path/'trial').touch()
            self.assertFalse(new_instance(path,(2,63),1752812))

    def test_cutoff_based_on_accept_not_page(self):
        from manual35 import TerminalHost
        from types import SimpleNamespace
        with patch('keyboard35.Host.__init__',return_value=None),patch('manual35.monotonic',return_value=5.5):
            host=TerminalHost()
        link=SimpleNamespace(idle=True,used=False,hid_ready=True,ended=False,accept_at=6.)
        with patch('manual35.monotonic',return_value=9.2),patch('keyboard35.Host.hid_step',return_value=False):
            self.assertTrue(host.hid_step(link, lambda line:None, self.fail))
            self.assertFalse(host.passed)

    def test_reenumerated_usb_bus(self):
        import live, one35
        with TemporaryDirectory() as folder,patch('live.SYS',Path(folder)):
            root=Path(folder)
            def add(name,vendor,product):
                d=root/name;d.mkdir()
                for k,v in [('idVendor',vendor),('idProduct',product),('busnum','1'),('devnum','10'),('product','OmniCore SDR')]:
                    (d/k).write_text(v)
                return d
            add('2-3','1a86','0001')
            with self.assertRaises(ValueError):one35.locate()
            d=add('1-1','1a86','5537');(root/'1-1:1.0').mkdir()
            self.assertTrue(one35.new_instance(root,(1,10),1753497))
            self.assertEqual(one35.locate(),((1,10),'1-1',d.stat().st_ino))
            add('2-2','1a86','5537')
            with self.assertRaises(ValueError):one35.locate()

    def test_node_change_cannot_start_trial(self):
        import one35
        with patch('one35.locate',return_value=((1,10),'1-1',1753497)),patch('live.idle',return_value=('1-1',Path('/dev/bus/usb/001/010'),1753498)):
            with self.assertRaises(SystemExit):one35.preflight()
