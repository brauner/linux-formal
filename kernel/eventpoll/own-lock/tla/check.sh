#!/bin/bash
# Run TLC on one configuration: ./check.sh <config-name> [workers]
# TLC_HEAP (default 6g), TLC_METADIR (default /tmp/tlc-eventpoll), TLC_FP
# (default 1, recorded in the log) and TLA2TOOLS override the defaults.
set -u
cd "$(dirname "$0")"
spec=EpollOwnLock
cfg=$1
workers=${2:-${TLC_WORKERS:-4}}
jar=${TLA2TOOLS:-./tla2tools.jar}
meta=${TLC_METADIR:-/tmp/tlc-eventpoll}/$spec-$cfg
mkdir -p "$meta/tmp" logs
java -Xmx"${TLC_HEAP:-6g}" -XX:+UseParallelGC -Djava.io.tmpdir="$meta/tmp" -cp "$jar" tlc2.TLC \
     -workers "$workers" -fp "${TLC_FP:-1}" -cleanup -metadir "$meta" \
     -config "$cfg.cfg" "$spec.tla" > "logs/$cfg.log" 2>&1
rm -rf "$meta"
expect=$(sed -n 's/.*expected: //p' "$cfg.cfg")
log=logs/$cfg.log
if grep -q 'TLC threw an unexpected exception\|Parsing or semantic analysis failed\|Error: .*Attempted\|Error: TLC threw' "$log"; then result=ERROR
elif grep -q 'Invariant .* is violated' "$log"; then result=violation
elif grep -q 'Temporal properties were violated' "$log"; then result=violation
elif grep -q 'Deadlock reached' "$log"; then result=deadlock
elif grep -q 'Model checking completed. No error has been found' "$log"; then result=pass
else result=unknown; fi
what=$(sed -n 's/^Error: Invariant \(.*\) is violated.*/\1/p' "$log" | head -1)
states=$(sed -n 's/^\([0-9]*\) states generated, \([0-9]*\) distinct states found.*/\2/p' "$log" | tail -1)
secs=$(sed -n 's/^Finished in \(.*\) at.*/\1/p' "$log" | tail -1)
printf '%-26s %-10s %-10s %-18s %-10s %-8s %s\n' "$cfg" "$expect" "$result" "${what:--}" "$states" "$secs" \
       "$([ "$result" = "$expect" ] && echo ok || echo MISMATCH)"
