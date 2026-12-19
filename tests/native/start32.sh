set -euCo pipefail;umask 077;ulimit -c 0
export TMPDIR=$PWD
bin=$(mktemp "$PWD/probe.XXXXXXXX")
trap 'rm -f -- "$bin"' EXIT
src=(app/obc_{query,poll,ack_watch,air_lmp,air_acl,air_link,sc_start,event,crypto_command,config,tx,rx,frame}.c)
if [[ -f app/obc_start_diag.c ]];then src+=(app/obc_start_diag.c);fi
gcc -std=gnu11 -O2 -Wall -Wextra -Werror -fno-omit-frame-pointer -ffunction-sections -fdata-sections -Wl,--gc-sections -fsanitize=address,undefined -fno-sanitize-recover=all -no-pie -Iapp -Isc02/api -Iapp/driver -include sdk32.h $(<sc02/flags) probe32.c wire32.c "${src[@]}" sc02/src/*.c -o "$bin"
cd host
/usr/bin/python3 -EB cross_start32.py "$bin"
