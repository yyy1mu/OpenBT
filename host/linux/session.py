import struct


def combine(result, report, guard):
    probe,code,submitted,attempts,verified=struct.unpack('<IBBBB',report)
    ran,pre,post,stopped,before,after,res1,res2=guard
    cancelled=result['rc'] in (-125,-140) or result['error'] in (-125,-140)
    if (ran!=int(pre==0 and not cancelled) or pre>63 or post>31 or stopped>1 or res1 or res2 or
        bool(pre&32)!=any(result['cleanup']) or (result['stage']==9 and not pre&2) or
        (pre&2 and not post&2)):
        raise ValueError('guard state')
    for flags,live in ((pre,before),(post,after)):
        if bool(flags&16)!=bool(live&32) or (live&7!=7 and not flags&8) or live>63:
            raise ValueError('TX or park evidence')
    if not ran:
        if report!=bytes.fromhex('000000007f000000'):
            raise ValueError('unexpected skipped session data')
        session='skipped'
    else:
        if code not in (0,1,2) or probe!=(0 if code else 25) or submitted or attempts or verified:
            raise ValueError('invalid USB28 BIST and idle report')
        session='failed' if code else 'passed'
    rf=result['outcome']
    result.update(rf=rf,session=session,probe=probe,code=code,submitted=submitted,attempts=attempts,
                  verified=verified,pre=pre,post=post,stopped=bool(stopped),live_before=before,live_after=after)
    if not stopped:
        result['outcome']='stop_unconfirmed'
    elif pre&31 or post:
        result['outcome']='safety_failed'
    elif rf=='captured' and session!='passed':
        result['outcome']='session_failed'
    return result
