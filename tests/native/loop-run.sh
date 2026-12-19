set -euCo pipefail;ulimit -c 0;export TMPDIR=$PWD
gcc -ffunction-sections -fdata-sections -Wl,--gc-sections -Iapp -Isc02/api $(cat sc02/flags) sc02/src/*.c -Wall -Wextra -Werror -O2 -fsanitize=undefined -fno-sanitize-recover=all loop.c app/obc_{start_diag,air_lmp,sc_start,rx,tx}.c -o "$1"
for i in {0..9};do ./"$1" "$i";echo PASS "$i";done
