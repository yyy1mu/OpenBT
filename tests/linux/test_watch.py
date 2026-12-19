import struct
import unittest
from unittest.mock import patch

import radio
from adapter import frame
from test_radio_secure import SecurePort, CANCEL

STARTUP = dict(rc=0, outcome='captured', stopped=True, session='passed', windows=[dict(task=4)])
ROUTE = bytes.fromhex('0102030405000000')
REQUEST = frame(213, bytes.fromhex('0118fc08') + ROUTE)
HEADER = bytes.fromhex('040e380118fc00')
VALUES = (1, 0, 3, 615, 60, 12, 6, 1, 12, 0, 0, 0, 1, 12, 0, 0, 0)


def report(*values, route=ROUTE, seq=213):
    return frame(seq, HEADER + route + struct.pack('<BBH6I8H', *(values or VALUES)))


class WatchPort(SecurePort):
    stopped = 1
    stop_codes = (359, 359)
    trailing = b''
    response = (report(),)
    now = 0
    reads = 0

    def end(self, rc):
        if self.mode == 'ok':
            return super().end(rc)
        body = bytes.fromhex('040e3a0116fc03') + self.challenge + bytes([self.stopped])
        body += bytes.fromhex('0500000005c7ff7fa7ac803f0128') + struct.pack('<4H', 40, 359, *self.stop_codes)
        body += struct.pack('<iI12BI', -133, 538193, 25, 6, 6, 15, 0x85, 0, 3, 32, 67, 3, 32, 0, 0x80830160)
        self.events.append(frame(212, body) + self.trailing)

    def transfer(self, ep, buf, t):
        if bytes(buf) == REQUEST:
            assert ep == 2 and not self.events and REQUEST not in self.writes
            assert 'first_fault=0x80830160' in ' '.join(self.logs) or self.mode == 'ok'
            self.writes.append(REQUEST)
            if self.mode == 'short-write':
                return len(buf)-1
            self.events.extend(self.response)
            return len(buf)
        n = super().transfer(ep, buf, t)
        if len(self.writes) == 3 and self.mode != 'ok':
            self.events.clear()
            self.end(3)
        return n

    def read(self, t):
        if self.writes[-1] != REQUEST:
            return super().read(t)
        assert 0 < t <= 0.25 and self.reads < 5
        self.reads += 1
        if self.mode == 'late':
            self.now += 0.26
        if not self.events:
            raise TimeoutError('fixture must not appear in journal')
        return self.events.pop(0)


class WatchTests(unittest.TestCase):
    def trial(self, port, error='air trial failed', *, enabled=True):
        with patch('adapter.secrets.token_bytes', side_effect=lambda n: bytes([91])*n):
            with self.assertRaisesRegex(RuntimeError, error):
                radio.run(port, STARTUP, port, confirm=port.confirm, ack_watch=enabled)
        log = ' '.join(port.logs)
        self.assertNotIn(CANCEL, port.writes)
        self.assertNotIn('cancel buffered', log)
        for forbidden in ('123456', port.challenge.hex(), '5b'*16, 'fixture must not', 'retransmission', 'silence'):
            self.assertNotIn(forbidden, log)
        if error == 'air trial failed':
            self.assertIn('first_fault=0x80830160', log)
            self.assertIn('stop=89750,89750', log)
        return log

    def test_reads_once_after_stop_for_every_split(self):
        packet = report()
        for cut in range(1, len(packet)):
            p = WatchPort('watch')
            p.response = (packet[:cut], packet[cut:])
            log = self.trial(p)
            self.assertEqual(p.writes[3:], [REQUEST])
            for field in ('ack_watch coverage=sampled', 'samples=12 rx_busy=6 busy_edges=1 occupied=12',
                          'elapsed_us=615 gap_us=60 latency_us=3', 'poll=0 sync=0 request=0 drain=1',
                          'slots=12 missed=0 attempts=0 acks=0'):
                self.assertIn(field, log)

    def test_requires_complete_stop_and_separate_frame(self):
        for stopped, codes, trailing in ((0, (359, 359), b''), (1, (359, 358), b''),
                                         (1, (40, 359), b''), (1, (359, 359), b'~')):
            p = WatchPort('watch')
            p.stopped, p.stop_codes, p.trailing = stopped, codes, trailing
            log = self.trial(p, 'air trial failed' if trailing else 'TX STOP UNCONFIRMED')
            self.assertNotIn(REQUEST, p.writes)
            self.assertNotIn('ack_watch', log)

    def test_legacy_disabled_and_plain_prohibited(self):
        p = WatchPort('watch')
        self.assertNotIn('ack_watch', self.trial(p, enabled=False))
        self.assertNotIn(REQUEST, p.writes)
        p = WatchPort('watch')
        with self.assertRaises(ValueError):
            radio.run(p, STARTUP, p, ack_watch=True)
        self.assertFalse(p.writes)

    def test_optional_read_must_not_change_result(self):
        for mode, chunks, status in (('watch', (), 'timeout'), ('short-write', (), 'io'),
                                     ('watch', (frame(213, bytes.fromhex('040e040118fc01')),), 'unsupported'),
                                     ('watch', (frame(213, bytes.fromhex('040e040118fc0c')),), 'unavailable')):
            p = WatchPort(mode)
            p.response = chunks
            self.assertIn('ack_watch ' + status, self.trial(p))
            self.assertEqual(p.writes[3:], [REQUEST])
        p = WatchPort('ok')
        p.response = ()
        with patch('adapter.secrets.token_bytes', side_effect=lambda n: bytes([91])*n):
            self.assertTrue(radio.run(p, STARTUP, p, confirm=p.confirm, ack_watch=True))
        self.assertEqual(p.writes[9:], [REQUEST])
        self.assertIn('ack_watch timeout', ' '.join(p.logs))

    def test_late_complete_response_is_not_evidence(self):
        p = WatchPort('late')
        clock = lambda: p.now
        p.confirm = lambda number, deadline: True
        with patch('radio.monotonic', clock), patch('adapter.time.monotonic', clock):
            log = self.trial(p)
        self.assertIn('ack_watch timeout', log)
        self.assertNotIn('rx_busy=', log)

    def test_reject_wrong_identity_crc_length_and_extra_data(self):
        good = report()
        for bad in (report(seq=212), report(route=ROUTE[:-1]+b'\1'), report(route=b'\0'+ROUTE[1:]),
                    good[:-3] + bytes([good[-3]^1]) + good[-2:], good + b'~', good+good, b'~'+good,
                    frame(213, HEADER + ROUTE + bytes(43)), frame(213, bytes.fromhex('040e040116fc01')),
                    frame(213, HEADER + ROUTE + bytes(44), 7), b'~'+bytes(150)):
            p = WatchPort('watch')
            p.response = (bad,)
            log = self.trial(p)
            self.assertIn('ack_watch invalid', log)
            self.assertNotIn('rx_busy=', log)

    def test_reject_impossible_counters_and_times(self):
        for idx, wrong in ((0,2), (1,64), (1,3), (2,101), (3,11000001), (4,616), (4,1),
                           (5,20), (6,13), (7,0), (7,7), (8,13), (10,65535)):
            fields = list(VALUES)
            fields[idx] = wrong
            p = WatchPort('watch')
            p.response = (report(*fields),)
            self.assertIn('ack_watch invalid', self.trial(p))

    def test_no_inference_from_no_busy_or_partial_coverage(self):
        for values, field in (((1, 0, 3, 615, 60, 12, 0, 0, 12) + VALUES[9:], 'coverage=sampled'),
                              ((1, 16, 0, 126, 126) + (0,)*12, 'coverage=none'),
                              ((1, 0, 3, 720, 130) + VALUES[5:], 'coverage=partial'),
                              ((1, 1) + VALUES[2:], 'coverage=partial'),
                              ((1, 32) + VALUES[2:], 'clock-invalid')):
            p = WatchPort('watch')
            p.response = (report(*values),)
            self.assertIn('ack_watch ' + field, self.trial(p))
