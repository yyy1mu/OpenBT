import argparse
import fcntl
import os
from pathlib import Path
import signal
import socket
import sys

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))
import live
import pair


def execute(expected):
    fd = os.open(ROOT, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if os.path.lexists(ROOT / 'trial'):
            raise FileExistsError('readback already attempted')
        with (ROOT / 'cancel.trial').open('x', encoding='ascii') as journal:
            def note(line):
                journal.write(line + '\n')
                journal.flush()
                os.fsync(journal.fileno())
            note('USB28 %d/%d' % expected)
            before = live.idle(expected)
            try:
                pair._claim(pair.load(), expected, note, startup_cancel=True)
            finally:
                if live.idle(expected) != before:
                    raise ValueError('USB changed during cancellation')
            status = 'USB28_CANCEL_SENT_UNCONFIRMED'
            note(status)
            return status
    finally:
        os.close(fd)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument('--usb28-startup-cancel', action='store_true', required=True)
    parser.add_argument('bus', type=int, choices=range(1, 256), metavar='BUS')
    parser.add_argument('address', type=int, choices=range(1, 128), metavar='ADDR')
    args = parser.parse_args()
    if socket.gethostname() != 'omnicore-lab' or os.geteuid() == 0:
        raise SystemExit('requires unprivileged omnicore-lab user')
    os.umask(0o077)
    signal.signal(signal.SIGTERM, live.cancel)
    signal.signal(signal.SIGALRM, live.cancel)
    signal.alarm(16)
    print(execute((args.bus, args.address)))
    signal.alarm(0)
    sys.exit(2)
