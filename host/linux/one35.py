import os
import resource
import signal
import socket
import sys

import discover34
import keyboard35
import live
from manual35 import TerminalHost


def new_instance(root, device, inode):
    return (not os.path.lexists(root/'trial') and device not in ((2,61),(2,62))
            and inode not in (1748719,1752772))


def locate():
    d = live.bridge()
    if live.text(d/'product') != 'OmniCore SDR':
        raise ValueError('unexpected product')
    device = tuple(int(live.text(d/n)) for n in ('busnum','devnum'))
    return device, d.name, d.stat().st_ino


def preflight():
    expected, port, inode = locate()
    if not new_instance(live.ROOT, expected, inode):
        raise SystemExit('Already used USB instance or run directory. USB untouched.')
    identity = live.idle(expected)
    if identity[::2] != (port,inode):
        raise SystemExit('USB instance changed. USB untouched.')
    return expected, identity


def main():
    if (socket.gethostname()!='omnicore-lab' or os.geteuid()==0 or sys.argv[1:] or
            not keyboard35.local_tty(0) or not os.isatty(1) or os.ttyname(0)!=os.ttyname(1)):
        raise SystemExit('use the local foreground terminal on omnicore-lab')
    if os.path.lexists(live.ROOT/'trial'):
        raise SystemExit('Already recorded. Keep trial; request a new run directory. USB untouched.')
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    os.umask(0o077)
    for sig in (signal.SIGTERM,signal.SIGINT,signal.SIGALRM):
        signal.signal(sig,live.cancel)
    signal.alarm(70)
    try:
        try:
            expected, identity = preflight()
        except FileNotFoundError:
            raise SystemExit('USB enumeration incomplete or system tool missing. USB untouched.') from None
        except PermissionError:
            raise SystemExit('USB access unavailable. Check permissions on the current node.') from None
        except ValueError:
            raise SystemExit('Expected one verified OmniCore SDR and an idle hci0. USB untouched.') from None
        print(f'OmniCore SDR port={identity[0]} node={identity[1]}',flush=True)
        print('Connecting. Keep focus here. Wait for HID ready, then type yes + Enter immediately.',flush=True)
        discover34.execute(expected,False,factory=TerminalHost,version='USB35R',required_identity=identity)
    except Exception as exc:
        raise SystemExit('USB35R stopped '+discover34.failure_site(exc)) from None
    finally:
        signal.alarm(0)
    print('USB35R_HID_PASS input_pairs=1 ANALOG_TX_UNMEASURED')


if __name__=='__main__':
    main()
