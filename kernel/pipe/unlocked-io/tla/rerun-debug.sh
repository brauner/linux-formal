#!/bin/bash
# Rerun configurations whose counterexample TLC 2.19 failed to print (an
# ArrayIndexOutOfBoundsException after "Temporal properties were violated"):
# with -debug and one worker, the log replaces logs/<cfg>.log.
# ./rerun-debug.sh <cfg>...   TLA2TOOLS, TLC_HEAP and TLC_METADIR as for check.sh.
cd "$(dirname "$0")"
jar=${TLA2TOOLS:-./tla2tools.jar}
for cfg in "$@"; do
	cfg=${cfg%.cfg}
	layout=${cfg%%_*}
	meta=${TLC_METADIR:-/tmp/$USER-tlc-pipe-unlocked-io}/$cfg-debug
	rm -rf "$meta"; mkdir -p "$meta/tmp" logs
	java -XX:+UseParallelGC -Xmx${TLC_HEAP:-8g} -Djava.io.tmpdir="$meta/tmp" -cp "$jar" tlc2.TLC \
		-debug -workers 1 -deadlock -metadir "$meta" -config "$cfg.cfg" "MC_$layout.tla" \
		> "logs/$cfg.log" 2>&1
	echo "$cfg exit $?"
done
