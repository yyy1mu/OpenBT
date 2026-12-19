import argparse
import errno
import fcntl
import os
import signal
import secrets
import socket
import struct
from time import monotonic, sleep
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
import live
import pair
from adapter import frame, remaining, SESSION, secure_launch
from air import Channel, SOURCE, TARGET, PSM, FINISH


def write(port, packet):
    buf = (pair.U8 * len(packet)).from_buffer_copy(packet)
    if port.transfer(2, buf, 0.15) != len(packet):
        raise OSError('short air write')


def packets(buf):
    while buf:
        if buf[0] != 126:
            raise ValueError('air framing')
        end = buf.find(b'~', 1)
        if end < 0:
            if len(buf) > 550:
                raise ValueError('oversized packet')
            break
        packet = bytes(buf[:end+1])
        del buf[:end+1]
        body = packet[1:-1].replace(b'}^', b'~').replace(b'}]', b'}')
        yield packet, body[11:-4]


SOL_BLUETOOTH = 274
BT_SECURITY = 4
BT_SECURITY_FIPS = 4


SITES = ('window', 'page', 'task', 'uart', 'host', 'cancel', 'route', 'ack', 'rx', 'pdu',
         'feature', 'submit', 'pair-service', 'pair-input', 'io-start', 'auth', 'sc', 'ccm',
         'prompt', 'confirm', 'emit', 'host-state', 'wait-reply', 'wait-request', 'pair-setup',
         'ccm-pre-ack', 'ccm-post-ack')
PHASES = ('init', 'features', 'io', 'ssp', 'auth', 'sc', 'ccm-start', 'encrypted', 'plain')
TRACE = struct.Struct('<iI12BHH')


SDK_ESTALE = 133
SESSION_CAUSES = (None, 'task', 'epoch', 'ticket', 'halted', 'config', 'probe', 'mode', 'generation')
CFG_RESULTS = ('invalid', 'stale', 'busy', 'interrupted', 'error', 'submitted', 'handed')


def session_trace(site, fields):
    cause, words, cfg, probe, mode, gen, status, event = fields
    if not 0 < cause < len(SESSION_CAUSES) or words not in ((4,) if site == 26 else (0,1,2,3,255)):
        raise ValueError('invalid air trace')
    prefix = f"ccm cause={SESSION_CAUSES[cause]} words={'invalid' if words == 255 else words}"
    if cause <= 4:
        if any(x != 255 for x in fields[2:]):
            raise ValueError('invalid air trace')
        return prefix + ' registers=unavailable'
    if (cfg >= len(CFG_RESULTS) or cfg == 2 or (cfg == 6) != (cause != 5) or gen > 3 or
            (probe != 255 and probe & ~0x3c) or (mode != 255 and mode & ~0x77) or
            (status != 255 and status > 63) or (event != 255 and event > 7) or
            (cause == 6 and probe == 4) or (cause > 6 and probe != 4) or
            (cause == 7 and mode == 0x43) or (cause == 8 and (mode != 0x43 or not gen))):
        raise ValueError('invalid air trace')

    def sample(value):
        return 'overflow' if value == 255 else f'0x{value:02x}'

    probe_label = 'probe_late' if cause < 6 else 'probe'
    mode_label = 'mode_late' if cause < 7 else 'mode'
    gen_label = 'gen_late' if cause < 8 else 'gen'
    return (f'{prefix} cfg={CFG_RESULTS[cfg]} {probe_label}={sample(probe)} {mode_label}={sample(mode)} '
            f'{gen_label}_changed={gen & 1} {gen_label}_clearing={gen >> 1} '
            f'cfg_status_late={sample(status)} event_status_late={sample(event)}')


FAULT_BITS = ('rx_failed', 'link_abort', 'inactive', 'slot_missed', 'connection_blocked',
              'sync_unlocked', 'recovering', 'rx_exhausted', 'tx_abort', 'owner_conflict',
              'submit_rejected', 'first_occupied', 'start_denied', 'context_changed',
              'radio_reset', 'link_lost', 'outstanding', 'secure_enabled', 'prior_miss',
              'ack', 'attempt', 'ack_pending', 'attempted', 'submitted', 'halt', 'ack_error',
              'event_fault', 'tx_fault', 'rx_fault', 'pause_fault', 'iv_fault')


ACL_FAULTS = (
    'none ack-interrupted ack-stale ack-invalid ack-ticket ack-count ack-attempts ack-pause '
    'ack-resume ack-ping rx-interrupted rx-stale rx-invalid rx-kind rx-ticket rx-count rx-seqn '
    'resume-limit pause-data early-data empty-data orphan-tx tx-format tx-limit control-type '
    'pause-state pause-busy iv-same iv-repeat control-length control-unknown ping-state '
    'query-invalid detach ping-full pause-timeout auth-timeout ping-timeout tx-submit '
).split()


def trace_result(data, note, *, secure=False):
    error, us, site, phase, detail, bits, *fields, count, acked = TRACE.unpack(data)
    if (site >= len(SITES) or phase >= len(PHASES) or error > 0 or
            (us != 0xffffffff and us > 11000000)):
        raise ValueError('invalid air trace')
    if site in (25, 26):
        if not secure or error != -SDK_ESTALE or (phase, detail) != (6, 6) or bits & 0xf3 != 3:
            raise ValueError('invalid air trace')
        if fields[0] & 0x80:
            fields[0] &= 0x7f
            fault = count | (acked << 16)
            if fields[0] < 5 or not fault >> 31:
                raise ValueError('invalid first fault')
            flags = ','.join(name for i, name in enumerate(FAULT_BITS) if fault & (1 << i))
            extra = session_trace(site, fields) + f' first_fault=0x{fault:08x} flags={flags}'
        else:
            extra = session_trace(site, fields) + f' rx_packets={count} lmp_acked={acked}'
    else:
        llid, length, rx, rx_ext, tx, tx_ext, flight, action = fields
        metadata = ''
        if phase != 7 and llid & 0x80:
            first, last, llid = (llid >> 4) & 7, (llid >> 2) & 3, llid & 3
            if (not count or not llid or 0 < first < 4 or (llid == 3 and last & 2) or
                    (not last & 2 and length > 17)):
                raise ValueError('invalid plain RX metadata')
            types = ('DM1', 'DH1')
            metadata = f' rx_type={types[last >> 1]} seqn={last & 1} first_empty='
            metadata += f'{types[(first >> 1) & 1]} empty_seqn={first & 1}' if first else 'none'
        if phase in (2,3,4) and flight in (0x40,0x41,0x42):
            value = rx | (rx_ext << 8)
            if (bits & 0x1f != 15 or not count or llid not in (1,2) or
                    (flight != 0x42 and (site != 9 or error != -71)) or
                    (flight == 0x40 and action) or
                    (flight == 0x42 and (value > 44 or action not in (1,3,5,7,9,11)))):
                raise ValueError('invalid signaling header')
            if flight == 0x40:
                metadata += f' l2cap_cid={value} signal=rejected'
            else:
                status = 'ignored' if flight == 0x42 else 'rejected'
                metadata += f' l2cap_cid=1 code={action} cmd_len={value} signal={status}'
            rx = rx_ext = flight = action = 0
        if phase in (2,3,4) and flight & 0x80:
            if bits & 0x1f != 15 or not count or not action or flight & 63 > 44:
                raise ValueError('invalid signaling metadata')
            metadata += f' l2cap_cid=1 code={action} cmd_len={flight & 63} signal_acked={flight >> 6 & 1}'
            flight = action = 0
        acl = phase == 7 and bool(detail & 0x80)
        if acl:
            reason = detail & 0x7f
            marker = action >> 6
            action &= 63
            if (not secure or not bits & 16 or reason >= len(ACL_FAULTS) or
                    (reason and (site != 17 or not error)) or flight & 7 > 6 or
                    action not in (0,1,17,23,33,34) or (llid,length) != (0,0) and llid != 3):
                raise ValueError('invalid encrypted trace')
        if (llid > 3 or length > 27 or (llid != 3 and (rx or rx_ext)) or (rx >> 1 != 127 and rx_ext) or
                (tx >> 1 != 127 and tx_ext) or (llid == 3 and not 1 <= length <= 17) or
                (rx_ext and length < 2) or (not acl and (flight > 8 or action > 8))):
            raise ValueError('invalid air trace')
        extra = (f'plain rx_packets={count} llid={llid} len={length} rx_op={rx>>1} tid={rx & 1} ext={rx_ext} '
                 f'tx_op={tx>>1} tid={tx & 1} ext={tx_ext} flight={flight} action={action} lmp_acked={acked}{metadata}')
        if acl:
            version = 'USB35T' if marker else 'USB35S'
            afh = ('unknown','unseen','disabled','enabled')[marker]
            extra = (f'{version} fault={ACL_FAULTS[reason]} set_afh={afh} last_control_len={length} '
                     f'rx_op={rx>>1} tid={rx & 1} ext={rx_ext} tx_op={tx>>1} tid={tx & 1} ext={tx_ext} '
                     f'pause={flight&7} ping={flight>>3&3} due={flight>>5&1} rx_next={flight>>6&1} '
                     f'inflight={flight>>7} pending={action} plain_packets={count} lmp_acked={acked}')
    elapsed = 'unknown' if us == 0xffffffff else str(us)
    note(f'arm site={SITES[site]} phase={PHASES[phase]} detail={detail} error={error} accept_us={elapsed}')
    note(f'host_accept={bits & 1} accepted={bits>>1 & 1} local_setup={bits>>2 & 1} peer_setup={bits>>3 & 1} '
         f'encrypted={bits>>4 & 1} waiting={bits>>5 & 1} tx_pending={bits>>6 & 1} rx_pending={bits>>7 & 1}')
    note(extra)
    return error, us, site, phase, bits


ACK_WATCH = struct.Struct('<BBH6I8H')


def watch_result(h, route):
    if h == bytes.fromhex('040e040118fc01'):
        return 'unsupported'
    if h == bytes.fromhex('040e040118fc0c'):
        return 'unavailable'
    if len(h) != 15 + ACK_WATCH.size or h[:15] != bytes.fromhex('040e380118fc00') + route:
        raise ValueError('watch event')
    version, flags, latency, elapsed, gap, samples, busy, edges, occupied, *delta = ACK_WATCH.unpack_from(h, 15)
    if (version != 1 or flags & ~0x3f or (flags & 15) not in (0, 1, 2, 4, 8) or
            max(busy, occupied) > samples or bool(busy) != bool(edges) or
            edges > min(busy, samples - busy + 1) or 65535 in delta or (not samples and any(delta))):
        raise ValueError('watch counters')
    if flags & 32:
        return 'clock-invalid'
    if (elapsed > 11000000 or not latency <= gap <= elapsed or (not samples and gap != elapsed) or
            samples > elapsed // 50 + 1 or (latency > 100 and not flags & 8)):
        raise ValueError('watch timing')
    coverage = 'none' if not samples else 'partial' if flags or gap > 100 else 'sampled'
    poll, sync, request, drain, slots, missed, attempts, acks = delta
    return (f'coverage={coverage} flags=0x{flags:02x} elapsed_us={elapsed} gap_us={gap} latency_us={latency} '
            f'samples={samples} rx_busy={busy} busy_edges={edges} occupied={occupied} '
            f'poll={poll} sync={sync} request={request} drain={drain} slots={slots} missed={missed} '
            f'attempts={attempts} acks={acks}')


START_REPORT = struct.Struct('<BiI8I5B')
START_STAGES = ('', 'snapshot', 'config', 'handoff', 'query', 'mode', 'verify', 'enqueue', 'queued')


def start_result(h, route):
    if h == bytes.fromhex('040e040119fc01'):
        return 'unsupported'
    if h == bytes.fromhex('040e040119fc0c'):
        return 'unavailable'
    if len(h) != 15 + START_REPORT.size or h[:15] != bytes.fromhex('040e3a0119fc00') + route:
        raise ValueError('start event')
    code, error, fault, *values = START_REPORT.unpack_from(h, 15)
    rearmed = bool(code & 0x80)
    stage = (code & 0x7f) - 16
    if rearmed and stage not in (7, 8):
        raise ValueError('unexpected TX rearm')
    ticks, polls = values[:4], values[4:8]
    snapshot, cfg, probe, query, mode = values[8:]
    if (not 1 <= stage <= 8 or error > 0 or (error == 0) != (stage == 8) or cfg > 6 or
            (stage == 8 and fault) or any(n > cap for n, cap in zip(polls, (8192, 16384, 16384, 65536)))):
        raise ValueError('start status')
    details = []
    for i, index in enumerate((1, 3, 4, 5)):
        if stage < index and (polls[i] or ticks[i]):
            raise ValueError('unexpected wait')
        name = START_STAGES[index]
        details.append(f'{name}_polls={polls[i]} {name}_ticks={ticks[i]}')
    return (f'stage={START_STAGES[stage]} error={error} first_fault=0x{fault:08x} '
            f'snapshot=0x{snapshot:02x} cfg={cfg} probe=0x{probe:02x} query=0x{query:02x} mode=0x{mode:02x} '
            + ' '.join(details) + (' tx_rearmed=1' if rearmed else ''))


def read_diagnostic(port, stream, task, seq, command, decode):
    limit = 150 if command[1] == 0x18 else 154
    route = struct.pack('<II', stream, task)
    end = monotonic() + 0.25
    buf = bytearray()
    try:
        write(port, frame(seq, command + route))
        while True:
            chunk = port.read(remaining(end))
            remaining(end)
            buf.extend(chunk)
            if not chunk or len(buf) > limit or buf[0] != 126:
                return 'invalid'
            if 126 in buf[1:]:
                packet, h = next(packets(buf))
                if buf or packet != frame(seq, h):
                    return 'invalid'
                return decode(h, route)
    except InterruptedError:
        raise
    except TimeoutError:
        return 'timeout'
    except OSError:
        return 'io'
    except ValueError:
        return 'invalid'


def read_ack_watch(port, stream, task):
    return read_diagnostic(port, stream, task, 213, bytes.fromhex('0118fc08'), watch_result)


def run(port, result, peer, confirm=None, *, agent=None, ack_watch=False, start_diag=False, bond=False, key=None, discovery=None, external=None, external_hid=False):
    if external_hid and (external is None or key is None):
        raise ValueError('HID requires a bound external central')
    if external is not None and (peer is not None or agent or discovery is not None or not bond or not start_diag):
        raise ValueError('external central requires dedicated secure USB session')
    if external is None and peer is None:
        raise ValueError('missing peer')
    if discovery is not None and (not bond or key is None or not start_diag or confirm or agent):
        raise ValueError('SDP requires authenticated reconnect')
    launch = port.seq + 1
    if bond and (not start_diag or launch < 212 or (launch-212)%4 or launch > 0xfffffffd or
                 (launch > 212 and key is None)):
        raise ValueError('invalid binding lifecycle')
    stream = int.from_bytes(port.challenge[:4], 'little')
    if ((not bond and port.seq != 211) or len(port.challenge) != 7 or stream in (0, SESSION) or
            result['rc'] or result['outcome'] != 'captured' or not result['stopped'] or
            result['session'] != 'passed'):
        raise ValueError('startup not verified')
    task = (result['windows'][-1]['task'] + (launch-212)//4) % 0xffffffff + 1
    prompt = None
    if agent is not None:
        if confirm is not None:
            raise ValueError('conflicting confirmation handlers')
        confirm = agent
    secure = confirm is not None or key is not None
    if start_diag and not ack_watch:
        raise ValueError('start diagnostics require ACK watch')
    if ack_watch and not secure:
        raise ValueError('ack watch requires secure mode')
    if secure:
        if key is None and not callable(confirm):
            raise ValueError('missing numeric comparison')
        if external is None:
            peer.setsockopt(SOL_BLUETOOTH, BT_SECURITY, bytes([BT_SECURITY_FIPS, 0]))

    def compare(number):
        remaining(comparison_deadline)
        matched = confirm(number, comparison_deadline)
        remaining(comparison_deadline)
        return matched is True

    if external is not None:
        from mac35 import MacLink
        channel = MacLink(external, key, lambda line: note(line), compare if confirm is not None else None, hid=external_hid)
    elif discovery is None:
        channel = Channel(compare if confirm is not None else None, bond=bond, key=key)
    else:
        from l2cap34 import Link
        channel = getattr(discovery, 'link_factory', Link)(key, lambda line: note(line))
    opcode = 0x1a if bond else 0x16
    buf = bytearray()
    start = monotonic()
    deadline = start + 10
    comparison_deadline = deadline
    tx = rx = 0
    launched = sent = echoed = finished = terminal = False
    security_deadline = None
    security_confirmed = False
    last_security = None

    def note(line):
        port.note(f'{int((monotonic()-start)*1000)}ms {line}')

    def security_ready():
        nonlocal security_deadline, security_confirmed, last_security
        security = peer.getsockopt(SOL_BLUETOOTH, BT_SECURITY, 2)
        now = monotonic()
        if len(security) != 2:
            note(f'BT_SECURITY invalid_size={len(security)}')
            raise ValueError('malformed peer security')
        if security != last_security:
            note(f'BT_SECURITY level={security[0]} key_bytes={security[1]}')
            last_security = security
        if security_deadline is not None and now >= security_deadline:
            note('BT_SECURITY pending timeout')
            raise ValueError('peer security confirmation expired')
        if not security_confirmed and security == bytes([BT_SECURITY_FIPS, 0]):
            if security_deadline is None:
                security_deadline = min(deadline, now + 0.250)
            return False
        if security != bytes([BT_SECURITY_FIPS, 16]):
            raise ValueError('peer Secure Connections security unconfirmed')
        security_deadline = None
        security_confirmed = True
        note('peer Secure Connections and 128-bit key confirmed')
        return True

    def send(h):
        nonlocal tx
        tx += 1
        write(port, frame(tx, h, stream))

    def receipt(packet, h):
        nonlocal terminal
        if (len(h) != 37 + TRACE.size or h[:6] != bytes([4,14,58,1,opcode,252]) or h[28] != 0x28 or
                packet != frame(launch, h) or h[7:14] != port.challenge):
            return False
        actual = int.from_bytes(h[15:19], 'little')
        if actual != task:
            return False
        marker = h[23]
        diag = int.from_bytes(h[24:28], 'little')
        if marker not in (0xa0, 0xa4, 0xa5, 0xa6, 0xa7) or (not marker & 2 and diag):
            return False
        terminal = True
        flags = int.from_bytes(h[20:22], 'little')
        codes = struct.unpack('<4H', h[29:37])
        values = [str(code*250) if code <= 359 else 'unknown' for code in codes]
        note(f'stopped={h[14]} status={h[6]} task={actual} window={h[19]} flags={flags:x} reply={h[22]:x}')
        note(f'page_sample={marker>>2&1} tx_seen={marker&1} id1_valid={marker>>1&1} '
             f'attempt={diag>>24} outcome={diag>>21&7} signals={diag>>15&63:02x} samples={diag&4095}')
        note(f'tx_atten_mdB start={values[0]},{values[1]} stop={values[2]},{values[3]}')
        if h[14] != 1 or codes[2:] != (359, 359):
            note('TX STOP UNCONFIRMED')
            raise RuntimeError('TX STOP UNCONFIRMED')
        error, us, site, phase, bits = trace_result(h[37:], note, secure=secure)
        expected = (7, 31) if secure else (8, 15)
        return (finished and not h[6] and not h[19] and flags & 3 == 3 and h[22] == 127 and
                codes[:2] == (40, 359) and not error and not site and us != 0xffffffff and
                (phase, bits & 31) == expected)

    try:
        if bond:
            mode = 5 if channel.reconnect else 4
            write(port, frame(launch, bytes([1, opcode, 252, 62]) + port.challenge + bytes([mode]) + secrets.token_bytes(48) + channel.peer))
        else:
            write(port, secure_launch(port.challenge) if secure else frame(212, bytes.fromhex('0116fc08') + port.challenge + b'\x03'))
        while True:
            if agent is not None and launched and channel.state in ('request', 'prompt'):
                agent.pump()
                if agent.closed:
                    raise RuntimeError('BlueZ cancelled comparison')
                remaining(comparison_deadline)
                if prompt is not None and agent.pending is not None:
                    response = channel.event(prompt)
                    prompt = None
                    send(response)
            left = remaining(deadline)
            if launched and not finished and external is not None:
                if channel.done and channel.ready and channel.acked and not buf:
                    send(FINISH)
                    finished = True
                    note('Mac echo confirmed and FPGA credit received')
            elif launched and not finished:
                err = peer.getsockopt(socket.SOL_SOCKET, socket.SO_ERROR)
                if err:
                    raise OSError(err, 'L2CAP peer')
                if channel.ready and not sent:
                    try:
                        endpoint = peer.getpeername()
                    except OSError as exc:
                        if exc.errno != errno.ENOTCONN:
                            raise
                    else:
                        if endpoint[:2] != (TARGET, PSM):
                            raise OSError('unexpected L2CAP endpoint')
                        if not secure or security_ready():
                            if peer.send(channel.token) != len(channel.token):
                                raise OSError('L2CAP test send')
                            sent = True
                            note(f'L2CAP configured, {len(channel.token)} bytes sent')
                if sent and not echoed:
                    try:
                        reply = peer.recv(max(64, len(channel.token)+1))
                    except BlockingIOError:
                        pass
                    else:
                        if reply != channel.token:
                            raise ValueError('L2CAP payload mismatch')
                        echoed = True
                        if getattr(discovery,'probes',0):
                            note(f'probe matched serial={discovery.probes}')
                if echoed and channel.acked:
                    if discovery is None:
                        done = True
                    elif hasattr(discovery, 'hid_step'):
                        def dispatch_one():
                            if (peer.getpeername()[:2] != (TARGET, PSM) or not security_ready()
                                    or remaining(deadline) < 1):
                                raise RuntimeError('HID session invalid')
                            send(channel.one())
                        done = discovery.hid_step(channel, note, dispatch_one)
                        if not done and discovery.probe_due(channel, note):
                            sent = echoed = False
                    else:
                        done = discovery.step(channel, note)
                    if done:
                        send(FINISH)
                        finished = True
                        note('L2CAP echo matched and FPGA credit received')
            try:
                buf.extend(port.read(min(left, 0.005 if launched else 0.1)))
            except TimeoutError:
                continue
            for packet, h in packets(buf):
                if packet == frame(launch, h):
                    passed = receipt(packet, h)
                    if ack_watch and terminal and not buf:
                        ack = read_diagnostic(port, stream, task, launch+1, bytes.fromhex('0118fc08'), watch_result)
                        note('ack_watch ' + ack)
                        if start_diag and (ack in ('unavailable', 'clock-invalid') or ack.startswith('coverage=')):
                            diag = read_diagnostic(port, stream, task, launch+2, bytes.fromhex('0119fc08'), start_result)
                            note('sc_start ' + diag)
                            if bond and not diag.startswith('stage=queued error=0 '):
                                passed = False
                        elif bond:
                            passed = False
                    if not passed or buf:
                        raise RuntimeError('air trial failed')
                    if channel.enroll:
                        if channel.key is None:
                            raise RuntimeError('missing binding')
                        return channel.key
                    return True
                rx += 1
                if not h or packet != frame(rx, h, stream) or finished:
                    raise ValueError('invalid air event')
                if not launched:
                    if h != bytes.fromhex('04ff0518') + task.to_bytes(4, 'little'):
                        raise ValueError('wrong ready task')
                    launched = True
                    comparison_deadline = monotonic() + (10 if secure else 3)
                    deadline = comparison_deadline + 1
                    if agent is not None:
                        agent.arm(comparison_deadline)
                    if external is not None:
                        note(f'MAC_PAGE_READY task={task} board_window_total_s=10')
                        continue
                    status = peer.connect_ex((TARGET, PSM))
                    if status not in (0, errno.EINPROGRESS, errno.EWOULDBLOCK):
                        raise OSError(status, 'directed page')
                    note(f'page task={task}')
                else:
                    if agent is not None and channel.state == 'prompt':
                        if prompt is not None or len(h) != 13 or h[:3] != bytes([4, 0x33, 10]):
                            raise ValueError('unexpected confirmation sequence')
                        prompt = h
                        continue
                    out = channel.event(h)
                    if out:
                        send(out)
                    note(f'HCI rx={rx} type={h[0]} state={channel.state} tx={tx}')
    finally:
        if not terminal:
            buffered = len(buf)
            received = candidates = 0
            cancel_sent = False
            try:
                write(port, frame(launch, bytes.fromhex('0115fc00')))
                cancel_sent = True
                end = monotonic()+5
                while True:
                    while 126 in buf:
                        del buf[:buf.index(126)]
                        k = buf.find(b'~', 1)
                        if k<0:
                            break
                        raw = bytes(buf[:k+1])
                        del buf[:k]
                        if k == 1:
                            continue
                        candidates += 1
                        h = raw[1:-1].replace(b'}^', b'~').replace(b'}]', b'}')[11:-4]
                        receipt(raw, h)
                        if terminal:
                            break
                    if terminal or monotonic() >= end:
                        break
                    if len(buf)>550:
                        buf.clear()
                    try:
                        chunk = port.read(0.1)
                    except TimeoutError:
                        continue
                    received += len(chunk)
                    buf.extend(chunk)
            finally:
                note(f'cancel buffered={buffered} received={received} candidates={candidates} sent={int(cancel_sent)}')
                if not terminal:
                    note('TX STOP UNCONFIRMED')
                    raise RuntimeError('TX STOP UNCONFIRMED')


def execute(expected, secure=False, *, ack_watch=False, start_diag=False):
    if start_diag and not ack_watch:
        raise ValueError('start diagnostics require ACK watch')
    if ack_watch and not secure:
        raise ValueError('ack watch requires secure mode')
    fd = os.open(live.ROOT, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        before = live.idle(expected)
        with (live.ROOT/'trial').open('x', encoding='ascii') as log:
            def note(line):
                log.write(line+'\n')
                log.flush()
                os.fsync(log.fileno())
            def after(port, result):
                note('boot '+result['outcome'])
                with socket.socket(socket.AF_BLUETOOTH, socket.SOCK_SEQPACKET, socket.BTPROTO_L2CAP) as peer:
                    peer.bind((SOURCE, 0))
                    if peer.getsockname()[0] != SOURCE:
                        raise ValueError('unexpected Bluetooth controller')
                    peer.setblocking(False)
                    if secure:
                        from bluez_agent import registered
                        with registered() as agent:
                            note('BlueZ numeric comparison agent registered')
                            return run(port, result, peer, agent=agent, ack_watch=ack_watch, start_diag=start_diag)
                    return run(port, result, peer)
            note('USB28 %d/%d'%expected)
            primary = None
            try:
                ok = pair._claim(pair.load(), expected, note, after_probe=after)
            except BaseException as exc:
                primary = exc
                raise
            finally:
                try:
                    start = monotonic()
                    while live.check('/usr/bin/hcitool','-i','hci0','con') != 'Connections:':
                        if monotonic() - start >= 16:
                            raise ValueError('hci0 still busy')
                        sleep(0.2)
                    if live.idle(expected) != before:
                        raise OSError('bridge changed')
                    note(f'postflight hci0 idle after_ms={int((monotonic()-start)*1000)}')
                except Exception as cleanup:
                    text = 'postflight failed '+type(cleanup).__name__
                    if primary is not None:
                        primary.add_note(text)
                    note(text)
                    if primary is None:
                        raise
            if not ok:
                raise RuntimeError('no communication evidence')
            note('complete hci0 idle, analog TX unmeasured')
    finally:
        os.close(fd)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument('--usb28-air', action='store_true', required=True)
    parser.add_argument('--secure', action='store_true')
    parser.add_argument('--ack-watch', action='store_true', help='read USB31R diagnostics after confirmed secure stop')
    parser.add_argument('--start-diag', action='store_true', help='read USB32 start diagnostics after ACK watch')
    parser.add_argument('bus', type=int)
    parser.add_argument('address', type=int)
    args = parser.parse_args()
    if socket.gethostname()!='omnicore-lab' or os.geteuid()==0:
        raise SystemExit('unprivileged omnicore-lab required')
    os.umask(0o077)
    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGALRM):
        signal.signal(sig, live.cancel)
    signal.alarm(45)
    execute((args.bus,args.address), secure=args.secure, ack_watch=args.ack_watch, start_diag=args.start_diag)
    signal.alarm(0)
    print('USB28_SC_L2CAP_PASS ANALOG_TX_UNMEASURED' if args.secure else 'USB28_L2CAP_PASS ANALOG_TX_UNMEASURED')
