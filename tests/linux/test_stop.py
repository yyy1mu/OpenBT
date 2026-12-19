from test_radio_secure import SecurePort, CANCEL, frame, patch, run, unittest


class DeadlinePort(SecurePort):
    closed = False
    now = 0
    last_read = False

    def __call__(self, *args):
        raise AssertionError('unexpected comparison')

    def arm(self, deadline):
        self.deadline = deadline

    def pump(self):
        pass

    def transfer(self, ep, buf, t):
        self.writes.append(bytes(buf))
        if len(self.writes) == 1:
            self.add(bytes.fromhex('04ff051805000000'))
        return len(buf)

    def read(self, t):
        if self.events:
            return super().read(t)
        if self.now < self.deadline:
            self.now = self.deadline
            return self.prefix
        self.now += t
        if self.last_read:
            self.now = self.deadline + 5
            return self.tail
        if self.tail:
            part, self.tail = self.tail[:3], self.tail[3:]
            return part
        raise TimeoutError


class StopTests(unittest.TestCase):
    tail = bytes.fromhex('282800670167016701')+bytes(24)
    h = bytes.fromhex('040e3a0116fc10') + DeadlinePort.challenge + bytes.fromhex('010500000007000000a7ac803f01') + tail

    def check_stop(self, packet, cut, valid, last_read=False):
        p = DeadlinePort('ok')
        p.last_read = last_read
        p.prefix, p.tail = packet[:cut], packet[cut:]
        result = dict(outcome='captured', stopped=True, session='passed', rc=0, windows=[dict(task=4)])
        with patch('radio.monotonic', lambda: p.now), patch('adapter.time.monotonic', lambda: p.now):
            with self.assertRaises((TimeoutError, RuntimeError)) as caught:
                run(p, result, p, agent=p)
        self.assertEqual(p.writes[1:], [CANCEL])
        self.assertEqual(str(caught.exception), 'USB28 deadline' if valid else 'TX STOP UNCONFIRMED')
        log = ' '.join(p.logs)
        self.assertEqual('stopped=1 status=16 task=5' in log, valid)
        self.assertIn(f'cancel buffered={cut} received={len(packet)-cut} ', log)
        self.assertNotIn(p.challenge.hex(), log)

        return log

    def test_page_diag(self):
        base = self.h[:23]
        packet = frame(212, self.h)
        for cut in range(1, len(packet)):
            log = self.check_stop(packet, cut, True)
            self.assertIn('page_sample=1 tx_seen=1 id1_valid=1 attempt=1 outcome=1 signals=3f samples=172', log)
        for suffix in ('a000000000', 'a500000000', 'a6ac803f01'):
            log = self.check_stop(frame(212,base+bytes.fromhex(suffix)+self.tail),1,True)
            self.assertIn('tx_seen='+str(int(suffix=='a500000000')),log)
        for suffix in ('a1ac803f01','a400000001','ff00000000','a700'):
            self.check_stop(frame(212,base+bytes.fromhex(suffix)+self.tail),1,False)
        self.check_stop(frame(212,base[:15]+b'\x06'+base[16:]+bytes.fromhex('a7ac803f01')+self.tail),1,False)

    def test_deadline_preserves_partial_stop(self):
        for h in (self.h, self.h[:20]+b'~}\x00'+self.h[23:]):
            packet = frame(212, h)
            for cut in range(1, len(packet)):
                self.check_stop(packet, cut, True)

    def test_final_read_is_processed(self):
        self.check_stop(frame(212, self.h), 12, True, last_read=True)

    def test_reject_invalid_stop(self):
        h = self.h
        packet = frame(212, h)
        for bad in (frame(211,h), frame(212,h[:7]+b'Z'+h[8:]), frame(212,h[:15]+b'\x06'+h[16:]),
                    packet[:-2]+bytes([packet[-2]^1,126]), frame(212,h[:14]+b'\0'+h[15:])):
            for cut in range(1, len(bad)):
                self.check_stop(bad, cut, False)
        self.check_stop(packet[:12], 12, False)
