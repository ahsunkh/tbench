#!/bin/bash
# Produce the graded GPT-4 failure run.
#
# Usage: ./run_gpt4.sh [model] [attempts]
#   model    LiteLLM model id, default openai/gpt-4o
#   attempts trials to run, default 3 (multiple attempts evidence a
#            systematic failure rather than a one-off)

set -uo pipefail

export PATH="$HOME/.local/bin:$PATH"
# shellcheck disable=SC1090
source "$HOME/tbench/.env"

MODEL="${1:-openai/gpt-4o}"
ATTEMPTS="${2:-3}"
REPO="$HOME/tbench/terminal-bench"
cd "$REPO" || exit 1

JOB="gpt4-failure-$(echo "$MODEL" | tr '/' '-')"

echo "model:    $MODEL"
echo "agent:    terminus-2"
echo "attempts: $ATTEMPTS"
echo

harbor run \
  -p tasks/wal-replay-recovery \
  -a terminus-2 \
  -m "$MODEL" \
  -k "$ATTEMPTS" \
  --job-name "$JOB"

echo
echo "Trajectories under $REPO/jobs/$JOB/"
echo "Next: harbor analyze $REPO/jobs/$JOB"
