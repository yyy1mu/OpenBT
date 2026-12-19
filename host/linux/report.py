from adapter import summary
from bootcheck import validate_checks
from window import captured,validate_series
import json,sys
from ticks import decode

def report(line):
    prefix='USB28_READBACK_COMPLETE '
    suffix=' ANALOG_TX_UNMEASURED'
    if not line.startswith(prefix) or not line.endswith(suffix):
        raise ValueError('USB28 readback envelope')
    r=json.loads(line[len(prefix):-len(suffix)])
    raw=bytes.fromhex(r['snapshot'])
    if summary([raw[i:i+8] for i in range(0,len(raw),8)])!=r:raise ValueError('snapshot mismatch')
    validate_series(r)
    if r["outcome"]=="captured":validate_checks(r["checks"])
    trials=[]
    for t in r['trials']:
        status=t['status']
        if type(status)!=int or not 1<=status<=9:
            raise ValueError('trial status')
        v=decode(t) if status<=3 else dict(source=t['source'],target=t['target'])
        trials.append(dict(v,status=status,trace_valid=status<=3))
    if r['outcome']=='captured' and (not captured(r['window']) or len(trials)!=36 or any(t['status']!=1 for t in trials) or
        not r['stopped'] or r['pre'] or r['post'] or r['rc'] or any(r['cleanup']) or
        r['session']!='passed' or r['rf']!='captured' or not r['delay_verified']):
        raise ValueError('conflicting success')
    return dict(r,trials=trials,analog_tx='unmeasured')

if __name__=='__main__':
    try:
        line,=sys.stdin.read().splitlines()
        result=report(line)
    except (ValueError,KeyError,TypeError):
        sys.exit('invalid USB28 readback')
    print(json.dumps(result,sort_keys=True))
    sys.exit(0 if result['outcome']=='captured' else 2)
