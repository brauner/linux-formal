#!/bin/bash
# run-lkmm.sh [TEST...] -> TEST.out next to each DREF-*.litmus, then RESULTS-lkmm.txt
#
# Runs herd7 against the LKMM of a kernel tree (LKMM=<tree>/tools/memory-model,
# default: the worktree of the series the tests were written for).  The
# expected result is the "Expected:" line of each test's header comment.
# HERD7 names the herd7 to run (default: herd7).  DIR=<subdirectory> runs
# the tests of that subdirectory (freeze-order) and writes its
# RESULTS-lkmm.txt.  JOBS=<n> runs n tests at a time (default: 1).
set -e
here=$(cd "$(dirname "$0")" && pwd)${DIR:+/$DIR}
lkmm=${LKMM:-$HOME/src/git/linux/vfs/work.dentry.atomic/tools/memory-model}
herd=${HERD7:-herd7}
cd "$here"
tests=("$@")
[ ${#tests[@]} -eq 0 ] && tests=($(ls DREF-*.litmus | sed 's/\.litmus$//'))
export here lkmm herd
printf '%s\n' "${tests[@]%.litmus}" | xargs -P "${JOBS:-1}" -I{} sh -c \
	'(cd "$lkmm" && $herd -conf linux-kernel.cfg "$here/{}.litmus") > "{}.out" 2>&1 || true'
w=42
for f in DREF-*.litmus; do
	[ $((${#f} - 7)) -gt $w ] && w=$((${#f} - 7))
done
{
	printf "%-${w}s %-10s %-26s %s\n" test expected observation flags
	for f in DREF-*.litmus; do
		t=${f%.litmus}
		exp=$(grep -m1 -oE "Expected: [A-Za-z]+" "$f" | awk '{print $2}')
		obs=$(grep -m1 -E "^Observation" "$t.out" 2>/dev/null | awk '{print $3" ("$4" of "$4+$5")"}')
		[ -z "$obs" ] && obs=ERROR
		flg=$(grep -E "^Flag" "$t.out" 2>/dev/null | awk '{print $2}' | tr '\n' ' ')
		ok=
		case "$obs" in "$exp"*) ok=;; *) ok=" <-- MISMATCH";; esac
		printf "%-${w}s %-10s %-26s %s%s\n" "$t" "$exp" "$obs" "${flg:--}" "$ok"
	done
} > RESULTS-lkmm.txt
cat RESULTS-lkmm.txt
