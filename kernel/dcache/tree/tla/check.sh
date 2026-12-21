#!/bin/bash
# Run TLC on one configuration: ./check.sh <config-name> [workers]
# TLC_HEAP (default 6g), TLC_METADIR (default /tmp/tlc-dentry), TLC_FP
# (default 1, recorded in the log), TLC_JAVA (default java) and TLA2TOOLS
# override the defaults.  TLC_SKIP=1 runs nothing and reads the log that
# is there.
set -u
cd "$(dirname "$0")"
spec=DentryTree
cfg=${1:?usage: check.sh <config-name> [workers]}
workers=${2:-${TLC_WORKERS:-4}}
jar=${TLA2TOOLS:-./tla2tools.jar}
meta=${TLC_METADIR:-/tmp/tlc-dentry-tree}/$spec-$cfg
if [ -z "${TLC_SKIP:-}" ]; then
	mkdir -p "$meta/tmp" logs
	${TLC_JAVA:-java} -Xmx"${TLC_HEAP:-6g}" -XX:+UseParallelGC -Djava.io.tmpdir="$meta/tmp" -cp "$jar" tlc2.TLC \
	     -workers "$workers" -fp "${TLC_FP:-1}" -cleanup -metadir "$meta" \
	     -config "$cfg.cfg" "$spec.tla" > "logs/$cfg.log" 2>&1
	# the metadir of this configuration and nothing else
	case $meta in */"$spec-$cfg") rm -rf "${meta:?}";; esac
fi
expect=$(sed -n '1s/.*expected: //p' "$cfg.cfg")
want=$(sed -n '2s/^\\\* violated: //p' "$cfg.cfg")
log=logs/$cfg.log
if grep -q 'TLC threw an unexpected exception\|Parsing or semantic analysis failed\|Error: .*Attempted\|Error: TLC threw\|Error: Evaluating\|not completely specified' "$log"; then result=ERROR
elif grep -q 'Invariant .* is violated' "$log"; then result=violation
elif grep -q 'Temporal properties were violated' "$log"; then result=violation
elif grep -q 'Deadlock reached' "$log"; then result=deadlock
elif grep -q 'Model checking completed. No error has been found' "$log"; then result=pass
else result=unknown; fi
what=$(sed -n 's/^Error: Invariant \(.*\) is violated.*/\1/p' "$log" | head -1)
# a liveness property isn't named in the log; a configuration has one
grep -q 'Temporal properties were violated' "$log" && what=$(sed -n '/^PROPERTIES/{n;s/^ *//p;}' "$cfg.cfg")
states=$(sed -n 's/^\([0-9]*\) states generated, \([0-9]*\) distinct states found.*/\2/p' "$log" | tail -1)
secs=$(sed -n 's/^Finished in \(.*\) at.*/\1/p' "$log" | tail -1)
ok=MISMATCH
[ "$result" = "$expect" ] && { [ -z "$want" ] || [ "$what" = "$want" ]; } && ok=ok
printf '%-34s %-10s %-10s %-14s %-11s %-12s %s\n' "$cfg" "$expect" "$result" "${what:--}" "${states:--}" "${secs:--}" "$ok"
