import unittest
from air import Channel, PEER, acl
from test_air import request, complete, credit

class Secure(unittest.TestCase):
    def setUp(self):
        self.calls = 0
        self.ch = Channel(confirm=self.confirm)
        self.ch.event(request)
        self.prompt = bytes([4,51,10])+PEER+bytes(4)
        self.done = bytes([4,14,10,1,44,4,0])+PEER
        self.change = bytes([4,8,4,0,1,0,2])

    def confirm(self, value):
        self.calls += 1
        return value == 0

    def paired(self):
        self.assertEqual(self.ch.event(self.prompt), bytes([1,44,4,6])+PEER)
        self.assertIsNone(self.ch.event(self.done))

    def test_success(self):
        self.paired()
        self.assertIsNone(self.ch.event(complete[:-1]+bytes([1])))
        self.assertFalse(self.ch.ready)
        self.assertIsNone(self.ch.event(self.change))
        self.assertEqual(self.ch.state,'info')
        self.assertEqual(self.calls,1)

    def test_order(self):
        for h in (complete, self.change, self.done, self.prompt[:-1], self.prompt[:3]+bytes(10), self.prompt[:-4]+(1000000).to_bytes(4,'little')):
            with self.assertRaises(ValueError): self.ch.event(h)
        self.assertEqual(self.calls,0)
        self.paired()
        for h in (complete,self.prompt,self.change):
            with self.assertRaises(ValueError): self.ch.event(h)
        self.ch.event(complete[:-1]+bytes([1]))
        for h in (credit,acl(65,b'a'),self.change[:-1]+bytes([1]),self.change[:4]+bytes([2,0,2])):
            with self.assertRaises(ValueError): self.ch.event(h)

    def test_negative(self):
        self.assertEqual(self.ch.event(self.prompt[:-4]+bytes([1,0,0,0])),bytes([1,45,4,6])+PEER)
        with self.assertRaises(ValueError): self.ch.event(self.done)
        with self.assertRaises(ValueError): self.ch.event(complete)
