#!/bin/bash
# Run every configuration, JOBS at a time (default 2), and write
# logs/summary.txt: ./check-all.sh [workers per run]
cd "$(dirname "$0")"
mkdir -p logs
jobs=${JOBS:-2}
{ printf '%-26s %-10s %-10s %-18s %-10s %-8s %s\n' config expected result violated states time check
  ls *.cfg | sed 's/\.cfg$//' | xargs -P "$jobs" -I{} ./check.sh {} "$@" | sort; } > logs/summary.txt
cat logs/summary.txt
