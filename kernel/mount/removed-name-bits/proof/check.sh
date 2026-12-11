#!/bin/bash
# check.sh [dir] [parallel]: tlapm on every MBP_*.tla of the proof in dir
# (default: this directory), parallel (default 8) at a time, then on
# MountedBitProofs.tla.
#
# tlapm takes the lemmas of the modules a module EXTENDS as given and does
# not check their proofs again: MountedBitProofs.tla alone reports every
# obligation proved even if an MBP_* module has failures. So the verdict
# is all logs together, written to dir/RESULTS.txt.
#
# TLAPM (default tlapm; z3 must be on its path), TLAPM_STRETCH (default 10)
# multiplies the SMT timeouts. --threads is always given: tlapm's default
# of one thread per CPU trips an assertion on big machines.
set -u
here=$(cd "$(dirname "$0")" && pwd)
cd "${1:-$here}" || exit 1
par=${2:-8}
T=${TLAPM:-tlapm}
opts="--cleanfp --method smt --stretch ${TLAPM_STRETCH:-10} -I $here/../tla"
rm -rf logs; mkdir -p logs
ls MBP_*.tla | sed 's/\.tla$//' |
	xargs -P "$par" -I{} sh -c "$T --threads 2 $opts {}.tla > logs/{}.log 2>&1"
$T --threads 8 $opts MountedBitProofs.tla > logs/MountedBitProofs.log 2>&1
for f in logs/*.log; do
	r=$(grep -vE '^poly|^Zenon|Aborted' "$f" |
		grep -oE 'All [0-9]+ obligations proved|[0-9]+/[0-9]+ obligations failed' | tail -1)
	echo "$(basename "$f" .log): ${r:-NO RESULT}"
done | sort > RESULTS.txt
bad=$(grep -vc 'obligations proved' RESULTS.txt)
mods=$(grep -c . RESULTS.txt)
total=$(grep -oE 'All [0-9]+' RESULTS.txt | awk '{s += $2} END {print s + 0}')
if [ "$bad" = 0 ]; then
	echo "VERDICT: PROVED: all $mods modules, $total obligations" >> RESULTS.txt
else
	echo "VERDICT: NOT PROVED: $bad of $mods modules have unproved obligations" >> RESULTS.txt
fi
for f in logs/*.log; do
	grep -vE '^poly|^Zenon|Aborted' "$f" | grep -A1 '^File "' |
		grep -B1 'Could not prove or check' | grep -oE 'File "[^"]+", line [0-9]+'
done | sort -u | while read -r _ file _ line; do
	file=${file//[\",]/}; file=${file#./}
	echo "FAILED $file:$line: $(awk -v l="$line" '/^LEMMA/ {n = $2} NR == l {print n; exit}' "$file")" >> RESULTS.txt
done
cat RESULTS.txt
