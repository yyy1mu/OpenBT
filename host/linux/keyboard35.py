import argparse
from hashlib import sha256
import os
from pathlib import Path
import re
import resource
import select
import signal
import socket
import sys
import termios
from time import monotonic

import dbus
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib
import bond33
import discover34
import live
import pair
from air import TARGET
from bluez_agent import ADAPTER, DEVICE
from hid35 import Keyboard

UUID = '00001124-0000-1000-8000-00805f9b34fb'
BASE = live.ROOT.parent.parent/'archive-usb34r/live34r-01'


def startup34r(prior):
    manifest = (prior/'evidence.sha256').read_bytes()
    if sha256(manifest).hexdigest() != '6738e90d1846f9021a69a2306a13d73a1fc0601637494096da98c0138f82e1de':
        raise ValueError('unverified startup')
    raw = (prior/'trial').read_bytes()
    if ((sha256(raw).hexdigest()+'  trial').encode() not in manifest.splitlines() or
            not raw.startswith(b'USB34 Linux on USB33R 2/61\n') or
            raw.count(b'verified encrypted reconnect without SSP, binding unchanged\n') != 1 or
            not raw.endswith(b'complete USB unchanged, hci0 idle, analog TX unmeasured\n')):
        raise ValueError('prior trial mismatch')
    data = re.findall(rb'^page (\d+) ([0-9a-f]{16})$',raw,re.M)
    if [int(i) for i,_ in data] != list(range(210)):
        raise ValueError('incomplete startup')
    return pair.adapter.summary([bytes.fromhex(x.decode('ascii')) for _,x in data])


def resume34r(port, note):
    boot = startup34r(BASE)
    port.note, port.seq, port.challenge = note, 211, b''
    bond33.advance(port,boot)
    note('USB34R verified previous startup and fresh page 209 seq=215')
    return boot


def profile(props):
    if (props.get('Address') != TARGET or props.get('Adapter') != ADAPTER or props.get('Blocked') or
            not all(props.get(k) for k in ('Paired','Bonded','Connected'))):
        raise RuntimeError('unexpected peer state')
    return bool(props.get('ServicesResolved') and UUID in props.get('UUIDs',()))


def properties(path):
    return live.check('/usr/bin/udevadm','info','--query=property','--path='+str(path))


def keyboard_event(root=Path('/sys/class/input'), query=properties):
    for event in sorted(root.glob('event[0-9]*')):
        dev = event/'device'
        try:
            if live.text(dev/'id/bustype') != '0005' or live.text(dev/'uniq').upper() != TARGET:
                continue
            bits = int(live.text(dev/'capabilities/key').split()[-1],16)
            if bits & 0x40000004 == 0x40000004 and 'ID_INPUT_KEYBOARD=1' in query(event).splitlines():
                return event.name
        except FileNotFoundError:
            continue


def confirmed(raw):
    return raw.lower() == b'yes\n'


def local_tty(fd):
    return (os.isatty(fd) and os.geteuid() == os.fstat(fd).st_uid and
            not any(os.environ.get(k) for k in ('SSH_TTY','SSH_CONNECTION','SSH_CLIENT')) and
            os.tcgetpgrp(fd) == os.getpgrp() and bool(termios.tcgetattr(fd)[3] & termios.ICANON))


class Host:
    link_factory = Keyboard

    def __init__(self, manual=False, hold=0.25):
        self.hold = hold
        self.probes = 0
        self.next_at = None
        if keyboard_event() or (manual and not local_tty(0)):
            raise RuntimeError('pre-existing keyboard or no local terminal')
        self.manual = manual
        self.bus = dbus.SystemBus(private=True, mainloop=DBusGMainLoop())
        self.context = GLib.MainContext.default()
        obj = self.bus.get_object('org.bluez', DEVICE, introspect=False)
        self.device = dbus.Interface(obj,'org.bluez.Device1')
        self.props = dbus.Interface(obj,'org.freedesktop.DBus.Properties')
        self.done = self.passed = self.requested = self.prompted = False
        self.connected = self.error = self.last = self.event = None
        self.poll_at = 0

    def close(self):
        self.bus.close()

    def success(self):
        self.connected = True

    def failed(self, exc):
        self.error = exc.get_dbus_name().split('.')[-1]
        self.connected = False

    def read(self, note):
        props = self.props.GetAll('org.bluez.Device1',timeout=0.4)
        resolved = profile(props)
        state = (int(bool(props.get('ServicesResolved'))), int(UUID in props.get('UUIDs',())),
                 int(bool(props.get('Trusted'))), self.connected)
        if self.last != state:
            note('BlueZ resolved=%s hid=%s trusted=%s result=%s'%state)
            self.last = state
        return resolved

    def probe_due(self, link, note):
        if self.manual or self.event is None or link.used or self.done or not link.hid_ready:
            return False
        now = monotonic()
        if self.next_at is None:
            self.next_at = now+0.28
        if now < self.next_at:
            return False
        self.probes += 1
        self.next_at = now+0.28
        link.next_probe(self.probes)
        note(f'probe serial={self.probes} psm=4097')
        return True

    def hid_step(self, link, note, dispatch_one):
        now = monotonic()
        for _ in range(8):
            if not self.context.iteration(False):
                break
        if not self.requested:
            if not link.ready:
                return False
            link.enable_hid()
            self.requested = True
            self.deadline = now+7
            note(f'echo matched bytes={len(link.token)} rx_cont={link.rx.continued} tx_cont={link.tx_continued}')
            resolved = self.read(note)
            kwargs = dict(reply_handler=self.success,error_handler=self.failed,timeout=5)
            if resolved or self.last[1]:
                note('BlueZ ConnectProfile HID')
                self.device.ConnectProfile(UUID, **kwargs)
            else:
                note('BlueZ Connect browse')
                self.device.Connect(**kwargs)
            return False
        if link.ended or now >= self.deadline:
            if not link.idle:
                return False
            note(f'HID incomplete ended={int(link.ended)} ready={int(link.hid_ready)} error={self.error} manual={int(self.manual)}')
            self.done = True
            return True
        if not link.ready or now < self.poll_at:
            return False
        self.poll_at = now + 0.05
        resolved = self.read(note)
        if self.error:
            note('BlueZ error='+self.error)
            self.done = True
            return True
        if not (resolved and self.connected and link.hid_ready):
            return False
        event = keyboard_event()
        if not event:
            return False
        if self.event is None:
            self.event = event
            note(f'keyboard target={TARGET} event={event} bus=0005 KEY_1=1 KEY_A=1 ID_INPUT_KEYBOARD=1')
            self.stable = now+self.hold
        if event != self.event:
            raise RuntimeError('keyboard replaced')
        if now < self.stable:
            return False
        if self.manual:
            if not self.prompted:
                if not local_tty(0):
                    raise RuntimeError('foreground tty required')
                termios.tcflush(0,termios.TCIFLUSH)
                print('HID ready. Type yes or YES + Enter now to send one 1 and release.',flush=True)
                self.prompted = True
                return False
            if not link.used:
                if not local_tty(0) or not select.select([0],[],[],0)[0]:
                    return False
                if (not confirmed(os.read(0,64)) or self.deadline-now < 1 or
                        monotonic() >= getattr(self,'cutoff',self.deadline)):
                    note('manual declined or too late')
                    self.done = True
                    return True
                note('manual confirmed')
                dispatch_one()
                return False
            if not link.released:
                return False
        self.done = self.passed = True
        note(f'HID verified input_pairs={int(link.released)}')
        return True


def main():
    parser = argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument('boot', choices=('cold','resume34r'))
    parser.add_argument('bus',type=int)
    parser.add_argument('address',type=int)
    parser.add_argument('--manual', action='store_true')
    args = parser.parse_args()
    if socket.gethostname()!='omnicore-lab' or os.geteuid()==0 or (args.manual and not local_tty(0)):
        raise SystemExit('unprivileged omnicore-lab; manual requires local foreground terminal')
    resource.setrlimit(resource.RLIMIT_CORE, (0,0))
    os.umask(0o077)
    for sig in (signal.SIGTERM,signal.SIGINT,signal.SIGALRM):
        signal.signal(sig,live.cancel)
    signal.alarm(70)
    try:
        discover34.execute((args.bus,args.address),args.boot=='resume34r',factory=lambda:Host(args.manual),
                           resume_fn=resume34r,previous=((2,61),'2-2',1748719),version='USB35')
    except Exception as exc:
        raise SystemExit(f'USB35 stopped {discover34.failure_site(exc)} errno={getattr(exc,"errno",None)}') from None
    finally:
        signal.alarm(0)
    print('USB35_HID_PASS ANALOG_TX_UNMEASURED')


if __name__=='__main__':
    main()
