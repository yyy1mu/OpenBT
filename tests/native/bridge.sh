set -euCo pipefail;ulimit -c 0;export TMPDIR=$PWD
flags=$(cat sc02/flags)
gcc -std=gnu11 -O2 -Wall -Wextra -Werror -ffunction-sections -fdata-sections -Wl,--gc-sections -fsanitize=address,undefined -fno-sanitize-recover=all -no-pie -Iapp -Isc02/api $flags -Iapp/driver host/bridge.c app/obc_{start_diag,ack_watch,air_cmd,air_acl,query,air_lmp,frame,sc_start,event,crypto_command,config,tx,rx}.c sc02/src/*.c -o "host/$1"
