import unittest, tempfile
from pathlib import Path
from unittest.mock import patch
from fixture import Fake
import cancel24 as tool

class USB(Fake):
    def libusb_bulk_transfer(self,h,ep,buf,size,n,ms):
        assert 0<ms<=500
        if ep==130:
            if self.mode!='buffered':return -7
            n._obj.value=1
            return 0
        assert ep==2 and bytes(buf)==bytes.fromhex('7e012843424f0100000004000115fc00a506b1677e')
        self.writes+=1
        n._obj.value=size-int(self.mode=='short')
        return -7 if self.mode=='timeout' else 0

class Tests(unittest.TestCase):
    def test_send(self):
        for mode in ('ok','changed','busy','buffered','short','timeout','release','reenumerated','trial'):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory(dir='.') as d, patch.object(tool,'ROOT',Path(d)), patch.object(tool.live,'idle',side_effect=[1,2 if mode=='reenumerated' else 1]):
                u=USB(mode)
                if mode=='trial':(Path(d)/'trial').touch()
                with patch.object(tool.pair,'load',return_value=u):
                    if mode=='ok':
                        self.assertEqual(tool.execute((2,10)),'USB28_CANCEL_SENT_UNCONFIRMED')
                    else:
                        with self.assertRaises((ValueError,OSError)):tool.execute((2,10))
                    with self.assertRaises(FileExistsError):tool.execute((2,10))
                self.assertEqual(u.writes,int(mode in ('ok','short','timeout','release','reenumerated')))
                if mode!='trial':self.assertEqual(u.calls[-2:],['close','exit'])
if __name__=='__main__':unittest.main()
