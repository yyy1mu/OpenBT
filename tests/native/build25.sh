set -euCo pipefail;umask 077;ulimit -c 0;export TMPDIR="$PWD"
a=app
test ! -e peer25.so
gcc -Isc02/api $(cat sc02/flags) -Wl,-z,defs -Wl,--version-script=exports.map -ffunction-sections -fdata-sections -Wl,--gc-sections sc02/src/*.c -Wall -Wextra -Werror -std=gnu11 -O2 -shared -fPIC -I"$a" -I"$a/driver" peer25.c "$a"/obc_{start_diag,frame,query,probe,config,crypto_command,event,rx,tx,session_test}.c -o peer25.so
