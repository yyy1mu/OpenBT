#!/usr/bin/env bash
set -euo pipefail
umask 077
ulimit -c 0
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/project/host"
cp -R "$root/firmware/app" "$root/firmware/sc02" "$work/project/"
cp -R "$root/tests/native/." "$work/project/"
cp "$root/host/linux/"*.py "$root/tests/linux/"*.[ch] "$root/tests/linux/"*.py "$work/project/host/"
cd "$work/project"
bash build25.sh
bash bridge.sh bridge2
bash trace27.sh trace03
(
    cd host
    /usr/bin/python3 -EB cross_trace27.py
    /usr/bin/python3 -EB -m unittest test_retry35 test_manual35 test_usb35 test_usb34 test_agent test_air test_cancel test_radio test_radio_secure test_secure test_start32 test_stop test_trace27 test_tx26 test_watch test_bond33 test_encrypted35 test_pending35 test_mac35
    /usr/bin/python3 -EB test.py
    /usr/bin/python3 -EB test_launch25.py
    /usr/bin/python3 -EB cross_stop.py
)
for suite in check33 dm133 encrypted35 wire33 rearm33 start32; do
    bash "$suite.sh"
done
bash watch.sh qrun1 {1..24} > "$work/watch.out"
bash cross-watch.sh
bash loop-run.sh loop35p
bash confirm-run.sh confirm35p
(cd host && /usr/bin/python3 -EB cross_ack28.py ../confirm35p)
gcc -std=c11 -Wall -Werror -Iapp snapshot_test.c app/obc_air_link.c app/obc_start_diag.c -o snapshot
./snapshot
