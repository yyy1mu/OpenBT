import struct


def captured(w):
    return (w['state']=='captured' and w['stopped'] is True and
            all(type(w[k]) is int for k in ('task','status','slot','locks')) and
            0<w['task']<=0xffffffff and w['status']==0 and 0<=w['slot']<6 and w['locks']==14)


def attach(r, page):
    task,status,slot,locks,stopped=struct.unpack('<IBBBB',page)
    if status not in (0,1,2,3,4,5,6,7,9,10,11,12,32,33) or slot not in (0,1,2,3,4,5,7,255) or locks>31 or stopped>1:
        raise ValueError('window fields')
    state='not_run' if page==bytes(8) else 'failed' if status else 'captured'
    w=dict(task=task,status=status,slot=slot,locks=locks,stopped=bool(stopped),state=state)
    if state=='captured':
        if not captured(dict(w,stopped=True)):
            raise ValueError('inconsistent window')
        if not stopped:w['state']='stop_unconfirmed'
    if not r['rc'] and not captured(w):
        raise ValueError('missing window evidence')
    if state!='not_run' and (len(r['trials'])!=36 or any(t['status']!=1 for t in r['trials'])):
        raise ValueError('window without successful lock trials')
    if not stopped and state!='not_run' and status!=1:
        r['outcome']='stop_unconfirmed'
    r['window']=w
    return r


def series(r,pages):
    count,mask=struct.unpack('<II',pages[32])
    if count>4 or mask>63 or any(any(p) for p in pages[33+2*count:]):
        raise ValueError('series limits')
    last=pages[31+2*count:33+2*count] if count else [bytes(8)]*2
    if last!=[pages[27],pages[31]]:
        raise ValueError('series summary mismatch')
    windows=[]
    seen=0
    for i in range(count):
        summary,detail=pages[33+2*i:35+2*i]
        attach(r,summary)
        w=r['window']
        word,samples=struct.unpack('<II',detail)
        slot=w['slot']
        channel=word>>13&127
        dwell=word&1023
        w.update(observation=word,samples=samples,channel=channel,dwell=dwell,changes=word>>24&127)
        if w['state']=='not_run' or (i+1<count and not captured(w)):
            raise ValueError('unexpected task sequence')
        if w['status']==0:
            if (not 1<=samples<=8192 or word&0x80101c00!=0x80001c00 or word>>21&7!=slot or
                    channel>78 or abs(channel-6-13*slot)>7 or dwell<615):
                raise ValueError('unconfirmed observation')
            if i and w['task']!=windows[-1]['task']%0xffffffff+1:
                if not r['rc'] or i+1!=count or mask!=seen:
                    raise ValueError('task discontinuity')
                if r['outcome']=='measurement_failed':r['outcome']='task_discontinuity'
                w['state']='task_discontinuity'
        if captured(w):seen|=1<<slot
        windows.append(w)
    if not count:attach(r,pages[27])
    if mask!=seen and (not r['rc'] or not count or not captured(windows[-1]) or
                       mask!=sum({1<<w['slot'] for w in windows[:-1]})):
        raise ValueError('inconsistent accepted mask')
    if not r['rc'] and (count!=4 or mask.bit_count()<2):
        raise ValueError('insufficient coverage')
    if r['rc'] in (-125,-140) and r['outcome'] in ('measurement_failed','startup_failed'):r['outcome']='cancelled'
    if r['rc']==-11 and r['outcome']=='measurement_failed' and count==4 and mask==seen and mask.bit_count()==1 and all(map(captured,windows)):
        r['outcome']='coverage_insufficient'
    r.update(windows=windows,attempted=count,mask=mask,series_raw=b''.join(pages[27:28]+pages[31:]).hex())
    return r


def validate_series(r):
    raw=bytes.fromhex(r['series_raw'])
    if len(raw)!=88:raise ValueError('series size')
    pages=[bytes(8)]*31+[raw[i:i+8] for i in range(8,88,8)]
    pages[27]=raw[:8]
    check=series(dict(r),pages)
    if any(check[k]!=r[k] for k in ('window','windows','attempted','mask','outcome')):
        raise ValueError('series report mismatch')
