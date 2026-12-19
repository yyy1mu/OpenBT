import sys,runpy
from test_stop import DeadlinePort,run,patch,CANCEL,frame
class QueryPort(DeadlinePort):
    def add(self,h):
        self.counter+=1
        self.events.append(frame(self.counter,h,int.from_bytes(self.challenge[:4],'little')))

sys.argv=['test_launch25.py','secure']
d=runpy.run_path('test_launch25.py')
packet=d['reply']
result=dict(outcome='captured',stopped=True,session='passed',rc=0,windows=[dict(task=4)])
for cut in range(1,len(packet)):
    p=QueryPort('ok')
    p.challenge=d['challenge']
    p.prefix,p.tail=packet[:cut],packet[cut:]
    with patch('radio.monotonic',lambda:p.now),patch('adapter.time.monotonic',lambda:p.now):
        try:run(p,result,p,agent=p)
        except TimeoutError:pass
        else:raise AssertionError
    log=' '.join(p.logs)
    assert p.writes[1:]==[CANCEL] and 'stopped=1 status=0 task=5' in log
    assert 'tx_atten_mdB start=10000,89750 stop=89750,89750' in log
    assert 'page_sample=1 tx_seen=1 id1_valid=1 attempt=1 outcome=1 signals=3f samples=172' in log
print('C_QUERY_TO_PYTHON_STOP_PASS splits',len(packet)-1)
