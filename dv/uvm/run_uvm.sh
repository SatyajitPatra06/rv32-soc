#!/usr/bin/env bash
# Run every UVM test; the random test runs with SEEDS different seeds.
set -u
B=${BIN:-build/uvm/obj/tb_uvm}; OUT=${OUT:-build/uvm}; fail=0; n=0
run() {
  local log=$OUT/$1_$2.log
  (cd $OUT && $B_ABS +UVM_TESTNAME=$1 +verilator+seed+$2 +verilator+coverage+file+$1_$2.dat) > $log 2>&1
  n=$((n+1))
  # The verdict needs a positive marker: a crash or a hang must not look like a pass.
  if grep -q "UVM TEST PASSED $1" $log && ! grep -qE '%Error|Assertion failed' $log; then
    echo "PASS $1 seed $2 $(grep -o 'checked .*' $log)"
  else echo "FAIL $1 seed $2"; grep -E 'UVM_(ERROR|FATAL) dv|%Error' $log | head -3; fail=$((fail+1)); fi
}
B_ABS=$(cd $(dirname $B) && pwd)/$(basename $B)
run timer_test 1; run uart_test 1
for s in $(seq 1 ${SEEDS:-5}); do run random_test $s; done
echo "uvm: $((n-fail)) of $n runs passed"
[[ $fail -eq 0 ]]
