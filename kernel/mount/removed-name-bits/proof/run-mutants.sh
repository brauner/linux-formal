#!/bin/bash
# run-mutants.sh [parallel]: the proof generated for each broken mark (see
# MUT in ../tla/MountedBit.tla) into mut-<m>/ and checked there. Each must
# come out NOT PROVED; the lemmas that fail say where the proof needs the
# mark. Writes results-mutants.txt.
set -u
cd "$(dirname "$0")" || exit 1
par=${1:-8}
for m in nomanaged setfree setlate snapshot noskip nodelclear rootedgo; do
	rm -rf "mut-$m"
	python3 gen-proof.py "$m" "mut-$m" > /dev/null
	./check.sh "mut-$m" "$par" > /dev/null 2>&1
	echo "=== $m: $(grep '^VERDICT' "mut-$m/RESULTS.txt")"
	grep '^FAILED' "mut-$m/RESULTS.txt" | awk '{print $3}' | sort -u
done | tee results-mutants.txt
