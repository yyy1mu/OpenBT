import argparse
import fcntl
import os
from pathlib import Path
import resource
import select
import signal
import socket
import sys
import tempfile
import termios
from time import monotonic

sys.path.insert(0,str(Path(__file__).resolve().parent))
import bond33
import live
import pair
import radio
from adapter import remaining
from air import peer_bytes
from hid35 import Keyboard


class MacLink(Keyboard):
    def __init__(self, address, key, note, confirm, *, hid=False):
        if hid and key is None:
            raise ValueError('HID requires reconnect')
        self.allow_hid = hid
        super().__init__(key, note, peer=peer_bytes(address), confirm=confirm)
        self.count = 0
        self.need = 1 if self.enroll else 6
        self.done = False

    def control(self, data):
        if data[:1] in (b'\x41',b'\x49'):
            return b'\x03'
        return super().control(data)

    def one(self):
        raise RuntimeError('no input reports in Mac diagnostics')

    def event(self, h):
        out = super().event(h)
        if self.allow_hid and self.acked and self.ready and not self.enabled and not self.ended:
            self.enable_hid()
        return out

    def echo(self, ch, data):
        if self.ended or self.done or len(data)!=17 or (self.count and not self.acked):
            raise ValueError('invalid probe state')
        if self.count == self.need:
            if data != b'M35!'+self.token[4:]:
                raise ValueError('missing Mac receipt')
            if self.allow_hid and not self.hid_ready:
                raise ValueError('expected both HID channels')
            self.done = True
            self.note(f'Mac confirmed probes={self.count} hid_channels={int(self.hid_ready)} input_pairs=0')
            return
        if data[:5] != b'M35?'+bytes([self.count]):
            raise ValueError('invalid Mac sequence')
        now = monotonic()
        if not self.count:
            self.first = now
        elif self.count == 5 and now-self.first < 4.8:
            raise ValueError('short reconnect observation')
        self.token = data
        self.seen = self.acked = False
        super().echo(ch, data)
        self.count += 1
        self.note(f'Mac probe={self.count} span_ms={int((now-self.first)*1000)}')


def terminal():
    fd=sys.stdin.fileno()
    if (not os.isatty(fd) or not sys.stdout.isatty() or os.ttyname(fd)!=os.ttyname(sys.stdout.fileno())
            or os.tcgetpgrp(fd)!=os.getpgrp() or os.fstat(fd).st_uid!=os.getuid()
            or not termios.tcgetattr(fd)[3] & termios.ICANON
            or any(os.getenv(k) for k in ('SSH_TTY','SSH_CLIENT','SSH_CONNECTION'))):
        raise RuntimeError('local terminal required')
    return fd


def compare(number, deadline):
    fd=terminal()
    termios.tcflush(fd,termios.TCIFLUSH)
    print(f'Match Mac {number:06d}? Type yes only if identical: ',end='',flush=True)
    return bool(select.select([fd],[],[],remaining(deadline))[0]) and os.read(fd,16).lower()==b'yes\n'


def check_usb(expected):
    identity=live.identify(expected)
    if live.check('/usr/bin/fuser',str(identity[1]),code=1) or live.identify(expected)!=identity:
        raise RuntimeError('USB changed or busy')
    return identity


def execute(expected, address, enroll, *, hid=False):
    peer_bytes(address)
    if enroll:
        terminal()
    fd=os.open(live.ROOT,os.O_RDONLY|os.O_DIRECTORY)
    try:
        fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB)
        before=check_usb(expected)
        boot_id=live.text(Path('/proc/sys/kernel/random/boot_id'))
        marker=f'usb-{boot_id}-{before[2]}'
        if any(live.ROOT.parent.glob('mac35-*/'+marker)):
            raise RuntimeError('cold boot required before next trial')
        vault=bond33.Vault(peer=address)
        key=vault.read()
        if (key is None)!=enroll:
            raise RuntimeError('binding mode mismatch')
        folder=Path(tempfile.mkdtemp(prefix='mac35-',dir=live.ROOT.parent))
        print(folder,flush=True)
        with (folder/'trial').open('x',encoding='ascii',buffering=1) as journal:
            def note(line):
                if line.startswith(('page ','confirmed ','session ')):
                    return
                print(line,file=journal)
                if 'MAC_PAGE_READY' in line or 'stopped=' in line or 'UNCONFIRMED' in line or 'CHECK_MAC_BINDING' in line:
                    print(line,flush=True)
            def after(port,boot):
                note('boot '+boot['outcome'])
                return radio.run(port,boot,None,confirm=compare if enroll else None,bond=True,key=key,
                                 external=address,external_hid=hid,start_diag=True,ack_watch=True)
            note('USB35P %d/%d peer=%s action=%s plain_trace=USB35P encrypted_trace=USB35T'%(*expected,address,'enroll' if enroll else 'hid' if hid else 'reconnect'))
            (folder/marker).touch(exist_ok=False)
            try:
                try:
                    result=pair._claim(pair.load(),expected,note,after_probe=after)
                finally:
                    if check_usb(expected)!=before:
                        raise RuntimeError('USB changed')
                if enroll:
                    vault.save(result)
                elif result is not True or vault.read()!=key:
                    raise RuntimeError('reconnect verification failed')
            except Exception:
                if enroll:
                    note('CHECK_MAC_BINDING before retry: verify both sides; no automatic removal')
                raise
            note('complete USB unchanged, no Linux HCI, analog TX unmeasured')
            os.fsync(journal.fileno())
    finally:
        os.close(fd)


if __name__=='__main__':
    p=argparse.ArgumentParser(allow_abbrev=False)
    p.add_argument('action',choices=('enroll','reconnect','hid'))
    p.add_argument('bus',type=int);p.add_argument('device',type=int);p.add_argument('peer')
    args=p.parse_args()
    if socket.gethostname()!='omnicore-lab' or not os.getuid():
        raise SystemExit('unprivileged omnicore-lab required')
    resource.setrlimit(resource.RLIMIT_CORE,(0,0));os.umask(0o077)
    def interrupt(sig,frame):
        raise InterruptedError()
    for sig in (signal.SIGTERM,signal.SIGINT,signal.SIGALRM):signal.signal(sig,interrupt)
    signal.alarm(45)
    try:
        execute((args.bus,args.device),args.peer,args.action=='enroll',hid=args.action=='hid')
    except Exception as exc:
        reason=str(exc) if str(exc) in ('cold boot required before next trial','binding mode mismatch',
                    'TX STOP UNCONFIRMED','local terminal required','air trial failed') else type(exc).__name__
        raise SystemExit('USB35P stopped: '+reason) from None
    print('USB35P verified')
