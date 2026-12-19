set -euCo pipefail;umask 077;ulimit -c 0
[[ $1 =~ ^(red|run|qred|qrun)[0-9]+$ ]];out=$1;shift;mkdir "$out";export TMPDIR=$PWD/$out
sha256sum watch.sh watch_test.c query_watch.c samples.h app/*.[ch] sc02/{src/*.c,api/*.h,api/*/*.h,flags} >"$out/inputs.sha256"
cp watch_test.c query_watch.c watch.sh "$out/"
flags=$(cat sc02/flags)
src=(app/obc_{start_diag,query,poll,air_lmp,air_acl,air_link,sc_start,event,crypto_command,config,tx,rx,frame}.c)
if [[ -f app/obc_ack_watch.c ]];then src+=(app/obc_ack_watch.c);fi
gcc -std=gnu11 -O2 -Wall -Wextra -Werror -fno-omit-frame-pointer -ffunction-sections -fdata-sections -Wl,--gc-sections -fsanitize=address,undefined -fno-sanitize-recover=all -no-pie -Iapp -Isc02/api -Iapp/driver $flags watch_test.c query_watch.c "${src[@]}" sc02/src/*.c -o "$out/check"
for i in "$@";do
    if [[ $out == q* ]];then
        "$out/check" --wire "$i" </dev/urandom
    else
        "$out/check" "$i"
    fi
done
sha256sum --quiet --strict -c "$out/inputs.sha256"
