import secrets
from collections import deque
from struct import pack, unpack
from adapter import frame

SOURCE = '02:00:00:00:00:11'
TARGET = '02:82:00:C0:DE:42'
PEER = bytes.fromhex(SOURCE.replace(':', ''))[::-1]
PSM = 0x1001
LOCAL = 0x41
CREDIT = bytes.fromhex('0413050101000100')
FINISH = bytes.fromhex('0117fc00')


def frames(chunks, session):
    packet = bytearray()
    seq = 1
    for chunk in chunks:
        for b in chunk:
            if not packet and b != 126 or len(packet) >= 550:
                raise ValueError('invalid air framing')
            packet.append(b)
            if b == 126 and len(packet) > 1:
                raw = bytes(packet[1:-1]).replace(b'}^', b'~').replace(b'}]', b'}')
                h = raw[11:-4]
                if not h or packet != frame(seq, h, session):
                    raise ValueError('air session, sequence or CRC')
                seq += 1
                packet.clear()
                yield h
    if packet:
        raise ValueError('truncated air frame')


def acl(cid, data):
    if len(data) > 23:
        raise ValueError('single DH1 only')
    return pack('<BHHHH', 2, 0x2001, len(data)+4, len(data), cid) + data


def signal_frame(code, ident, data):
    return acl(1, pack('<BBH', code, ident, len(data)) + data)


def peer_bytes(address):
    import re
    if not isinstance(address,str) or not re.fullmatch(r'(?:[0-9A-F]{2}:){5}[0-9A-F]{2}',address):
        raise ValueError('one canonical BR address required')
    if address in (TARGET,'00:00:00:00:00:00','FF:FF:FF:FF:FF:FF'):
        raise ValueError('invalid BR peer')
    return bytes.fromhex(address.replace(':',''))[::-1]


class Channel:
    def __init__(self, confirm=None, *, bond=False, key=None, peer=PEER):
        self.peer = peer
        if key is not None and (not bond or confirm is not None or type(key) is not bytes or len(key)!=16 or not any(key)):
            raise ValueError('invalid reconnect parameters')
        if bond and key is None and not callable(confirm):
            raise ValueError('numeric comparison required')
        self.reconnect = key is not None
        self.secure = self.reconnect or confirm is not None
        self.enroll = bond and not self.reconnect
        self.key = key
        self.confirm = confirm
        self.state = 'request'
        self.pending = deque()
        self.flight = None
        self.remote = None
        self.config_in = self.config_out = False
        self.acked = self.echo_acked = self.seen = False
        self.token = secrets.token_bytes(19)

    @property
    def ready(self):
        return self.config_in and self.config_out and not self.flight and not self.pending

    def event(self, h):
        if self.state == 'request':
            if len(h) != 13 or h[:9] != b'\x04\x04\x0a'+self.peer or h[12] != 1:
                raise ValueError('unexpected connection request')
            self.state = 'key' if self.reconnect else 'prompt' if self.secure else 'complete'
            return bytes.fromhex('01090407') + self.peer + b'\x01'
        if self.state == 'key':
            if h != bytes([4, 23, 6]) + self.peer:
                raise ValueError('expected bound peer key request')
            self.state = 'key_reply'
            reply = bytes([1, 11, 4, 22]) + self.peer + self.key
            self.key = None
            return reply
        if self.state == 'key_reply':
            if h != bytes([4, 14, 10, 1, 11, 4, 0]) + self.peer:
                raise ValueError('key reply rejected')
            self.state = 'complete'
            return None
        if self.state == 'prompt':
            if len(h) != 13 or h[:9] != bytes([4, 0x33, 10]) + self.peer:
                raise ValueError('invalid confirmation request')
            number = int.from_bytes(h[9:], 'little')
            if number > 999999:
                raise ValueError('invalid confirmation number')
            self.state = 'rejected'
            if self.confirm(number) is True:
                self.state = 'confirming'
                return bytes([1, 0x2c, 4, 6]) + self.peer
            return bytes([1, 0x2d, 4, 6]) + self.peer
        if self.state == 'rejected':
            raise ValueError('confirmation rejected')
        if self.state == 'confirming':
            if h != bytes([4, 14, 10, 1, 0x2c, 4, 0]) + self.peer:
                raise ValueError('confirmation failed')
            self.state = 'complete'
            return None
        if self.state == 'complete':
            if h != bytes.fromhex('04030b000100') + self.peer + bytes([1, self.secure]):
                raise ValueError('connection failed or wrong handle')
            self.state = 'encryption' if self.secure else 'info'
            return None
        if self.state == 'encryption':
            if h != bytes([4, 8, 4, 0, 1, 0, 2]):
                raise ValueError('AES-CCM not confirmed')
            self.state = 'notification' if self.enroll else 'info'
            return None
        if self.state == 'notification':
            if len(h)!=26 or h[:9]!=bytes([4, 24, 23])+self.peer or h[25]!=8 or not any(h[9:25]):
                raise ValueError('authenticated P-256 binding required')
            self.key = h[9:25]
            self.state = 'info'
            return None
        if h == CREDIT:
            if not self.flight:
                raise ValueError('unsolicited credit')
            self.acked |= self.flight == 'data'
            self.echo_acked |= self.flight == 'echo'
            self.flight = None
        else:
            self.receive(h)
        if not self.flight and self.pending:
            self.flight, out = self.pending.popleft()
            return out
        return None

    def receive(self, h):
        if len(h) < 9 or len(self.pending) >= 3:
            raise ValueError('ACL size or backlog')
        cid = int.from_bytes(h[7:9], 'little')
        if h != acl(cid, h[9:]):
            raise ValueError('ACL envelope')
        if cid == LOCAL and self.ready and not self.seen and h[9:] == self.token:
            self.seen = True
            self.pending.append(('data', acl(self.remote, self.token)))
            return
        if cid != 1 or len(h) < 13:
            raise ValueError('unexpected ACL data')
        code, ident = h[9:11]
        data = h[13:]
        if not ident or h != signal_frame(code, ident, data):
            raise ValueError('signalling envelope')
        if code == 8:
            self.pending.append(('echo', signal_frame(9, ident, data)))
        elif self.state == 'info' and code == 10 and data == b'\x02\x00':
            self.pending.append(('info', signal_frame(11, ident, pack('<HHI', 2, 0, 0))))
            self.state = 'connect'
        elif self.state == 'connect' and code == 2 and len(data) == 4:
            psm, remote = unpack('<HH', data)
            if psm != PSM or remote < 64:
                raise ValueError('invalid PSM or CID')
            self.remote = remote
            self.pending.append(('connect', signal_frame(3, ident, pack('<HHHH', LOCAL, remote, 0, 0))))
            self.pending.append(('config', signal_frame(4, 1, pack('<HHBBH', remote, 0, 1, 2, 48))))
            self.state = 'config'
        elif self.state == 'config' and code in (4, 5):
            header = pack('<HH', LOCAL, 0) + (bytes(2) if code == 5 else b'')
            options = data[len(header):]
            if not data.startswith(header) or (options and (len(options) != 4 or
                    options[:2] != b'\x01\x02' or int.from_bytes(options[2:], 'little') < 48)):
                raise ValueError('invalid configuration')
            if code == 4 and not self.config_in:
                self.config_in = True
                self.pending.append(('reply', signal_frame(5, ident, pack('<HHH', self.remote, 0, 0))))
            elif code == 5 and ident == 1 and not self.config_out:
                self.config_out = True
            else:
                raise ValueError('configuration order')
        else:
            raise ValueError('unexpected signalling request')
