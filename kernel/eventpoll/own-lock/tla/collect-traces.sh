#!/bin/bash
# Write the compact trace of every violation in logs/ to traces/<config>.txt
cd "$(dirname "$0")"
mkdir -p traces
rm -f traces/*.txt
for log in logs/*.log; do
	cfg=$(basename "$log" .log)
	grep -q 'is violated\|Temporal properties were violated\|Deadlock reached' "$log" || continue
	{ sed -n 's/^Error: \(.*\)/\1/p' "$log" | head -2; ./extract-trace.sh "$log"; } > "traces/$cfg.txt"
done
ls traces | wc -l
