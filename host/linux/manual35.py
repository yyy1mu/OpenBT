from hashlib import sha256
import os
import resource
import signal
import socket
import sys
import termios
from time import monotonic

import bond33
import discover34
import keyboard35
import live

FIRST = '0a5ebe72a8070ce2a0366529382a16028ab51bcf30b72eccfbc7fefff2b34e6e'


def verified(raw, task):
    return (raw.startswith(b'USB35 Linux on USB33R 2/61\ninstance port=2-2 inode=1748719\n') and
            raw.endswith(b'complete USB unchanged, hci0 idle, analog TX unmeasured\n') and
            all(value in raw for value in (b'BT_SECURITY level=4 key_bytes=16\n',
                b'configured psm=17 ', b'configured psm=19 ', b'ID_INPUT_KEYBOARD=1\n',
                b'HID verified input_pairs=0\n', b'verified encrypted reconnect without SSP, binding unchanged\n',
                b'stopped=1 status=0 task=%d window=0 '%task, b'stop=89750,89750\n')))


def prior_boot(prior, digest=FIRST, task=6):
    manifest = (prior/'evidence.sha256').read_bytes()
    raw = (prior/'trial').read_bytes()
    if (sha256(manifest).hexdigest()!=digest or
            (sha256(raw).hexdigest()+'  trial').encode() not in manifest.splitlines() or not verified(raw,task)):
        raise ValueError('unverified HID recognition')
    return keyboard35.startup34r(keyboard35.BASE)


class TerminalHost(keyboard35.Host):
    def __init__(self):
        super().__init__(manual=True)
        self.flush_at = None
        self.cutoff = monotonic()+8.3

    def hid_step(self, link, note, dispatch_one):
        accepted = getattr(link,'accept_at',None)
        if accepted is not None:
            self.cutoff = min(self.cutoff, accepted+3.05)
        if not link.used and monotonic() >= self.cutoff:
            self.passed = False
            self.done = link.idle
            if self.done:
                note('manual confirmation window expired without input')
                print('Confirmation expired. No key sent.',flush=True)
            return self.done
        if self.flush_at is None:
            done = super().hid_step(link, note, dispatch_one)
            if not done or not self.passed:
                return done
            self.flush_at = monotonic()+0.5
        if not link.hid_ready or link.ended:
            self.passed = False
            return link.idle
        if monotonic() < self.flush_at:
            return False
        if not keyboard35.local_tty(0):
            raise RuntimeError('terminal changed')
        termios.tcflush(0,termios.TCIFLUSH)
        print('\nRelease acknowledged. Waiting for disconnect.',flush=True)
        return True


def run(manual, prior, digest, task):
    if socket.gethostname()!='omnicore-lab' or os.geteuid()==0 or sys.argv[1:]:
        raise SystemExit('unprivileged omnicore-lab; no arguments')
    if manual and (not keyboard35.local_tty(0) or not os.isatty(1) or os.ttyname(0)!=os.ttyname(1)):
        raise SystemExit('use the local foreground terminal on omnicore-lab')
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    os.umask(0o077)
    for sig in (signal.SIGTERM,signal.SIGINT,signal.SIGALRM):
        signal.signal(sig,live.cancel)

    def resume(port,note):
        boot = prior_boot(live.ROOT.parent/prior,digest,task)
        port.note, port.seq, port.challenge = note, 211+4*(task-5), b''
        bond33.advance(port,boot)
        note(f'USB35 verified task={task} fresh page 209 seq={port.seq}')
        return boot

    signal.alarm(70)
    try:
        discover34.execute((2,61),True,factory=TerminalHost if manual else keyboard35.Host,
                           resume_fn=resume,previous=((2,61),'2-2',1748719),version='USB35')
    except Exception as exc:
        raise SystemExit('USB35 stopped '+discover34.failure_site(exc)) from None
    finally:
        signal.alarm(0)
    print('USB35_HID_PASS input_pairs=%d ANALOG_TX_UNMEASURED'%manual)


if __name__=='__main__':
    run(False,'live35-01',FIRST,6)
