import argparse
import fcntl
import hmac
import os
import re
import resource
import secrets
import signal
import socket
import sys
from pathlib import Path
from time import monotonic, sleep

import dbus
import gi
gi.require_version('Secret', '1')
from gi.repository import Secret
sys.path.insert(0, str(Path(__file__).resolve().parent))
import live
import pair
import radio
from adapter import frame, SESSION, remaining
from air import SOURCE, TARGET, peer_bytes
from bluez_agent import ADAPTER, DEVICE, registered

ATTRS = {'local': TARGET, 'peer': SOURCE, 'type': '08'}
SCHEMA = Secret.Schema.new('org.omnicore.BRController.LinkKey.v1', Secret.SchemaFlags.NONE,
                           {k: Secret.SchemaAttributeType.STRING for k in ATTRS})
create = Secret.Item.create_sync


class Vault:
    def __init__(self, collection=None, *, peer=SOURCE):
        peer_bytes(peer)
        self.attrs = dict(ATTRS, peer=peer)
        if collection is None:
            self.service = Secret.Service.get_sync(Secret.ServiceFlags.OPEN_SESSION, None)
            collection = Secret.Collection.for_alias_sync(self.service, 'default', Secret.CollectionFlags.NONE, None)
        self.collection = collection

    def read(self):
        if self.collection is None or self.collection.get_locked():
            raise RuntimeError('binding collection unavailable')
        items = self.collection.search_sync(SCHEMA, self.attrs, Secret.SearchFlags.ALL, None)
        if not items:
            return None
        if len(items) != 1 or items[0].get_locked() or not items[0].load_secret_sync(None):
            raise RuntimeError('binding unavailable or ambiguous')
        text = items[0].get_secret().get_text()
        if not text or not re.fullmatch('[0-9a-f]{32}', text) or not int(text,16):
            raise RuntimeError('invalid binding')
        return bytes.fromhex(text)

    def save(self, key):
        if type(key) is not bytes or len(key)!=16 or not any(key) or self.read() is not None:
            raise RuntimeError('invalid or existing binding')
        value = Secret.Value.new(key.hex(), 32, 'text/plain')
        if not create(self.collection, SCHEMA, self.attrs, 'OmniCore BR/EDR test controller', value,
                      Secret.ItemCreateFlags.NONE, None) or not hmac.compare_digest(self.read() or b'', key):
            raise RuntimeError('binding verification failed')


def peer_state():
    bus = dbus.SystemBus(private=True)
    try:
        objects = dbus.Interface(bus.get_object('org.bluez', '/'), 'org.freedesktop.DBus.ObjectManager')
        table = objects.GetManagedObjects(timeout=2)
        adapter = table[ADAPTER]['org.bluez.Adapter1']
        peer = table.get(DEVICE, {}).get('org.bluez.Device1', {})
        if (adapter['Address'] != SOURCE or not adapter['Powered'] or adapter.get('Discovering') or
                (peer and (peer.get('Address') != TARGET or peer.get('Adapter') != ADAPTER or peer.get('Blocked')))):
            raise RuntimeError('controller or peer mismatch')
        return tuple(bool(peer.get(k)) for k in ('Paired','Bonded','Connected'))
    finally:
        bus.close()


def require_peer(bound):
    if peer_state() != (bound, bound, False):
        raise RuntimeError('unexpected BlueZ binding or connection state')


def wait_idle(port):
    start = monotonic()
    while live.check('/usr/bin/hcitool', '-i', 'hci0', 'con') != 'Connections:' or peer_state()[2]:
        if monotonic()-start >= 30:
            raise RuntimeError('disconnect timeout')
        sleep(0.25)
    port.note(f'hci0 idle after_ms={int((monotonic()-start)*1000)}')


def advance(port, boot):
    pair._quiet(port)
    challenge = secrets.token_bytes(7)
    if int.from_bytes(challenge[:4], 'little') in (0, SESSION) or challenge[:4] == port.challenge[:4]:
        raise ValueError('invalid next stream')
    seq = port.seq+4
    page = challenge + bytes([209])
    expected = frame(seq, bytes.fromhex('040e140114fc00') + page + bytes.fromhex(boot['snapshot'][-16:]))
    radio.write(port, frame(seq, bytes.fromhex('0114fc08') + page))
    end = monotonic()+0.5
    buf = bytearray()
    while len(buf)<len(expected):
        chunk = port.read(remaining(end))
        if not chunk:
            raise ValueError('empty rearm response')
        buf.extend(chunk)
    if buf != expected:
        raise ValueError('rearm snapshot mismatch')
    port.challenge, port.seq = challenge, seq


def trial(port, boot, key):
    with socket.socket(socket.AF_BLUETOOTH, socket.SOCK_SEQPACKET, socket.BTPROTO_L2CAP) as peer:
        peer.bind((SOURCE, 0))
        if peer.getsockname()[0] != SOURCE:
            raise ValueError('unexpected Bluetooth controller')
        peer.setblocking(False)
        if key is None:
            with registered() as agent:
                return radio.run(port, boot, peer, bond=True, agent=agent, ack_watch=True, start_diag=True)
        return radio.run(port, boot, peer, bond=True, key=key, ack_watch=True, start_diag=True)


def cycle(port, boot, vault, enroll):
    key = vault.read()
    if enroll != (key is None):
        raise RuntimeError('binding mode mismatch')
    for index in range(2):
        require_peer(key is not None)
        if index:
            advance(port, boot)
        port.note('begin reconnect' if key is not None else 'begin numeric comparison')
        try:
            result = trial(port, boot, key)
        finally:
            wait_idle(port)
        require_peer(True)
        if key is None:
            vault.save(result)
            key = vault.read()
            if key is None or not hmac.compare_digest(key, result):
                raise RuntimeError('binding missing after save')
            port.note('verified new authenticated binding')
        elif result is not True or not hmac.compare_digest(key, vault.read() or b''):
            raise RuntimeError('reconnect or binding check failed')
        else:
            port.note('verified encrypted reconnect without SSP')
    return True


def execute(expected, enroll):
    fd = os.open(live.ROOT, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        before = live.idle(expected)
        require_peer(not enroll)
        vault = Vault()
        if enroll != (vault.read() is None):
            raise RuntimeError('binding preflight failed')
        with (live.ROOT/'trial').open('x', encoding='ascii') as journal:
            def note(line):
                journal.write(line+'\n')
                journal.flush()
                os.fsync(journal.fileno())
            def after(port, boot):
                note('boot '+boot['outcome'])
                return cycle(port, boot, vault, enroll)
            note('USB33R %d/%d'%expected)
            try:
                if not pair._claim(pair.load(), expected, note, after_probe=after):
                    raise RuntimeError('missing evidence')
            finally:
                if live.idle(expected) != before:
                    raise RuntimeError('USB changed')
            note('complete USB unchanged, hci0 idle, analog TX unmeasured')
    finally:
        os.close(fd)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument('action', choices=('enroll','reconnect'))
    parser.add_argument('bus', type=int)
    parser.add_argument('address', type=int)
    args = parser.parse_args()
    if socket.gethostname()!='omnicore-lab' or os.geteuid()==0:
        raise SystemExit('unprivileged omnicore-lab required')
    resource.setrlimit(resource.RLIMIT_CORE, (0,0))
    os.umask(0o077)
    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGALRM):
        signal.signal(sig, live.cancel)
    signal.alarm(125)
    try:
        execute((args.bus,args.address), args.action=='enroll')
    except Exception as exc:
        raise SystemExit('USB33R stopped: '+type(exc).__name__) from None
    finally:
        signal.alarm(0)
    print('USB33R_SC_RECONNECT_PASS ANALOG_TX_UNMEASURED')
