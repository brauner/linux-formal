#!/bin/bash
# check.sh <cfg> [workers] [invariant...]: one TLC run of MountedBit.tla.
# Without invariants it checks those the cfg names, or if it names none
# those its first line doesn't expect to fail. TLA2TOOLS (default
# ./tla2tools.jar), TLC_HEAP (default 16g), TLC_METADIR (default
# /tmp/$USER-tlc-removed-name-bits).
set -u
cd "$(dirname "$0")" || exit 1
cfg=$1; workers=${2:-4}; shift; [ $# -gt 0 ] && shift
jar=$(realpath "${TLA2TOOLS:-./tla2tools.jar}")
run=${TLC_METADIR:-/tmp/$USER-tlc-removed-name-bits}/check-$(basename "$cfg" .cfg)-$$
mkdir -p "$run/tmp" logs
# no invariants given and none in the cfg: those it is expected to keep
if [ $# -eq 0 ] && ! grep -q '^INVARIANT' "$cfg"; then
	exp=$(head -1 "$cfg" | cut -d: -f2-)
	set -- $(for i in TypeOK Bounded EbusyRemoved NoStaleLive NoSpin NoReveal NoRevealUnhashed \
			MountedExact NoEbusy UncCant NoNotifyEbusy; do
		case " $exp " in *" $i "*) ;; *) echo "$i";; esac; done)
	tag=holds
fi
{ cat "$cfg"; for i in "$@"; do echo "INVARIANT $i"; done; } > "$run/run.cfg"
log=logs/$(basename "$cfg" .cfg)-${tag:-${1:-cfg}}.log
java -Xmx${TLC_HEAP:-16g} -XX:+UseParallelGC -Djava.io.tmpdir="$run/tmp" -cp "$jar" tlc2.TLC \
	-workers "$workers" -deadlock -metadir "$run/meta" -config "$run/run.cfg" MountedBit.tla > "$log" 2>&1
rc=$?
rm -rf "$run"
grep -E '^Error|is violated|No error has been found|distinct states found|^Finished' "$log"
echo "exit: $rc (full log: $log)"
