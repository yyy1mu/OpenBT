from bootcheck import decode_checks,validate_checks
from window import series
from selection import calibration
from session import combine
import secrets
import struct
import time
import zlib

SESSION = 0x4f424328
COMMAND = bytes.fromhex('01091000')
EVENT = bytes.fromhex('040e0a0109100042dec0008202')


def frame(seq, h4, session=SESSION):
    body = struct.pack('<BIIH', 1, session, seq, len(h4)) + h4
    body += struct.pack('<I', zlib.crc32(body))
    return b'~' + body.replace(b'}', b'}]').replace(b'~', b'}^') + b'~'


def secure_launch(challenge):
    if len(challenge) != 7 or int.from_bytes(challenge[:4], 'little') in (0, SESSION):
        raise ValueError('invalid USB28 challenge')
    return frame(212, bytes.fromhex('0116fc38') + challenge + b'\x03' + secrets.token_bytes(48))


def remaining(end):
    left = end - time.monotonic()
    if left <= 0:
        raise TimeoutError('USB28 deadline')
    return left


def command(port):
    if port.seq == 1:
        return COMMAND
    if 2 <= port.seq <= 211 and len(port.challenge)==7:
        return bytes.fromhex('0114fc08') + port.challenge + bytes([port.seq-2])
    raise ValueError('invalid USB28 request')


def decode(port, packet):
    body = bytes(packet[1:-1]).replace(b'}^', b'~').replace(b'}]', b'}')
    event = body[11:-4]
    if packet != frame(port.seq,event):
        raise ValueError('session, framing, sequence or CRC')
    if port.seq==1:
        if event!=EVENT:
            raise ValueError('controller identity')
    elif len(event)!=23 or event[:15]!=bytes.fromhex('040e140114fc00')+command(port)[4:]:
        raise ValueError('snapshot page or challenge')
    return event


def exchange(port, h4, limit):
    if h4 != command(port):
        raise ValueError('unexpected read command')
    request = frame(port.seq, h4)
    deadline = min(limit, time.monotonic() + 1.5)
    for _ in range(3):
        end = min(deadline, time.monotonic() + 0.5)
        port.write(request, remaining(end))
        received = bytearray()
        while True:
            try:
                chunk = port.read(remaining(end))
            except TimeoutError:
                if received:
                    raise OSError('incomplete response')
                break
            remaining(end)
            received.extend(chunk)
            if not chunk or len(received) > 78 or received[0] != 126:
                raise ValueError('unexpected USB28 bytes')
            if 126 in received[1:]:
                return decode(port, received)
    raise TimeoutError('no USB28 response')


def check_header(page):
    if len(page)!=8 or page[:6]!=b'USB28\xce' or page[7]!=1 or page[6]>36:
        raise ValueError('snapshot header')


def original_summary(pages):
    if len(pages)!=206 or any(len(p)!=8 for p in pages):
        raise ValueError('snapshot size')
    check_header(pages[0])
    count=pages[0][6]
    stage,error,leave,reset,park,recovery,cleanup,rc=struct.unpack('<8i',b''.join(pages[1:5]))
    result=dict(stage=stage,error=error,cleanup=[leave,reset,park,recovery,cleanup],rc=rc,trials=[],
                alc_masks=[p.hex() for p in pages[7:9]],rx_scan=pages[5].hex(),load=pages[6].hex())
    outcome='startup_failed' if not count else 'captured'
    previous=None
    for i in range(36):
        offset=9+5*i if i<3 else 41+5*(i-3)
        raw=b''.join(pages[offset:offset+5])
        if i>=count:
            if any(raw):raise ValueError('unused trial data')
            continue
        source=7 if i%6==0 else target
        target=(i//6+(0,1,5,2,4,3)[i%6])%6
        a,b,before,after,status,h,duration,rx,tx,live=struct.unpack('<10I',raw)
        if i+1<count and (status!=1 or after!=live or h>>14&3!=3):
            raise ValueError('continued after failed trial')
        if (a,b,before)!=(source,target,24|source) or not 1<=status<=9:
            raise ValueError('transition')
        result['trials'].append(dict(source=a,target=b,status=status,header=h,duration=duration,rx=rx,tx=tx,live=live,after=after))
        if status>3:
            outcome='measurement_failed'
            continue
        if (h&0x3ff)!=(a<<4|b<<7|2) or duration!=62500 or live&~24!=target:
            raise ValueError('trace identity or timing')
        if previous is not None and h>>16!=(previous+1)&65535:
            raise ValueError('trace sequence')
        previous=h>>16
        for j,edges in enumerate((rx,tx)):
            first,last=edges&65535,edges>>16
            guard=(h>>(12+j))&1
            if not (first==last==0 or 1<=first<=last<=62500) or ((h>>(10+j))&1)!=(last!=62500):
                raise ValueError('lock edges')
            if (not guard and not first<=2002<=last) or (guard and 2002 in (first,last)):
                raise ValueError('guard')
        lost=h&0xc00!=0xc00 or live&24!=24
        expected=3 if lost else 2 if max(rx,tx)>>16>=2002 else 1
        if status!=expected:
            raise ValueError('inconsistent lock result')
        if status in (2,3) and outcome in ('captured','late'):
            outcome={2:'late',3:'lost'}[status]
        if h>>14&3!=3 or (after&32) or (status==1 and after!=live):
            outcome='measurement_failed'
    if any(result['cleanup']):
        outcome='cleanup_failed'
    rx_delay,tx_delay=struct.unpack('<ii',pages[26])
    result.update(rx_delay=rx_delay,tx_delay=tx_delay,delay_verified=False)
    if rc==0 or count:
        result["rx_calibration"]=calibration(pages[5])
        if rx_delay!=result['rx_calibration']['target_0x006'] or tx_delay!=0x70:
            raise ValueError('delay register mismatch')
        result['delay_verified']=True
    if rc==0:
        masks,scan,initial,phase=struct.unpack('<4I',pages[5]+pages[6])
        tap,path=scan>>16,(scan>>8)&255
        if (stage!=8 or error or count!=36 or outcome!='captured' or initial!=31 or phase&255!=9 or
            scan&255!=1 or path>1 or tap>15 or not masks&(1<<(path*16+tap))):
            raise ValueError('unproven success')
    elif outcome=='captured':
        outcome='measurement_failed'
    result['snapshot']=b''.join(pages).hex()
    result['outcome']=outcome
    result["checks"]=decode_checks(pages[28:31])
    if not result["rc"]:validate_checks(result["checks"])
    return series(combine(result,pages[24],pages[25]),pages[:41])


def probe(port,quiet):
    pages=[]
    port.challenge=secrets.token_bytes(7)
    deadline=time.monotonic()+10
    port.note(f"session {SESSION:08x}")
    for seq in range(1,212):
        remaining(deadline)
        port.seq=seq
        event=exchange(port,command(port),deadline)
        port.note(f"confirmed {seq}")
        if seq>1:
            pages.append(event[15:])
            port.note(f'page {seq-2} {pages[-1].hex()}')
            if seq==2:check_header(pages[0])
    quiet(port)
    remaining(deadline)
    return summary(pages)


def summary(pages):
    if len(pages)!=210 or pages[206]!=b'USB28G\x01\x00':
        raise ValueError('missing USB28G extension')
    result=original_summary(pages[:206])
    first,raw,reads,ticks,before,hz=struct.unpack('<6I',b''.join(pages[207:]))
    ran=pages[25][0]
    done=bool(raw&0x800000)
    if hz!=333333343 or (not ran and (first or raw or reads or ticks)):
        raise ValueError('diagnostic clock or skipped probe')
    if ran and (not 1<=reads<=16384 or (not done and reads!=16384) or
                (reads==1 and first!=raw) or (reads>1 and first&0x800000) or
                ((raw==0xc6e2016c)!=(result['code'] in (0,2)))):
        raise ValueError('inconsistent diagnostic')
    d=dict(before_shutdown=hex(before),first=hex(first),raw=hex(raw),reads=reads,
           arm_ticks=ticks,arm_wait_us=round(ticks*1e6/hz,3),done=done)
    reason='skipped' if not ran else 'poll_timeout'
    if done:
        fault=raw>>12&15
        if raw>>24!=0xc6:
            reason='invalid_signature'
        else:
            reason={1:'engine_timeout',2:'vector_mismatch',3:'wipe_timeout',4:'invalid_state'}.get(fault,'unknown_fault')
            if not fault:
                reason='status_mismatch' if raw!=0xc6e2016c else ('idle_failed' if result['code'] else 'passed')
            d.update(vector=raw>>18&15,op=['encrypt','decrypt','bad_mic','invalid'][raw>>16&3],
                     fault=fault,passed_bit=bool(raw&0x400000),longest_cycles=raw&4095)
    if (result['outcome']=='measurement_failed' and result['stage']==7 and
            result['code']==1 and done and before==raw and raw>>24==0xc6 and
            len(result['trials'])==36 and all(t['status']==1 for t in result['trials'])):
        result['outcome']='session_failed'
    d['reason']=reason
    if result['outcome']=='captured' and before!=0xc6e2016c:
        raise ValueError('unconfirmed pre-shutdown BIST')
    result['snapshot']=b''.join(pages).hex()
    result['bist25']=d
    return result
