import argparse
import fcntl
import os
from pathlib import Path
import re
import signal
import socket
import stat
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
SYS = Path('/sys/bus/usb/devices')
USB = Path('/dev/bus/usb')
sys.path.insert(0, str(ROOT))
import pair


def device_id(node):
    info = node.lstat()
    if not stat.S_ISCHR(info.st_mode) or not os.access(node, os.R_OK | os.W_OK):
        raise PermissionError('USB node unavailable')
    return f'{os.major(info.st_rdev)}:{os.minor(info.st_rdev)}'


def text(path):
    return path.read_text(encoding='ascii').strip()


def bridge():
    candidates = [p for p in SYS.iterdir() if ':' not in p.name and
                  text(p/'idVendor')=='1a86' and text(p/'idProduct')=='5537']
    if len(candidates)!=1:
        raise ValueError('expected one bridge')
    return candidates[0]


def identify(expected):
    d=bridge()
    actual=int(text(d/'busnum')),int(text(d/'devnum'))
    if actual!=expected or text(d/'product')!='OmniCore SDR' or text(d/'bConfigurationValue')!='1':
        raise ValueError('unexpected board')
    interface=d/(d.name+':1.0')
    if text(interface/'bInterfaceClass').lower()!='ff' or os.path.lexists(interface/'driver'):
        raise ValueError('interface bound or wrong class')
    for ep in ('02','82'):
        endpoint=interface/('ep_'+ep)
        if text(endpoint/'bEndpointAddress')!=ep or text(endpoint/'bmAttributes')!='02':
            raise ValueError('unexpected EP2 descriptor')
    node=USB/('%03d/%03d'%actual)
    if device_id(node)!=text(d/'dev'):
        raise ValueError('USB node changed')
    return d.name,node,d.stat().st_ino


def check(*args, code=0):
    result=subprocess.run(args,stdin=subprocess.DEVNULL,capture_output=True,text=True,timeout=2)
    if result.returncode!=code or result.stderr:
        raise OSError('preflight failed: '+args[0])
    return result.stdout.strip()


def idle(expected):
    identity=identify(expected)
    if check('/usr/bin/fuser',str(identity[1]),code=1):
        raise OSError('USB in use')
    host=check('/usr/bin/hciconfig','hci0')
    if not (host.startswith('hci0:') and re.findall(r'BD Address: (\S+)',host)==['02:00:00:00:00:11']
            and re.search(r'^\s*UP RUNNING\b',host,re.M)):
        raise ValueError('unexpected hci0')
    if check('/usr/bin/hcitool','-i','hci0','con')!='Connections:':
        raise ValueError('hci0 not idle')
    if identify(expected)!=identity:
        raise ValueError('bridge re-enumerated')
    return identity


def execute(expected):
    fd=os.open(ROOT,os.O_RDONLY|os.O_DIRECTORY)
    try:
        fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB)
        record=ROOT/'trial'
        if os.path.lexists(record):
            raise FileExistsError('review previous trial before another boot')
        before=idle(expected)
        try:
            result=pair.transact(pair.load(),expected,record)
        finally:
            if idle(expected)!=before:
                raise ValueError('USB changed during probe')
        lines=iter(record.read_bytes().decode('ascii').split('\n'))
        def require(value):
            if next(lines,None)!=value:
                raise ValueError('unexpected USB28 journal entry')
        require('USB28 %d/%d'%expected)
        require(f'session {pair.adapter.SESSION:08x}')
        pages=[]
        for seq in range(1,212):
            require(f'submit {seq}')
            for _ in range(3):
                line=next(lines,None)
                if line!=f'submit {seq}':break
            if line!=f'confirmed {seq}':
                raise ValueError('USB28 confirmation missing')
            if seq>1:
                match=re.fullmatch(rf'page {seq-2} ([0-9a-f]{{16}})',next(lines,''))
                if not match:raise ValueError('USB28 page missing')
                pages.append(bytes.fromhex(match[1]))
        require('complete')
        if list(lines)!=[''] or pair.adapter.summary(pages)!=result:
            raise ValueError('USB28 inconsistent evidence')
        return result
    finally:
        os.close(fd)


def cancel(*args):
    raise InterruptedError('probe cancelled')


if __name__=='__main__':
    parser=argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument('--usb28-coldboot',action='store_true',required=True)
    parser.add_argument('bus',type=int,choices=range(1,256),metavar='BUS')
    parser.add_argument('address',type=int,choices=range(1,128),metavar='ADDR')
    args=parser.parse_args()
    if socket.gethostname()!='omnicore-lab' or os.geteuid()==0:
        raise SystemExit('requires unprivileged omnicore-lab user')
    os.umask(0o077)
    signal.signal(signal.SIGTERM,cancel)
    signal.signal(signal.SIGALRM,cancel)
    signal.alarm(22)
    import json
    result=execute((args.bus,args.address))
    signal.alarm(0)
    print('USB28_READBACK_COMPLETE',json.dumps(result,sort_keys=True),'ANALOG_TX_UNMEASURED')
    sys.exit(0 if result['outcome']=='captured' else 2)
