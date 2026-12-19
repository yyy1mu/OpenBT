from air import Channel,signal_frame,acl,frames
from adapter import frame
import unittest
from struct import pack
from subprocess import Popen,PIPE
request=bytes.fromhex('04040a11000000000234125601')
complete=bytes.fromhex('04030b0001001100000000020100')
credit=bytes.fromhex('0413050101000100')
class TestAir(unittest.TestCase):
 def setUp(self):self.ch=Channel()
 def ready(self):
  self.assertEqual(self.ch.event(request),bytes.fromhex('0109040711000000000201'))
  self.assertIsNone(self.ch.event(complete))
 def test_order(self):
  for h in (credit,complete,request[:-1],request[:3]+bytes([request[3]^1])+request[4:],signal_frame(10,1,b'\2\0')):
   with self.assertRaises(ValueError):self.ch.event(h)
 def test_setup(self):
  self.ready();e=self.ch.event
  self.assertEqual(e(signal_frame(10,2,b'\2\0')),signal_frame(11,2,b'\2'+bytes(7)))
  self.assertIsNone(e(credit));self.assertEqual(e(signal_frame(2,3,pack('<HH',4097,64))),signal_frame(3,3,pack('<HHHH',65,64,0,0)))
  self.assertEqual(e(credit),signal_frame(4,1,pack('<HHBBH',64,0,1,2,48)))
  self.assertIsNone(e(signal_frame(4,4,pack('<HH',65,0))))
  self.assertEqual(e(credit),signal_frame(5,4,pack('<HHH',64,0,0)))
  self.assertIsNone(e(signal_frame(5,1,pack('<HHH',65,0,0))))
  self.assertIsNone(e(credit));self.assertTrue(self.ch.ready)
  self.assertEqual(e(acl(65,self.ch.token)),acl(64,self.ch.token));self.assertIsNone(e(credit));self.assertTrue(self.ch.acked)
  with self.assertRaises(ValueError):e(credit)
 def test_bad(self):
  self.ready()
  for h in (acl(65,b'abc'),signal_frame(2,1,b'\1\x10\x40\0'),signal_frame(10,0,b'\2\0'),signal_frame(10,2,b'\2\0')[:-1],credit):
   with self.assertRaises(ValueError):self.ch.event(h)
 def test_wire(self):
  a=frame(1,request,7);b=frame(2,complete,7)
  self.assertEqual(list(frames([a[:3],a[3:]+b],7)),[request,complete])
  for bad in (b,a+a,a[:-3]+b'xx~',a[:-2],frame(1,request,8)):
   with self.assertRaises(ValueError):list(frames([bad],7))
 def test_c(self):
  with Popen(['./bridge2'],stdin=PIPE,stdout=PIPE) as p:
   def read():
    for _ in range(5):
     raw=p.stdout.readline();self.assertTrue(raw);yield bytes.fromhex(raw.decode())
   seq=0
   for h in frames(read(),0x4030201):
    if h==bytes.fromhex("04ff051804000000"):continue
    out=self.ch.event(h)
    if out:
     seq+=1;p.stdin.write(frame(seq,out,0x4030201).hex().encode()+b'\n');p.stdin.flush()
   self.assertTrue(self.ch.echo_acked);p.stdin.write(frame(seq+1,bytes.fromhex('0117fc00'),0x4030201).hex().encode()+b'\n');p.stdin.flush();self.assertEqual(p.wait(timeout=2),0)
if __name__=='__main__':unittest.main()
