from collections import deque
import secrets
from time import monotonic
from air import CREDIT, acl
from l2cap34 import Link

CONTROL, INTERRUPT = 17, 19
UP = bytes(8)
ONE = bytes.fromhex('00 00 1e 00 00 00 00 00')


class Keyboard(Link):
    def __init__(self, key, note, **session):
        super().__init__(key, note, **session)
        self.enabled = self.suspended = self.ended = False
        self.used = self.released = False
        self.leds = self.rate = 0
        self.accept_at = None

    def enable_hid(self):
        if self.state != 'info' or not self.acked or not self.ready or self.ended:
            raise ValueError('secure echo required')
        self.enabled = True

    def next_probe(self, serial):
        if not self.hid_ready or self.used or not self.acked or not self.seen:
            raise ValueError('probe requires idle authenticated keyboard')
        self.token = serial.to_bytes(4,'little') + secrets.token_bytes(16)
        self.seen = self.acked = False

    def endpoint(self, psm):
        return next((c.peer for c in self.channels.values() if c.psm == psm and c.open), None)

    def accepts(self, psm):
        return super().accepts(psm) or (self.enabled and not self.ended and
                (psm == CONTROL or (psm == INTERRUPT and self.endpoint(CONTROL) is not None)))

    @property
    def hid_ready(self):
        return (self.enabled and not self.ended and not self.suspended and self.ready and
                self.endpoint(CONTROL) is not None and self.endpoint(INTERRUPT) is not None)

    def closed(self, ch):
        super().closed(ch)
        if ch.psm in (CONTROL, INTERRUPT, 4097):
            self.ended = True
            self.pending = deque((kind,h) for kind,h in self.pending
                                 if kind != 'release' and not (ch.psm == CONTROL and kind == 'control'))

    def one(self):
        if self.used or not self.hid_ready:
            raise ValueError('manual key unavailable')
        peer = self.endpoint(INTERRUPT)
        self.queue(peer, b'\xa1'+UP, 'release')
        self.used = True
        self.flight = 'press'
        return acl(peer, b'\xa1'+ONE)

    def event(self, h):
        completed = self.flight if h == CREDIT else None
        previous = self.state
        out = super().event(h)
        if previous == 'key' and self.state == 'key_reply':
            self.accept_at = monotonic()
        if completed == 'release' and not self.ended:
            self.released = True
        if completed in ('press', 'release'):
            self.note(f'HID credit={completed}')
        return out

    def service(self, ch, data):
        if not self.enabled or self.ended or not data:
            raise ValueError('inactive HID endpoint')
        if ch.psm == INTERRUPT:
            if len(data) != 2 or data[0] != 0xa2:
                raise ValueError('invalid LED report')
            self.leds = data[1] & 31
            self.note('HID interrupt output')
            return
        answer = self.control(data)
        self.note(f'HID control op={data[0]:02x} reply={len(answer)}')
        if answer:
            self.queue(ch.peer, answer, 'control')

    def control(self, data):
        code, body = data[0], data[1:]
        if code in (0x13, 0x14) and not body:
            self.suspended = code == 0x13
            return b''
        if code == 0x15 and not body:
            self.ended = True
            raise RuntimeError('virtual cable unplug requested')
        if code in (0x60, 0x71, 0x80):
            if body:
                return b'\x04'
            return {0x60:b'\xa0\x01', 0x71:b'\0', 0x80:bytes([0xa0,self.rate])}[code]
        if code in (0x52, 0x90):
            if len(body) != 1:
                return b'\x04'
            if code == 0x52:
                self.leds = body[0] & 31
            else:
                self.rate = body[0]
            return b'\0'
        if code in (0x41, 0x42, 0x49, 0x4a):
            limit = 8
            if code & 8:
                if len(body) not in (2,3):
                    return b'\x04'
                limit = int.from_bytes(body[-2:], 'little')
                body = body[:-2]
            if len(body)>1 or not limit:
                return b'\x04'
            if body and body[0]:
                return b'\x02'
            if code & 1:
                return b'\xa1'+UP[:limit]
            return bytes([0xa2,self.leds])
        return b'\x03'
