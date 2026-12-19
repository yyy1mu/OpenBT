from dataclasses import dataclass
from struct import pack, unpack, unpack_from
import secrets
from air import Channel, PSM, PEER
from sdp34 import Server

MTU = 672


def split(cid, data):
    if not 0 < cid <= 65535 or len(data) > MTU:
        raise ValueError('invalid SDU')
    sdu = pack('<HH', len(data), cid) + data
    for pos in range(0, len(sdu), 27):
        chunk = sdu[pos:pos+27]
        yield pack('<BHH', 2, 0x1001 if pos else 0x2001, len(chunk)) + chunk


class Fragments:
    def __init__(self):
        self.buffer = bytearray()
        self.expected = 0
        self.continued = 0

    def feed(self, h):
        if not 6 <= len(h) <= 32:
            raise ValueError('ACL size')
        kind, handle, n = unpack_from('<BHH', h)
        if kind != 2 or n != len(h)-5 or handle != (0x1001 if self.buffer else 0x2001):
            raise ValueError('ACL boundary')
        if self.buffer:
            self.continued += 1
        self.buffer.extend(h[5:])
        if len(self.buffer) < 4:
            return None
        self.expected, cid = unpack_from('<HH', self.buffer)
        if not cid or self.expected > MTU or len(self.buffer) > self.expected + 4:
            raise ValueError('L2CAP size or CID')
        if len(self.buffer) == self.expected+4:
            data = bytes(self.buffer[4:])
            self.buffer.clear()
            return cid, data


@dataclass
class ChannelState:
    psm: int
    peer: int
    ident: int
    mtu: int = MTU
    incoming: bool = False
    outgoing: bool = False

    @property
    def open(self):
        return self.incoming and self.outgoing


class Link(Channel):
    def __init__(self, key, note, *, peer=PEER, confirm=None):
        if key is None and confirm is None:
            raise ValueError('existing binding required')
        super().__init__(confirm, bond=True, key=key, peer=peer)
        self.note = note
        self.token = secrets.token_bytes(80)
        self.rx = Fragments()
        self.channels = {}
        self.serial = 0
        self.tx_continued = self.sdp_requests = self.peak = 0
        self.server = Server()

    @property
    def idle(self):
        return not self.pending and not self.flight and not self.rx.buffer

    @property
    def ready(self):
        return self.idle and any(c.psm == PSM and c.open for c in self.channels.values())

    def queue(self, cid, data, kind):
        parts = list(split(cid, data))
        if len(parts)+len(self.pending) > 64:
            raise ValueError('ACL backlog')
        self.tx_continued += len(parts)-1
        for i, h in enumerate(parts):
            self.pending.append((kind if i == len(parts)-1 else 'fragment', h))

    def signal(self, code, ident, data):
        self.queue(1, pack('<BBH',code,ident,len(data))+data, 'signal')

    def receive(self, h):
        msg = self.rx.feed(h)
        if msg is None:
            return
        cid, data = msg
        if cid == 1:
            while data:
                if len(data) < 4:
                    raise ValueError('short signal')
                code, ident, size = unpack_from('<BBH', data)
                if not ident or len(data) < 4+size:
                    raise ValueError('signal length')
                self.command(code, ident, data[4:4+size])
                data = data[4+size:]
            return
        ch = self.channels.get(cid)
        if not ch or not ch.open:
            raise ValueError('channel not configured')
        if ch.psm == PSM:
            self.echo(ch, data)
        elif ch.psm == 1:
            response = self.server.reply(data, ch.mtu)
            self.note(f'SDP op={data[0]} response={response[0]} bytes={len(response)}')
            if response[0] in (3,5,7):
                self.sdp_requests += 1
            self.queue(ch.peer, response, 'sdp')

        else:
            self.service(ch, data)

    def echo(self, ch, data):
        if self.seen or data != self.token or len(data) > ch.mtu:
            raise ValueError('invalid echo')
        self.seen = True
        self.note(f'echo reassembled bytes={len(data)} rx_cont={self.rx.continued}')
        self.queue(ch.peer, data, 'data')

    def service(self, ch, data):
        raise ValueError('unknown service')

    def accepts(self, psm):
        return psm in (1, PSM)

    def closed(self, ch):
        self.note(f'closed psm={ch.psm}')

    def command(self, code, ident, data):
        if code == 8:
            self.signal(9, ident, data)
        elif code == 10 and len(data) == 2:
            if data == b'\x02\0':
                self.signal(11, ident, data+bytes(6))
            else:
                self.signal(11, ident, data+b'\1\0')
        elif code == 2 and len(data) == 4:
            psm, remote = unpack('<HH', data)
            reason = 0
            if not self.accepts(psm):
                reason = 2
            elif remote < 64:
                reason = 6
            elif any(c.peer == remote for c in self.channels.values()):
                reason = 7
            elif self.serial >= 32 or any(c.psm == psm for c in self.channels.values()):
                reason = 4
            if reason:
                self.signal(3, ident, pack('<HHHH',0,remote,reason,0))
                return
            self.serial += 1
            local = 64+self.serial
            self.channels[local] = ChannelState(psm, remote, self.serial)
            if psm == 1:
                self.server = Server()
            self.signal(3, ident, pack('<HHHH',local,remote,0,0))
            self.signal(4, self.serial, pack('<HHBBH',remote,0,1,2,MTU))
        elif code in (4,5,6) and len(data) >= 4:
            local, flags = unpack_from('<HH', data)
            ch = self.channels.get(local)
            if not ch:
                raise ValueError('unknown CID')
            if code == 6:
                if len(data) != 4 or flags != ch.peer:
                    raise ValueError('disconnect CID')
                del self.channels[local]
                self.signal(7, ident, data)
                self.closed(ch)
                return
            if flags or (code == 5 and (ch.ident != ident or data[4:6] != b'\0\0')):
                raise ValueError('config status')
            options = data[4 if code == 4 else 6:]
            mtu = None
            while options:
                if len(options) < 2 or len(options) < 2+options[1]:
                    raise ValueError('short option')
                tag, size = options[:2]
                if tag & 127 == 1:
                    if size != 2 or mtu is not None:
                        raise ValueError('invalid MTU option')
                    mtu = unpack_from('<H', options, 2)[0]
                    if mtu < 48:
                        raise ValueError('small MTU')
                elif not tag & 128:
                    raise ValueError('unsupported option')
                options = options[2+size:]
            if code == 4 and not ch.incoming:
                ch.incoming = True
                ch.mtu = min(mtu or MTU, MTU)
                self.signal(5, ident, pack('<HHH',ch.peer,0,0))
            elif code == 5 and not ch.outgoing:
                ch.outgoing = True
            else:
                raise ValueError('duplicate configuration')
            if ch.open:
                self.peak = max(self.peak, sum(c.open for c in self.channels.values()))
                self.note(f'configured psm={ch.psm} local={local} peer={ch.peer} mtu={ch.mtu} peak={self.peak}')
        else:
            self.signal(1, ident, b'\0\0')
