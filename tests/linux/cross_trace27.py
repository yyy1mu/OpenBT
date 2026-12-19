import errno
import os
from pathlib import Path
import subprocess
import radio
from test_radio import Port, frame, run


class ReceiptPort(Port):
    def end(self, rc):
        self.events.append(frame(212, bytes.fromhex('040e3a0116fc') + self.result[:1] + self.challenge + self.result[1:]))


cases = (
    ('pair-input', 'io', 2, errno.EPROTO), ('pdu', 'io', 2, errno.EPROTO),
    ('rx', 'io', 2, errno.ESTALE), ('submit', 'features', 7, errno.ESTALE),
    ('ack', 'features', 7, errno.EIO), ('window', 'io', 2, errno.ETIMEDOUT),
    ('wait-request', 'io', 2, errno.EPROTO), ('host', 'features', 7, errno.EPROTO),
    ('task', 'features', 0, errno.ESTALE), ('ack', 'io', 4, errno.ESTALE),
    ('rx', 'ssp', 1, errno.EIO), ('cancel', 'io', 2, errno.ECANCELED),
    ('window', 'io', 2, errno.EIO), ('pair-input', 'io', 2, errno.EPROTO),
    ('pdu', 'features', 1, errno.EPROTO), ('pdu', 'features', 0, errno.EPROTO),
    ('pdu', 'features', 0, errno.EPROTO), ('route', 'io', 2, errno.ESTALE),
    ('route','ssp',1,errno.ESTALE), ('route','ssp',1,errno.ESTALE),
    ('route','io',2,errno.ESTALE), *(('pdu','io',2,errno.EPROTO),)*4,
    ('submit','io',2,errno.EAGAIN), ('route','ssp',1,errno.ESTALE),
    ('route','io',2,errno.ESTALE), ('route','io',2,errno.ESTALE), ('ack','io',2,errno.ESTALE),
    ('route','io',2,errno.ESTALE),
    ('route','io',2,errno.ESTALE), ('route','io',2,errno.ESTALE), ('pdu','io',2,errno.EPROTO),
)
program = Path(__file__).resolve().parent.parent / 'trace03'
raw = subprocess.run([program, '--mock-receipts'], input=os.urandom(48 * len(cases)),
                     stdout=subprocess.PIPE, check=True, timeout=15).stdout
assert len(raw) == 48 * len(cases)
startup = dict(outcome='captured', stopped=True, session='passed', rc=0, windows=[dict(task=4)])
for i, (where, stage, detail, code) in enumerate(cases):
    port = ReceiptPort('early')
    port.result = raw[i * 48 : (i + 1) * 48]
    notes = []
    error, us, site, phase, bits = radio.trace_result(port.result[24:], notes.append)
    assert (error, radio.SITES[site], radio.PHASES[phase]) == (-code, where, stage), i
    assert f'detail={detail} ' in notes[0]
    if i in (7, 8):
        assert us == 0xffffffff and not bits & 1
    if i in (0, 1, 6, 13):
        assert us == 1000000 and bits & 15 == 15
        assert 'rx_packets=6 ' in notes[2] and 'lmp_acked=5' in notes[2]
    if i == 0:
        assert 'llid=3 len=5 rx_op=127 tid=1 ext=25 tx_op=49 tid=1 ext=0' in notes[2]
    if i == 1:
        assert 'llid=2 len=6 rx_op=0 tid=0 ext=0 ' in notes[2]
    if i == 9:
        assert 'tx_op=127 tid=0 ext=26 ' in notes[2]
    if i == 14:
        assert 'rx_type=DM1 seqn=1 first_empty=DH1 empty_seqn=1' in notes[2]
        assert 'rx_packets=5 llid=1 len=1' in notes[2] and 'tx_op=40 ' in notes[2]
    if i == 17:
        assert 'rx_type=DM1 seqn=0 first_empty=DH1 empty_seqn=1' in notes[2]
    if i in (18,19,26,27,28):
        assert 'l2cap_cid=1 code=10 cmd_len=2 signal_acked=1' in notes[2], notes[2]
    if i in (25,29,31,32):
        assert 'l2cap_cid=1 code=10 cmd_len=2 signal_acked=0' in notes[2]
    if i in (21,33):
        assert f'l2cap_cid={64 if i==21 else 65} signal=rejected' in notes[2] and 'signal_acked' not in notes[2]
    if i == 22:
        assert 'l2cap_cid=1 code=10 cmd_len=3 signal=rejected' in notes[2]
    if i == 30:
        assert 'l2cap_cid=1 code=1 cmd_len=2 signal=ignored' in notes[2]
    if i == 20:
        assert 'l2cap_cid=1 code=2 cmd_len=4 signal_acked=1' in notes[2]
    if i == 13:
        assert 'llid=3 len=17 rx_op=61 tid=0 ext=0 ' in notes[2]
    try:
        run(port, startup, port)
    except RuntimeError as exc:
        assert str(exc) == ('TX STOP UNCONFIRMED' if i == 12 else 'air trial failed'), i
    else:
        raise AssertionError(i)
    assert len(port.writes) == 1
    log = ' '.join(port.logs)
    assert port.challenge.hex() not in log and 'cddecc42' not in log
    if i == 12:
        assert 'stopped=0' in log and 'arm site=' not in log
    else:
        assert 'stopped=1' in log and all(line in log for line in notes)
    print('case', i, where, stage, detail, error, 'stop_flag', port.result[1])
print('PASS USB35P 34 synthetic C results to Python, 33 confirmed stops, 1 unsafe stop rejected')
