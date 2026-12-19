set -euCo pipefail;ulimit -c 0;export TMPDIR=$PWD
test ! -e "$1"
gcc -ffunction-sections -fdata-sections -Wl,--gc-sections -Iapp -Isc02/api -Iapp/driver $(cat sc02/flags) sc02/src/*.c -Wall -Wextra -Werror -O2 -fsanitize=undefined -fno-sanitize-recover=all confirm.c app/obc_{start_diag,ack_watch,air_lmp,air_acl,air_link,sc_start,event,crypto_command,config,tx,rx}.c -o "$1"
for i in {0..31};do ./"$1" "$i";echo PASS "$i";done
