#!/bin/bash
# Full validation sweep for the wal-replay-recovery task.
# Run from anywhere once Docker access is working.

set -uo pipefail

export PATH="$HOME/.local/bin:$PATH"
REPO="$HOME/tbench/terminal-bench"
TASK="tasks/wal-replay-recovery"
cd "$REPO" || exit 1

echo "=================================================="
echo " 1. static checks"
echo "=================================================="
pass=0; fail=0
for check in checks/check-*.sh; do
  if out=$(bash "$check" "$TASK" 2>&1); then
    pass=$((pass+1))
  else
    fail=$((fail+1)); echo "FAIL $(basename "$check")"; echo "$out" | tail -5
  fi
done
echo "static checks: $pass passed, $fail failed"

echo
echo "=================================================="
echo " 2. oracle run  (must score 1.0)"
echo "=================================================="
harbor run -p "$TASK" -a oracle --job-name oracle-validation

echo
echo "=================================================="
echo " 3. nop run  (must score 0.0)"
echo "=================================================="
harbor run -p "$TASK" -a nop --job-name nop-validation

echo
echo "Job results are under $REPO/jobs/"
