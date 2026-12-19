import unittest
from pathlib import Path
import tempfile
from manual35 import verified, prior_boot


@unittest.skipUnless((Path(__file__).resolve().parents[2]/'archive-usb35/live35-01/trial').is_file(), 'private USB35 capture not distributed')
class ResumeTests(unittest.TestCase):
    def test_only_verified_zero_input(self):
        prior=Path(__file__).resolve().parents[2]/'archive-usb35/live35-01'
        self.assertEqual(prior_boot(prior)['session'],'passed')
        with tempfile.TemporaryDirectory() as root:
            copy=Path(root)
            (copy/'evidence.sha256').write_bytes((prior/'evidence.sha256').read_bytes())
            (copy/'trial').write_bytes((prior/'trial').read_bytes()+b'\n')
            with self.assertRaises(ValueError):prior_boot(copy)

    def test_wrong_instance_or_missing_keyboard_or_input_forbidden(self):
        raw=(Path(__file__).resolve().parents[2]/'archive-usb35/live35-01/trial').read_bytes()
        self.assertTrue(verified(raw,6))
        self.assertFalse(verified(raw,7))
        for part in (b'1748719',b'ID_INPUT_KEYBOARD=1',b'input_pairs=0',b'stopped=1 status=0',
                     b'key_bytes=16',b'psm=17 ',b'psm=19 ',b'complete USB unchanged',b'binding unchanged'):
            self.assertFalse(verified(raw.replace(part,b'bad'),6),part)


class ManualTests(unittest.TestCase):
    def test_no_late_input_after_slow_page(self):
        from manual35 import TerminalHost
        from unittest.mock import patch
        from types import SimpleNamespace
        with patch('keyboard35.Host.__init__', return_value=None), patch('manual35.monotonic',return_value=1):
            h=TerminalHost()
        link=SimpleNamespace(idle=True,used=False,hid_ready=True,ended=False)
        log=[]
        with patch('manual35.monotonic',return_value=9.6), patch('keyboard35.Host.hid_step',return_value=False):
            self.assertTrue(h.hid_step(link,log.append,self.fail))
            self.assertFalse(h.passed)

    def test_only_manual_entry_refuses_nonterminal_before_usb(self):
        import subprocess
        script=Path(__file__).parent/'one35.py'
        result=subprocess.run(['/usr/bin/python3','-EB',str(script)],stdin=subprocess.DEVNULL,
                              capture_output=True,timeout=3)
        self.assertNotEqual(result.returncode,0)
        self.assertIn(b'local foreground terminal',result.stderr)
