import os
import re
import resource
import signal
import socket
import sys
import discover34
import keyboard35
import live
import one35


def verify_hold(raw):
    start = re.findall(rb'^(\d+)ms keyboard target=.*ID_INPUT_KEYBOARD=1$',raw,re.M)
    probes = re.findall(rb'^(\d+)ms probe serial=(\d+) psm=4097$',raw,re.M)
    replies = re.findall(rb'^(\d+)ms probe matched serial=(\d+)$',raw,re.M)
    if (len(start)!=1 or not probes or not replies or int(probes[-1][0])-int(start[0])<4000 or
            probes[-1][1]!=replies[-1][1] or int(replies[-1][0])<int(probes[-1][0]) or
            raw.count(b'ms HID verified input_pairs=0\n')!=1 or raw.count(b'ms USB35T fault=none ')!=1):
        raise ValueError('missing late USB35T echo proof')


def main():
    if socket.gethostname()!='omnicore-lab' or os.geteuid()==0 or sys.argv[1:]:
        raise SystemExit('unprivileged omnicore-lab, no arguments')
    os.umask(0o077)
    resource.setrlimit(resource.RLIMIT_CORE, (0,0))
    for sig in (signal.SIGTERM,signal.SIGINT,signal.SIGALRM):
        signal.signal(sig,live.cancel)
    signal.alarm(70)
    try:
        expected, identity = one35.preflight()
        if expected in ((1,10),(2,63),(2,64),(2,65),(2,66)) or identity[2] in (1753497,1756176,1756705,1757249,1757974):
            raise SystemExit('Previous USB instance; cold boot USB35T first')
        discover34.execute(expected,False,factory=lambda:keyboard35.Host(hold=5.0),
                           version='USB35T',required_identity=identity)
        verify_hold((live.ROOT/'trial').read_bytes())
    except Exception as exc:
        raise SystemExit('USB35T stopped '+discover34.failure_site(exc)) from None
    finally:
        signal.alarm(0)
    print('USB35T_WAIT_PASS input_pairs=0 ANALOG_TX_UNMEASURED')


if __name__=='__main__':
    main()
