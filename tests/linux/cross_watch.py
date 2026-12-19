import os
from pathlib import Path
from select import select
from subprocess import Popen, PIPE
from time import monotonic
import adapter
import radio


class Wire:
    challenge = b'\x07\x00\x00\x00\x7d\x7e\x01'

    def __init__(self, proc):
        self.proc = proc
        self.logs = []
        self.note = self.logs.append
        self.sent = 0
        for self.seq in range(1, 212):
            data = adapter.frame(self.seq, adapter.command(self))
            assert self.proc.stdin.write(data) == len(data)
            packet = bytearray()
            until = monotonic()+2
            while len(packet)<2 or packet[-1]!=126:
                packet.extend(self.read(adapter.remaining(until)))
            adapter.decode(self, packet)

    def setsockopt(self, level, name, value):
        assert (level, name, value) == (274, 4, b'\x04\x00')

    def transfer(self, ep, buf, t):
        assert ep == 2 and self.sent < 3 and 0 < t <= 0.15
        if self.sent:
            assert bytes(buf) == adapter.frame(212+self.sent, bytes([1,23+self.sent])+bytes.fromhex('fc080700000003000000'))
        self.sent += 1
        return self.proc.stdin.write(buf)

    def read(self, t):
        assert 0 < t <= 2
        if not select([self.proc.stdout], [], [], t)[0]:
            raise TimeoutError
        data = os.read(self.proc.stdout.fileno(), 1024)
        if not data:
            raise OSError('unexpected EOF')
        return data


def no_prompt(*args):
    raise AssertionError('unexpected prompt')


startup = dict(rc=0, outcome='captured', stopped=True, session='passed', windows=[dict(task=2)])
flags = [0, 0, 16, 16, 16, 1, 8, 2, 4, 4, None, None, 0, 16, 2]
for i, flag in enumerate(flags, 1):
    with Popen([Path('watch-peer').resolve(strict=True), '--wire', str(i)], stdin=PIPE, stdout=PIPE, bufsize=0) as proc:
        try:
            p = Wire(proc)
            try:
                radio.run(p, startup, None, confirm=no_prompt, ack_watch=True, start_diag=True, bond=True, external='02:00:00:00:00:22')
            except RuntimeError as exc:
                assert str(exc) == ('TX STOP UNCONFIRMED' if flag is None else 'air trial failed')
            else:
                raise AssertionError('reported success on a failed air trial')
            proc.stdin.close()
            assert proc.wait(timeout=3)==0 and proc.stdout.read()==b''
        finally:
            if proc.poll() is None:
                proc.kill()
    log = ' '.join(p.logs)
    assert p.sent == (1 if flag is None else 3) and p.challenge.hex() not in log and 'cancel buffered' not in log
    lines = [line.split('ms ', 1)[1] for line in p.logs if 'ms ack_watch ' in line]
    if flag is None:
        assert not lines and 'TX STOP UNCONFIRMED' in log
        print('case', i, 'blocked unconfirmed stop')
        continue
    assert len(lines)==1 and f'flags=0x{flag:02x}' in lines[0], (i,lines)
    if i not in (3, 4, 5):
        assert 'first_fault=0x80830160' in log and 'site=ccm-pre-ack' in log
    if flag:
        assert 'coverage=none' in log and 'samples=0 rx_busy=0 busy_edges=0 occupied=0' in log
    else:
        sample = '12 rx_busy=6 busy_edges=1' if i==2 else '12 rx_busy=0 busy_edges=0'
        assert 'coverage=sampled' in log and 'samples='+sample+' occupied=12' in log
        counters = 'poll=1 sync=1 request=1 drain=1 slots=12 missed=0 attempts=1 acks=0' if i==13 else 'poll=0 sync=0 request=0 drain=1 slots=12 missed=0 attempts=0 acks=0'
        assert counters in log and 'elapsed_us=615 gap_us=60 latency_us=3' in log
    print('case', i, lines[0])
print('PASS 15 Python to C service cases, 13 readbacks, 2 blocked, native test ESTALE mapped to SDK 133')
