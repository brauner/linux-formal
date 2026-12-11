#!/bin/bash
# run-three.sh [parallel]: the configurations in cfgs3/. gap_* run
# exhaustively and must find the known gap NoRevealRemoved; ex3_* (three
# tasks on one dentry) run exhaustively up to EX3_DEPTH steps (MC_ex3.tla)
# and two_* (two mounts of each kind on one dentry, MC_two.tla) without a
# bound, against every property the proof proves. sim3_* (three tasks on two dentries) and simroot_* (three
# dentries, one IS_ROOT()) are too big to exhaust: TLC -simulate for
# SIM_SECONDS (default 1800), no violation allowed. Writes
# results-cfgs3.txt. TLA2TOOLS, TLC_METADIR as for run-tlc.sh.
set -u
cd "$(dirname "$0")" || exit 1
par=${1:-6}
export JAR=$(realpath "${TLA2TOOLS:-./tla2tools.jar}")
export META=${TLC_METADIR:-/tmp/$USER-tlc-removed-name-bits}/cfgs3
export SIM=${SIM_SECONDS:-1800}
mkdir -p logs/cfgs3 "$META"
one() {
	cfg=$1
	b=$(basename "$cfg" .cfg)
	run=$META/$b
	mkdir -p "$run/tmp"
	case $b in
	gap_*) java -Xmx16g -XX:+UseParallelGC -Djava.io.tmpdir="$run/tmp" -cp "$JAR" tlc2.TLC \
		-workers 8 -deadlock -metadir "$run/meta" -config "$cfg" MountedBit.tla > "logs/cfgs3/$b.log" 2>&1 ;;
	two_*) java -Xmx32g -XX:+UseParallelGC -Djava.io.tmpdir="$run/tmp" -cp "$JAR" tlc2.TLC \
		-workers 8 -deadlock -metadir "$run/meta" -config "$cfg" MC_two.tla > "logs/cfgs3/$b.log" 2>&1 ;;
	ex3_*) java -Xmx64g -XX:+UseParallelGC -Djava.io.tmpdir="$run/tmp" -cp "$JAR" tlc2.TLC \
		-workers "${EX3_WORKERS:-24}" -deadlock -metadir "$run/meta" -config "$cfg" MC_ex3.tla \
		> "logs/cfgs3/$b.log" 2>&1 ;;
	sim3_*|simroot_*) timeout "$SIM" java -Xmx8g -XX:+UseParallelGC -Djava.io.tmpdir="$run/tmp" -cp "$JAR" tlc2.TLC \
		-simulate -depth 120 -workers 6 -deadlock -metadir "$run/meta" -config "$cfg" MountedBit.tla \
		> "logs/cfgs3/$b.log" 2>&1 ;;
	esac
	rm -rf "$run"
	log=logs/cfgs3/$b.log
	exp=$(head -1 "$cfg" | cut -d: -f2- | tr -d ' ')
	err=$(grep -m1 -oE '^Error: Invariant [A-Za-z]+' "$log" | cut -d' ' -f3)
	n=$(grep -oE '[0-9,]+ (distinct )?states (found|checked)' "$log" | tail -1)
	if [ "$exp" = - ]; then
		if [ -z "$err" ] && grep -qE 'states checked|No error has been found' "$log"; then r=ok; else r="BAD:${err:-ERROR}"; fi
	else
		[ "$err" = "$exp" ] && r="ok(fails:$exp)" || r="BAD:${err:-no-violation}"
	fi
	echo "$b $r $n"
}
export -f one
ls cfgs3/*.cfg | xargs -P "$par" -I{} bash -c 'one {}' | sort | tee results-cfgs3.txt
