#!/bin/sh
# summary.sh <log_dir> - pass/fail table for a regression
LOGDIR=${1:-.}
pass=0; fail=0
echo "------------------------------------------------------------"
printf "%-40s %s\n" "test_seed" "result"
echo "------------------------------------------------------------"
for f in "$LOGDIR"/*_s*.log; do
  [ -f "$f" ] || continue
  name=$(basename "$f" .log)
  if grep -q "TEST PASSED" "$f"; then
    printf "%-40s PASS\n" "$name"; pass=$((pass+1))
  else
    printf "%-40s FAIL\n" "$name"; fail=$((fail+1))
  fi
done
echo "------------------------------------------------------------"
echo "PASSED: $pass   FAILED: $fail"
