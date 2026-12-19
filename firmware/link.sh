set -euCo pipefail;umask 077
cd "$(dirname "$0")"
: "${XILINX_ROOT:?Set XILINX_ROOT to the directory containing SDK/2018.3}"
: "${SDK_IMAGE:?Set SDK_IMAGE to a local Linux image containing Bash and coreutils}"
[[ $1 =~ ^arm[0-9]+$ ]];bsp=$(realpath "$2/ps7_cortexa9_0");test -f "$bsp/lib/libxil.a"
mkdir "$1"
sha256sum sc02/{src/*.c,api/*.h,api/*/*.h,flags} app/*.[ch] app/{Xilinx.spec,lscript.ld} app/driver/*.[ch] app/driver/platform_xilinx/*.[ch] link.sh "$bsp/lib/libxil.a" "$bsp"/include/*.h > "$1/inputs.sha256"
docker run --pull=never --rm --init --network none --user "$(id -u):$(id -g)" -v "$XILINX_ROOT:/opt/Xilinx:ro" -v "$bsp:/bsp:ro" -v "$PWD/sc02:/sc:ro" -v "$PWD/app:/src:ro" -v "$PWD/$1:/work" -w /work -e HOME=/work -e TMPDIR=/tmp --entrypoint /bin/bash "$SDK_IMAGE" -c 'set -eu;export PATH=/opt/Xilinx/SDK/2018.3/gnu/aarch32/lin/gcc-arm-none-eabi/bin:$PATH
flags="-mcpu=cortex-a9 -mfpu=vfpv3 -mfloat-abi=hard"
scflags=$(cat /sc/flags)
arm-none-eabi-gcc $flags $scflags -I/sc/api -MMD -ffunction-sections -fdata-sections -fstack-usage -ffreestanding -std=gnu11 -O2 -Wall -Wextra -Werror -c /sc/src/*.c
arm-none-eabi-ld -r --gc-sections -ubr_delivery_open -ubr_delivery_page -ubr_delivery_io -ubr_delivery_start_seeded -ubr_delivery_auth -ubr_delivery_service -ubr_delivery_receive -ubr_delivery_cancel -ubr_post_open -ubr_post_collect -ubr_post_finish -ubr_ram_open -ubr_ram_read -ubr_ram_close -ubr_attempt_display -ubr_ssp_lmp_decide *.o -o sc.rel
arm-none-eabi-nm -u sc.rel >sc.undefined
arm-none-eabi-size sc.rel >sc.size
arm-none-eabi-gcc $flags $scflags -I/sc/api -MMD -ffunction-sections -fdata-sections -fstack-usage -std=gnu11 -O2 -Wall -Werror -DOMNICORE_BR_FIXED_CLOCK -I/src -I/src/driver -I/src/driver/platform_xilinx -isystem /bsp/include -c /src/main.c /src/obc_*.c /src/driver/platform_xilinx/{platform,adc_core}.c /src/driver/{ad9361_api,ad9361_conv,ad9361,util}.c
arm-none-eabi-gcc $flags -specs=/src/Xilinx.spec -Wl,--gc-sections,--build-id=none,--defsym=_STACK_SIZE=0x10000,--defsym=_HEAP_SIZE=0x40000,-T,/src/lscript.ld,-Map,obc.map -L/bsp/lib *.o -Wl,--start-group,-lxil,-lc,-lgcc,--end-group -o obc.elf
arm-none-eabi-gcc $flags -ubr_delivery_open -ubr_delivery_page -ubr_delivery_io -ubr_delivery_start_seeded -ubr_delivery_auth -ubr_delivery_service -ubr_delivery_receive -ubr_delivery_cancel -ubr_post_open -ubr_post_collect -ubr_post_finish -ubr_ram_open -ubr_ram_read -ubr_ram_close -ubr_attempt_display -ubr_ssp_lmp_decide -specs=/src/Xilinx.spec -Wl,--gc-sections,--build-id=none,--defsym=_STACK_SIZE=0x10000,--defsym=_HEAP_SIZE=0x40000,-T,/src/lscript.ld,-Map,retained.map -L/bsp/lib *.o -Wl,--start-group,-lxil,-lc,-lgcc,--end-group -o retained.elf
arm-none-eabi-nm -S retained.elf >retained.symbols
arm-none-eabi-nm -u retained.elf >retained.undefined
test ! -s retained.undefined
for name in br_delivery_start_seeded br_post_finish br_p256_shared br_p256_public br_sc_h3 br_sc_h4 br_sc_h5 obc_start_accept;do grep -q " T $name$" retained.symbols;done
if grep -E "p256_generate_random|br_crypt_queue|mbedtls_aes_" retained.symbols;then exit 1;fi
arm-none-eabi-size retained.elf obc.elf >comparison.txt
arm-none-eabi-readelf -hl obc.elf >headers.txt;arm-none-eabi-nm -S obc.elf >symbols.txt;arm-none-eabi-objdump -d obc.elf >disassembly.txt;arm-none-eabi-size obc.elf' >"$1/build.log" 2>&1 || { tail -18 "$1/build.log";exit 1; }
sha256sum --quiet -c "$1/inputs.sha256"
awk '/Entry point|LOAD/' "$1/headers.txt"
awk '/ (_vector_table|main|obc_boot|obc_measure|obc_run_diag|_heap|_heap_end|_stack|_stack_end|obc_probe_start|ad9361_init|obc_service)$/' "$1/symbols.txt"
sort -k2nr "$1"/*.su | sed -n '1,5p'
