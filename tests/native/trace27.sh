set -euCo pipefail;ulimit -c 0;export TMPDIR=$PWD
flags=$(cat sc02/flags)
test ! -e "$1"
gcc -std=gnu11 -O2 -Wall -Wextra -Werror -ffunction-sections -fdata-sections -Wl,--gc-sections -fsanitize=address,undefined -fno-sanitize-recover=all -no-pie -Iapp -Isc02/api $flags -Iapp/driver trace27.c app/obc_{start_diag,ack_watch,air_lmp,frame,sc_start,event,crypto_command,config,tx,rx}.c sc02/src/*.c -o "$1"
python3 -EB -c 'import os,sys;sys.stdout.buffer.write(os.urandom(34*48))' | ./"$1"
