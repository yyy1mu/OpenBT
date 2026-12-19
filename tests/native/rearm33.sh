set -euCo pipefail;umask 077;ulimit -c 0
export TMPDIR=$PWD
bin=$(mktemp "$PWD/probe.XXXXXXXX")
trap 'rm -f -- "$bin"' EXIT
gcc -std=gnu11 -O2 -Wall -Wextra -Werror -ffunction-sections -fdata-sections -Wl,--gc-sections -fsanitize=address,undefined -fno-sanitize-recover=all -no-pie -Iapp -Isc02/api -Iapp/driver -include sdk32.h $(<sc02/flags) rearm33.c app/obc_{crypto_command,config,tx,start_diag}.c -o "$bin"
for i in {0..17};do "$bin" "$i";done
