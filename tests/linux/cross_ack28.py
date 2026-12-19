import subprocess
import sys
from pathlib import Path
from unittest.mock import patch
import radio
from test_radio_secure import SecurePort, frame, run, CANCEL
from test_stop import DeadlinePort


class AckPort(SecurePort):
    def transfer(self, ep, buf, timeout):
        sent = super().transfer(ep, buf, timeout)
        if len(self.writes) == 3:
            self.events = [self.receipt]
        return sent


cases = {
    9: 'config', 10: 'mode', 11: 'probe', 12: 'task', 13: 'epoch', 15: 'config',
    17: 'config', 18: 'probe', 19: 'mode', 20: 'ticket', 21: 'generation', 22: 'config',
    23: 'config', 24: 'config', 25: 'config', 26: 'config', 27: 'probe', 28: 'epoch',
    29: 'probe', 30: 'config', 31: 'probe',
}
fields = {
    9: 'gen_late_changed=1', 10: 'mode=0x33', 11: 'probe=0x10', 12: 'registers=unavailable',
    15: 'gen_late_changed=1', 17: 'event_status_late=0x05', 18: 'probe=0x10', 19: 'mode=0x33',
    21: 'gen_changed=1', 22: 'gen_late_clearing=1', 23: 'cfg=stale', 24: 'cfg=submitted',
    25: 'cfg_status_late=0x20', 26: 'cfg=error', 27: 'probe=0x24', 28: 'words=invalid',
    29: 'probe=overflow', 30: 'probe_late=0x30', 31: 'event_status_late=0x03',
}
program = Path(sys.argv[1]).resolve(strict=True)
startup = dict(outcome='captured', stopped=True, session='passed', rc=0, windows=[dict(task=4)])
parts = 0
for i, cause in cases.items():
    result = subprocess.run([program, str(i), '--mock-receipt'], stdout=subprocess.PIPE, check=True, timeout=5).stdout
    assert len(result) == 47 and result[14] == 0x28
    port = AckPort('split')
    port.receipt = frame(212, bytes.fromhex('040e3a0116fc03') + port.challenge + result)
    with patch('adapter.secrets.token_bytes', side_effect=lambda n: bytes([91])*n):
        try:
            run(port, startup, port, confirm=port.confirm)
        except RuntimeError as exc:
            assert str(exc) == 'air trial failed', i
        else:
            raise AssertionError(i)
    assert len(port.writes) == 3 and port.calls == 1 and not port.checked and not port.sent
    words = {15:4, 17:2, 18:4, 19:4, 27:3, 28:'invalid', 31:1}.get(i, 0)
    site = 'ccm-post-ack' if words == 4 else 'ccm-pre-ack'
    log = ' '.join(port.logs)
    if i==30:assert 'first_fault=0x80830108' in log and 'tx_abort' in log and 'slot_missed' in log and 'rx_packets=' not in log
    for item in (f'site={site} ', f'cause={cause} ', f'words={words} ', 'stopped=1 status=3 task=5',
                 'error=-133 accept_us=1000000', 'encrypted=0', 'first_fault=0x80830108' if i==30 else 'lmp_acked=0', 'stop=89750,89750',
                 fields.get(i, 'registers=unavailable')):
        assert item in log, (i, item)
    for item in ('TX STOP UNCONFIRMED', 'rx_op=', 'cancel buffered=', port.challenge.hex(), '123456', '5b'*16):
        assert item not in log, i
    if i in (15, 17):
        for cut in range(1, len(port.receipt)):
            dp = DeadlinePort('ok')
            dp.prefix, dp.tail = port.receipt[:cut], port.receipt[cut:]
            with patch('radio.monotonic', lambda: dp.now), patch('adapter.time.monotonic', lambda: dp.now):
                try:
                    run(dp, startup, dp, agent=dp)
                except TimeoutError:
                    pass
                else:
                    raise AssertionError((i,cut))
            notes = ' '.join(dp.logs)
            assert dp.writes[1:] == [CANCEL] and f'site={site} ' in notes and 'TX STOP UNCONFIRMED' not in notes
            parts += 1
    print('case', i, site, cause, 'words', words)
print('PASS USB28 synthetic C to Python, SDK ESTALE mapped in fixture, cases', len(cases), 'split stops', parts)
