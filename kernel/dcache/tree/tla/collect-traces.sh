#!/bin/bash
# Write the compact trace of every violation in logs/ to traces/<config>.txt
cd "$(dirname "$0")"
mkdir -p traces
for old in traces/*.txt; do [ -f "$old" ] && rm -f "$old"; done
for log in logs/*.log; do
	cfg=$(basename "$log" .log)
	grep -q 'is violated\|Temporal properties were violated\|Deadlock reached' "$log" || continue
	./show-trace.py "$log" > "traces/$cfg.txt"
done
ls traces | wc -l
