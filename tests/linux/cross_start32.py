import os, struct, subprocess, sys
from adapter import frame
from test_start32 import StartPort, ROUTE
from test_watch import STARTUP, CANCEL
from unittest.mock import patch
import radio

def trial(p):
    with patch('adapter.secrets.token_bytes',side_effect=lambda n:bytes([91])*n):
        try: radio.run(p,STARTUP,None,confirm=p.confirm,ack_watch=True,start_diag=True,bond=True,external='02:00:00:00:00:22')
        except RuntimeError as exc: assert str(exc)=='air trial failed'
        else: raise AssertionError('unexpected air success')
    assert CANCEL not in p.writes
    return ' '.join(p.logs)

class TerminalPort(StartPort):
    def end(self,rc):
        self.events.append(frame(212,self.terminal))
    def transfer(self,ep,buf,t):
        if not self.writes:
            assert bytes(buf)==frame(212,bytes.fromhex('011afc3e')+self.challenge+b'\4'+bytes([91])*48+bytes.fromhex('220000000002'))
            self.writes.append(bytes(buf));self.end(3);return len(buf)
        if bytes(buf)==frame(213,bytes.fromhex('0118fc08')+ROUTE):
            assert ep==2 and not self.events and 'stop=89750,89750' in ' '.join(self.logs)
            self.writes.append(bytes(buf));self.events.extend(self.response);return len(buf)
        return super().transfer(ep,buf,t)

for case in range(15):
    h = subprocess.run([sys.argv[1],str(case)], input=os.urandom(48), stdout=subprocess.PIPE, check=True,timeout=6).stdout
    if 5 <= case <= 10:
        assert not h
        print('PASS rejected',case)
        continue
    terminal, ack, h=h[:61],h[61:-61],h[-61:]
    assert terminal[7:14]==TerminalPort.challenge
    assert len(ack)==(7 if case else 59)
    assert len(h)==61 and h[:15]==bytes.fromhex('040e3a0119fc00')+ROUTE
    stage, rc, fault, *values=struct.unpack_from('<BiI8I5B',h,15)
    index=case if case<5 else case-6
    assert (stage, rc, fault)==((24,17,19,20,21,19,18,22,23)[index],(0,-116,-116,-116,-116,-116,-133,-5,-5)[index],0x80830160 if case else 0)
    ticks, polls, status=values[:4],values[4:8],values[8:]
    assert polls==[[2,1,1,2],[1,0,0,0],[2,16384,0,0],[2,1,16384,0],[2,1,1,65536],[2,16384,0,0],[2,0,0,0],[2,1,1,2],[2,1,1,2]][index],polls
    assert status==[[6,6,4,6,67],[4,0,0,0,0],[6,5,0,0,0],[6,6,4,1,0],[6,6,4,6,48],[6,6,0,0,0],[6,0,0,0,0],[6,6,4,6,67],[6,6,4,6,67]][index],status
    assert all(bool(t)==bool(p) for t,p in zip(ticks,polls))
    if case==1: assert ticks[0]>=666666
    p=TerminalPort('watch');p.terminal=terminal;p.response=(frame(213,ack),);p.start=(frame(214,h),)
    log=trial(p)
    label=('queued','snapshot','handoff','query','mode','handoff','config','verify','enqueue')[index]
    assert 'sc_start stage='+label+' ' in log and 'error='+str(rc) in log,log
    print('PASS',label,'polls',polls,'last',status,'ticks',ticks)
