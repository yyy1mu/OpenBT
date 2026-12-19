import os
import ctypes as c
import importlib.util
from pathlib import Path

root = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('adapter', root / 'adapter.py')
adapter = importlib.util.module_from_spec(spec)
spec.loader.exec_module(adapter)
P, I, U8 = c.c_void_p, c.c_int, c.c_ubyte


def load():
    usb = c.CDLL('libusb-1.0.so.0')
    for name, args, result in [
        ('init', [c.POINTER(P)], I), ('exit', [P], None),
        ('open_device_with_vid_pid', [P, c.c_uint16, c.c_uint16], P),
        ('get_device', [P], P), ('get_bus_number', [P], U8),
        ('get_device_address', [P], U8), ('claim_interface', [P, I], I),
        ('release_interface', [P, I], I), ('close', [P], None),
        ('bulk_transfer', [P, U8, P, I, c.POINTER(I), c.c_uint], I),
    ]:
        fn = getattr(usb, 'libusb_' + name)
        fn.argtypes, fn.restype = args, result
    return usb


def check(rc, where):
    if rc:
        raise OSError(f'libusb {where}: {rc}')


class Port:
    def __init__(self, usb, handle):
        self.usb, self.handle = usb, handle

    def transfer(self, ep, data, timeout):
        if not 0 < timeout <= 0.5:
            raise ValueError('invalid USB timeout')
        n = I()
        rc = self.usb.libusb_bulk_transfer(self.handle, ep, data, len(data),
                                            c.byref(n), max(1, int(timeout * 1000)))
        if not 0 <= n.value <= len(data):
            raise OSError('invalid byte count')
        if rc == -7 and ep == 0x82:
            if not n.value:
                raise TimeoutError('EP2 IN timeout')
        else:
            check(rc, 'EP2 transfer')
        return n.value

    def write(self, data, timeout):
        if data != adapter.frame(self.seq, adapter.command(self)):
            raise ValueError('not a USB28 read request')
        self.note(f"submit {self.seq}")
        buf = (U8 * len(data)).from_buffer_copy(data)
        if self.transfer(2, buf, timeout) != len(data):
            raise OSError('short EP2 OUT')

    def read(self, timeout):
        buf = (U8 * 1024)()
        n = self.transfer(0x82, buf, timeout)
        if not n:
            raise OSError('empty EP2 IN')
        return bytes(buf[:n])


def _claim(usb, expected, note, *, startup_cancel=False, after_probe=None, resume_probe=None):
    bus, address = expected
    if not (type(bus) is int and type(address) is int and 1 <= bus <= 255 and 1 <= address <= 127):
        raise ValueError('USB address required')
    ctx = P()
    check(usb.libusb_init(c.byref(ctx)), 'init')
    try:
        h = usb.libusb_open_device_with_vid_pid(ctx, 0x1a86, 0x5537)
        if not h:
            raise OSError('cannot open board')
        try:
            dev = usb.libusb_get_device(h)
            if not dev or (usb.libusb_get_bus_number(dev), usb.libusb_get_device_address(dev)) != expected:
                raise OSError('unexpected board location')
            check(usb.libusb_claim_interface(h, 0), 'claim')
            try:
                port = Port(usb, h)
                if startup_cancel:
                    _quiet(port)
                    data = adapter.frame(1, bytes.fromhex('0115fc00'))
                    if data != bytes.fromhex('7e012843424f0100000004000115fc00a506b1677e'):
                        raise ValueError('wrong USB28 cancel frame')
                    note('submit cancel')
                    buf = (U8 * len(data)).from_buffer_copy(data)
                    if port.transfer(2, buf, 0.5) != len(data):
                        raise OSError('short cancel OUT')
                    return
                result = (resume_probe or _pair)(port, note)
                if after_probe is not None:
                    return after_probe(port, result)
                return result
            finally:
                check(usb.libusb_release_interface(h, 0), 'release')
        finally:
            usb.libusb_close(h)
    finally:
        usb.libusb_exit(ctx)


def _quiet(port):
    try:
        port.read(0.05)
    except TimeoutError:
        return
    raise OSError('unexpected buffered USB data')


def _pair(port, note):
    port.note = note
    _quiet(port)
    return adapter.probe(port, _quiet)


def transact(usb, expected, record):
    with record.open('x', encoding='ascii') as journal:
        def note(line):
            journal.write(line + '\n')
            journal.flush()
            os.fsync(journal.fileno())
        note('USB28 %d/%d' % expected)
        address = _claim(usb, expected, note)
        note('complete')
        return address
