#!/usr/bin/env bash
# Build and run the official riscv-tests (rv32ui + rv32mi, physical env).
set -u
T=${RISCV_TESTS:-third_party/riscv-tests}
CROSS=${CROSS:-riscv64-elf-}
OUT=build/isa
mkdir -p $OUT build/cov
# Not applicable to this core, with the reason:
#   breakpoint         needs the optional Sdtrig debug triggers
#   ma_data            expects misaligned accesses to work; this core traps on them
#   pmpaddr            needs physical memory protection
SKIP=" breakpoint ma_data pmpaddr "
pass=0; fail=0; skip=0
for f in $T/isa/rv32ui/*.S $T/isa/rv32mi/*.S; do
  n=$(basename $f .S)
  g=$(basename $(dirname $f))
  if [[ "$SKIP" == *" $n "* ]]; then skip=$((skip+1)); continue; fi
  if ! ${CROSS}gcc -march=rv32i_zicsr_zifencei -mabi=ilp32 -static -mcmodel=medany \
      -fvisibility=hidden -nostdlib -nostartfiles -I$T/env/p -I$T/isa/macros/scalar \
      -T$T/env/p/link.ld $f -o $OUT/$g-$n.elf 2> $OUT/$g-$n.log; then
    echo "BUILD-FAIL $g-$n"; tail -3 $OUT/$g-$n.log; fail=$((fail+1)); continue
  fi
  ${CROSS}objcopy -O binary $OUT/$g-$n.elf $OUT/$g-$n.bin
  th=$(${CROSS}nm $OUT/$g-$n.elf | awk '$3=="tohost"{print $1}')
  if COV_FILE=build/cov/isa_$g-$n.dat ./build/core/tb_core elf-bin $OUT/$g-$n.bin $th > $OUT/$g-$n.out; then
    pass=$((pass+1))
  else
    fail=$((fail+1)); cat $OUT/$g-$n.out
  fi
done
echo "riscv-tests: $pass passed, $fail failed, $skip skipped (not applicable)"
[[ $fail -eq 0 ]]
