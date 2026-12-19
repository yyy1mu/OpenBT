from struct import pack, unpack

HANDLE = 0x10000
NAME = b'OmniCore Keyboard'
DESCRIPTOR = bytes.fromhex(
    '05 01 09 06 a1 01 05 07 19 e0 29 e7 15 00 25 01 75 01 95 08 81 02 '
    '95 01 75 08 81 01 95 05 75 01 05 08 19 01 29 05 91 02 95 01 75 03 91 01 '
    '95 06 75 08 15 00 25 65 05 07 19 00 29 65 81 00 c0')


def u16(n):
    return pack('>H', n)


def integer(n):
    return b'\x09' + u16(n)


def uuid(n):
    return b'\x19' + u16(n)


def seq(*fields):
    data = b''.join(fields)
    return (bytes([0x35, len(data)]) if len(data) < 256 else b'\x36' + u16(len(data))) + data


def text(data):
    return bytes([0x25, len(data)]) + data


def protocol(psm):
    return seq(seq(uuid(0x0100), integer(psm)), seq(uuid(0x0011)))


ATTRS = {
    0: b'\x0a' + pack('>I', HANDLE), 1: seq(uuid(0x1124)),
    4: protocol(0x11), 5: seq(uuid(0x1002)),
    6: seq(integer(0x656e), integer(106), integer(0x0100)),
    9: seq(seq(uuid(0x1124), integer(0x0101))), 13: seq(protocol(0x13)),
    0x0100: text(NAME), 0x0101: text(b'Bluetooth keyboard'), 0x0102: text(b'OmniCore'),
    0x0201: integer(0x0111), 0x0202: b'\x08\x40', 0x0203: b'\x08\0',
    0x0204: b'\x28\0', 0x0205: b'\x28\0',
    0x0206: seq(seq(b'\x08\x22', text(DESCRIPTOR))),
    0x0207: seq(seq(integer(0x0409), integer(0x0100))),
    0x0209: b'\x28\0', 0x020a: b'\x28\0', 0x020b: integer(0x0101),
    0x020d: b'\x28\0', 0x020e: b'\x28\0',
}
RECORD = seq(*(integer(k) + v for k, v in ATTRS.items()))


def pdu(code, tid, body):
    return pack('>BHH', code, tid, len(body)) + body


class Invalid(Exception):
    pass


class Reader:
    def __init__(self, data):
        self.data = data
        self.pos = 0

    def take(self, n):
        start = self.pos
        self.pos += n
        if self.pos > len(self.data):
            raise Invalid(3)
        return self.data[start:self.pos]

    def number(self, n):
        return int.from_bytes(self.take(n), 'big')

    def elements(self, sizes):
        tag = self.number(1)
        if tag not in (0x35, 0x36, 0x37):
            raise Invalid(3)
        part = Reader(self.take(self.number(1 << (tag-0x35))))
        items = []
        while part.pos < len(part.data):
            size = sizes.get(part.number(1))
            if not size:
                raise Invalid(3)
            items.append((size, part.number(size)))
        if not items:
            raise Invalid(3)
        return items


def matches(reader):
    ids = reader.elements({0x19: 2, 0x1a: 4, 0x1c: 16})
    if len(ids) > 12:
        raise Invalid(3)
    for n, value in ids:
        if n == 16:
            if value & ((1 << 96)-1) != 0x00001000800000805f9b34fb:
                return False
            value >>= 96
        if value not in (0x1124, 0x1002, 0x0100, 0x0011):
            return False
    return True


def attributes(reader):
    ranges = []
    for n, x in reader.elements({9: 2, 10: 4}):
        lo, hi = (x, x) if n == 2 else (x >> 16, x & 65535)
        if lo > hi:
            raise Invalid(3)
        ranges.append((lo, hi))
    return seq(*(integer(k) + v for k, v in ATTRS.items() if any(lo <= k <= hi for lo, hi in ranges)))


class Server:
    def __init__(self):
        self.continuation = None
        self.serial = 0

    def reply(self, raw, mtu):
        if len(raw) < 5 or mtu < 48:
            raise ValueError('short SDP header or MTU')
        code, tid, length = unpack('>BHH', raw[:5])
        try:
            if len(raw) != length + 5:
                raise Invalid(4)
            if code not in (2, 4, 6):
                raise Invalid(3)
            reader = Reader(raw[5:])
            if code == 4:
                if reader.number(4) != HANDLE:
                    raise Invalid(2)
                found = True
            else:
                found = matches(reader)
            maximum = reader.number(2)
            if maximum < (1 if code == 2 else 7):
                raise Invalid(3)
            if code != 2:
                record = attributes(reader)
                data = record if code == 4 else seq(record) if found else seq()
            query = (code, reader.data[:reader.pos])
            size = reader.number(1)
            token = reader.take(size)
            if reader.pos != length or size > 16:
                raise Invalid(5)
            offset = 0
            if token:
                if not self.continuation or self.continuation[:2] != (query, token):
                    raise Invalid(5)
                offset = self.continuation[2]
            self.continuation = None
            if code == 2:
                return pdu(3, tid, (pack('>HHI', 1, 1, HANDLE) if found else bytes(4)) + b'\0')
            limit = min(maximum, mtu-8)
            tail = b'\0'
            if len(data)-offset > limit:
                limit = min(maximum, mtu-12)
                self.serial += 1
                token = pack('>I', self.serial)
                self.continuation = (query, token, offset+limit)
                tail = b'\4'+token
            chunk = data[offset:offset+limit]
            return pdu(code+1, tid, u16(len(chunk))+chunk+tail)
        except Invalid as exc:
            return pdu(1, tid, u16(exc.args[0]))
