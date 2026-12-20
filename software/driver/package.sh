#!/usr/bin/env bash
set -eu
bit=${1:-}
if [[ ! -f $bit || ${bit##*/} != odin.bit ]]; then
    printf 'Pass BIT=build/kv260/bit_TIMESTAMP/odin.bit\n' >&2
    exit 1
fi
map=${bit%/*}/address.rpt
grep -Eiq '^/ps/Data .* 0x0*a0000000 0x0*10000$' "$map" || { printf 'Unexpected AXI mapping\n' >&2; exit 1; }
# Use a fixed relative filename inside the BIF, independent of the run path.
cp -- "$bit" build/linux/odin.bit
cd build/linux
printf 'all:\n{\n  [destination_device=pl] odin.bit\n}\n' >odin.bif
bootgen -arch zynqmp -image odin.bif -process_bitstream bin -w on
test -s odin.bit.bin
mv odin.bit.bin odin/
printf '{"shell_type":"XRT_FLAT","num_slots":1}\n' >odin/shell.json
