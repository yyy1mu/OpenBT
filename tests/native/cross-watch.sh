set -euCo pipefail;umask 077;ulimit -c 0
export TMPDIR="$PWD"
test ! -e host/watch-peer
flags=$(<sc02/flags)
src=(app/obc_{start_diag,query,poll,air_lmp,air_acl,air_link,sc_start,event,crypto_command,config,tx,rx,frame,ack_watch}.c)
gcc -std=gnu11 -O2 -Wall -Wextra -Werror -fno-omit-frame-pointer -ffunction-sections -fdata-sections -Wl,--gc-sections -fsanitize=address,undefined -fno-sanitize-recover=all -no-pie -Iapp -Isc02/api -Iapp/driver -include host/sdk_errno.h $flags watch_test.c host/watch_peer.c "${src[@]}" sc02/src/*.c -o host/watch-peer
cd host
/usr/bin/python3 -EB cross_watch.py
