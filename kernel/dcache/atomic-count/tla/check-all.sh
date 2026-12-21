#!/bin/bash
# Run every configuration, JOBS at a time (default 2), and write
# logs/summary.txt: ./check-all.sh [workers per run]
# ONLY=<glob> restricts the run, e.g. ONLY='no_*'.
cd "$(dirname "$0")"
mkdir -p logs
jobs=${JOBS:-2}
{ printf '%-28s %-10s %-10s %-14s %-11s %-12s %s\n' config expected result violated states time check
  ls ${ONLY:-*}.cfg | sed 's/\.cfg$//' | xargs -P "$jobs" -I{} ./check.sh {} "$@" | sort; } > logs/summary.txt
cat logs/summary.txt
