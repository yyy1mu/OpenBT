import argparse
import fcntl
import hmac
import os
from pathlib import Path
import re
import resource
import signal
import socket
import subprocess
import xml.etree.ElementTree as ET
from hashlib import sha256
from time import monotonic
import bond33
import live
import pair
import radio
from air import SOURCE, TARGET
from sdp34 import NAME


def inspect_search(data):
    if len(data) > 32768 or data.count(b'<record>') != 1 or data.count(b'</record>') != 1:
        return False
    try:
        root = ET.fromstring(data[data.index(b'<record>'):data.index(b'</record>')+9])
        attrs = {int(a.attrib['id'],0): a for a in root.findall('attribute')}
        if len(attrs) != len(root):
            return False

        def value(node, path):
            return int(node.find(path).attrib['value'],0)

        def protocol(node, port):
            pair = node.findall('sequence')
            return (len(pair)==2 and value(pair[0],'uuid')==0x0100 and
                    value(pair[0],'uint16')==port and value(pair[1],'uuid')==0x0011)

        name = attrs[0x100].find('text')
        text = name.attrib['value']
        label = bytes.fromhex(text) if name.get('encoding') == 'hex' else text.encode()
        return (label.rstrip(b'\0') == NAME and value(attrs[0],'uint32')==0x10000 and
                value(attrs[1],'sequence/uuid')==0x1124 and value(attrs[0x202],'uint8')==0x40 and
                protocol(attrs[4].find('sequence'),17) and protocol(attrs[13].find('sequence/sequence'),19))
    except (ET.ParseError, KeyError, ValueError, AttributeError):
        return False


class Search:
    def __init__(self):
        self.process = None
        self.done = self.passed = False

    def step(self, link, note):
        if self.process is None:
            if not link.ready:
                return False
            if not link.rx.continued or not link.tx_continued:
                raise ValueError('missing ACL fragments')
            note(f'echo matched bytes={len(link.token)} rx_cont={link.rx.continued} tx_cont={link.tx_continued}')
            self.process = subprocess.Popen(['/usr/bin/sdptool','-i','hci0','search','--xml','--bdaddr',TARGET,'HID'],
                                            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                            stderr=subprocess.DEVNULL, env=dict(os.environ, LC_ALL='C'))
            self.deadline = monotonic()+4
            return False
        if not self.done:
            if self.process.poll() is None:
                if monotonic() >= self.deadline:
                    raise TimeoutError('SDP timeout')
                return False
            output = self.process.communicate()[0]
            with (live.ROOT/'keyboard.xml').open('xb') as f:
                f.write(output)
            passed = inspect_search(output)
            note(f'sdptool rc={self.process.returncode} record_match={int(passed)} bytes={len(output)}')
            self.passed = not self.process.returncode and passed and link.peak == 2 and bool(link.sdp_requests)
            if self.passed:
                note('BlueZ HID 0x1124 OmniCore Keyboard control=17 interrupt=19')
            self.done = True
        return link.ready and not any(ch.psm == 1 for ch in link.channels.values())

    def close(self):
        if self.process is not None:
            if self.process.poll() is None:
                self.process.kill()
            self.process.wait(timeout=1)
            self.process.stdout.close()


def resume(port, note):
    prior = live.ROOT.parent.parent/'archive-usb33r/live33r-01'
    manifest = (prior/'evidence.sha256').read_bytes()
    if sha256(manifest).hexdigest() != 'ebeb2680ca23fe3b23554493e7719e095269bc44c83341fc888dd7e0808c0e24':
        raise ValueError('earlier evidence changed')
    raw = (prior/'trial').read_bytes()
    if (sha256(raw).hexdigest()+'  trial').encode() not in manifest.splitlines():
        raise ValueError('prior trial mismatch')
    if not raw.startswith(b'USB33R 2/59\n') or raw.count(b'verified encrypted reconnect without SSP\n') != 2:
        raise ValueError('prior result')
    data = re.findall(rb'^page (\d+) ([0-9a-f]{16})$',raw,re.M)
    if [int(i) for i,_ in data] != list(range(210)):
        raise ValueError('missing startup evidence')
    boot = pair.adapter.summary([bytes.fromhex(x.decode('ascii')) for _,x in data])
    port.note = note
    port.seq = 215
    port.challenge = b''
    bond33.advance(port,boot)
    note('USB33R verified previous startup and fresh page 209 seq=219')
    return boot


def exercise(port, boot, vault, factory=Search):
    key = vault.read()
    if key is None:
        raise RuntimeError('binding absent')
    bond33.require_peer(True)
    search = factory()
    try:
        with socket.socket(socket.AF_BLUETOOTH,socket.SOCK_SEQPACKET,socket.BTPROTO_L2CAP) as sock:
            sock.bind((SOURCE,0))
            if sock.getsockname()[0] != SOURCE:
                raise ValueError('wrong controller')
            sock.setblocking(False)
            result = radio.run(port, boot, sock, bond=True, key=key, ack_watch=True, start_diag=True, discovery=search)
    finally:
        search.close()
        bond33.wait_idle(port)
    bond33.require_peer(True)
    if result is not True or not search.done or not search.passed or not hmac.compare_digest(key,vault.read() or b''):
        raise RuntimeError('missing confirmation')
    port.note('verified encrypted reconnect without SSP, binding unchanged')
    return True


def failure_site(exc):
    tb = exc.__traceback__
    while tb.tb_next:
        tb = tb.tb_next
    code = tb.tb_frame.f_code
    return f'{type(exc).__name__} site={Path(code.co_filename).name}:{tb.tb_lineno} function={code.co_name}'


def execute(expected, continuing, *, factory=Search, resume_fn=resume,
            previous=((2,59), '2-2', 1747329), version='USB34', required_identity=None):
    fd = os.open(live.ROOT, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if os.path.lexists(live.ROOT/'trial'):
            raise RuntimeError('already recorded: keep trial, use a new verified run directory')
        before = live.idle(expected)
        if required_identity is not None and before != required_identity:
            raise RuntimeError('USB changed before claim')
        if continuing and (expected, before[0], before[2]) != previous:
            raise RuntimeError('USB instance changed')
        bond33.require_peer(True)
        vault = bond33.Vault()
        if vault.read() is None:
            raise RuntimeError('no existing binding')
        with (live.ROOT/'trial').open('x', encoding='ascii') as journal:
            def note(line):
                journal.write(line+'\n')
                journal.flush()
            def after(port,boot):
                note('boot '+boot['outcome'])
                return exercise(port,boot,vault,factory)
            firmware = version if version in ('USB35S','USB35T') else 'USB33R'
            note(version+f' Linux on {firmware} %d/%d'%expected)
            note(f'instance port={before[0]} inode={before[2]}')
            try:
                if not pair._claim(pair.load(), expected, note, after_probe=after, resume_probe=resume_fn if continuing else None):
                    raise RuntimeError('incomplete trial')
            except Exception as exc:
                note('failure '+failure_site(exc))
                raise
            finally:
                if live.idle(expected) != before:
                    raise RuntimeError('USB changed')
            note('complete USB unchanged, hci0 idle, analog TX unmeasured')
            os.fsync(journal.fileno())
    finally:
        os.close(fd)


if __name__=='__main__':
    parser = argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument('boot',choices=('cold','resume33r'))
    parser.add_argument('bus',type=int)
    parser.add_argument('address',type=int)
    args = parser.parse_args()
    if socket.gethostname()!='omnicore-lab' or os.geteuid()==0:
        raise SystemExit('unprivileged omnicore-lab required')
    resource.setrlimit(resource.RLIMIT_CORE, (0,0))
    os.umask(0o077)
    for sig in (signal.SIGTERM,signal.SIGINT,signal.SIGALRM):
        signal.signal(sig,live.cancel)
    signal.alarm(70)
    try:
        execute((args.bus,args.address),args.boot=='resume33r')
    except Exception as exc:
        raise SystemExit(f'USB34 stopped {failure_site(exc)} errno={getattr(exc,"errno",None)}') from None
    finally:
        signal.alarm(0)
    print('USB34_SDP_PASS ANALOG_TX_UNMEASURED')
