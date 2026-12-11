#!/bin/bash
# run-tlc.sh [cfgdir] [parallel] [workers]: every configuration in cfgdir
# (default cfgs) gets one TLC run with all the invariants it is expected
# to keep, and one run per invariant it is expected to break (the first
# line of the cfg), which must find the violation. Writes
# results-<cfgdir>.txt and prints the table.
# TLA2TOOLS (default ./tla2tools.jar), TLC_HEAP (default 16g), TLC_METADIR
# (default /tmp/$USER-tlc-removed-name-bits). Every run gets its own
# java.io.tmpdir: TLC instances sharing one race on the standard modules.
set -u
cd "$(dirname "$0")" || exit 1
dir=${1:-cfgs}; par=${2:-8}; workers=${3:-2}
export JAR=$(realpath "${TLA2TOOLS:-./tla2tools.jar}")
export META=${TLC_METADIR:-/tmp/$USER-tlc-removed-name-bits}/$dir
export HEAP=${TLC_HEAP:-16g}
export INVS="TypeOK Bounded EbusyRemoved NoStaleLive NoSpin NoReveal NoRevealUnhashed MountedExact NoEbusy UncCant NoNotifyEbusy"
export dir workers
mkdir -p "logs/$dir" "$META"
one() {
	cfg=$1 what=$2
	base=$(basename "$cfg" .cfg)
	exp=$(head -1 "$cfg" | cut -d: -f2-)
	run=$META/$base-$what
	mkdir -p "$run/tmp"
	{ cat "$cfg"
	  if [ "$what" = holds ]; then
		for i in $INVS; do case " $exp " in *" $i "*) ;; *) echo "INVARIANT $i";; esac; done
	  else
		echo "INVARIANT $what"
	  fi; } > "$run/run.cfg"
	java -Xmx$HEAP -XX:+UseParallelGC -Djava.io.tmpdir="$run/tmp" -cp "$JAR" tlc2.TLC \
		-workers "$workers" -deadlock -metadir "$run/meta" -config "$run/run.cfg" MountedBit.tla \
		> "logs/$dir/$base-$what.log" 2>&1
	rm -rf "$run"
	log=logs/$dir/$base-$what.log
	if grep -q "^Error: Invariant .* is violated" "$log"; then
		r="FAIL:$(grep -m1 -oE '^Error: Invariant [A-Za-z]+' "$log" | cut -d' ' -f3)"
	elif grep -q "^Model checking completed. No error has been found" "$log"; then r=ok
	else r=ERROR; fi
	st=$(grep -oE "[0-9]+ distinct states found" "$log" | tail -1 | cut -d' ' -f1)
	echo "$base $what $r ${st:-?}"
}
export -f one
for cfg in "$dir"/*.cfg; do
	echo "$cfg holds"
	for i in $(head -1 "$cfg" | cut -d: -f2-); do [ "$i" = - ] || echo "$cfg $i"; done
done | xargs -P "$par" -n 2 bash -c 'one "$0" "$1"' | sort > "results-$dir.txt"
python3 - "$dir" <<'PY'
import sys, collections
d = sys.argv[1]
res = collections.defaultdict(dict)
for line in open(f"results-{d}.txt"):
    base, what, r, st = line.split()
    res[base][what] = (r, st)
bad = 0
for base in sorted(res):
    exp = open(f"{d}/{base}.cfg").readline().split(":", 1)[1].split()
    exp = set() if exp == ["-"] else set(exp)
    ok, notes = True, []
    h = res[base].get("holds")
    if h is None or h[0] != "ok":
        ok = False; notes.append(f"holds={h[0] if h else 'missing'}")
    for i in exp:
        r = res[base].get(i)
        if r is None or r[0] != f"FAIL:{i}":
            ok = False; notes.append(f"{i}={r[0] if r else 'missing'}")
    bad += not ok
    st = max((int(s) for r, s in res[base].values() if s != "?"), default=0)
    print(f"{'ok  ' if ok else 'BAD '} {base:45s} fails={','.join(sorted(exp)) or '-':58s} states<={st} {' '.join(notes)}")
print(f"{len(res)} configurations, {bad} not as expected")
PY
