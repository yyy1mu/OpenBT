set -euCo pipefail;umask 077;ulimit -c 0
export TMPDIR=$PWD
bin=$(mktemp "$PWD/test33.XXXXXXXX")
trap 'rm -f -- "$bin"' EXIT
gcc -std=gnu11 -Wall -Wextra -Werror -O1 -ffunction-sections -fdata-sections -Wl,--gc-sections -fsanitize=address,undefined -fno-sanitize-recover=all -no-pie -Iapp -Isc02/api -Iapp/driver $(<sc02/flags) dm133.c app/obc_{start_diag,air_lmp,sc_start,rx,tx}.c sc02/src/*.c -o "$bin"
"$bin"
