#!/bin/bash
# iinv.sh [workers]: TLC checks IInv of MountedBitInv.tla, the proof's
# inductive invariant, in every reachable state of four configurations of
# the trap as merged, and evaluates the assumptions Merged and
# ConstAssumptions on the way. A quick filter for wrong conjuncts and a
# check that the proof's assumptions can be met; that IInv is inductive is
# what tlapm proves. Writes iinv/RESULTS.txt. TLA2TOOLS (default
# ../tla/tla2tools.jar), TLC_METADIR as for ../tla/run-tlc.sh.
set -u
here=$(cd "$(dirname "$0")" && pwd)
workers=${1:-24}
jar=$(realpath "${TLA2TOOLS:-$here/../tla/tla2tools.jar}")
meta=${TLC_METADIR:-/tmp/$USER-tlc-removed-name-bits}/iinv
mkdir -p "$here/iinv" "$meta" && cd "$here/iinv" || exit 1
cp "$here/../tla/MountedBit.tla" "$here/MountedBitInv.tla" .
run() { # run NAME CHECK_CANT REVIVE EBUSY
	{ echo "SPECIFICATION Spec"; echo "CONSTANTS"
	  echo "  Dentries = {a, b}"; echo "  Procs = {p, q}"; echo "  NoProc = NoProc"
	  for x in a b p q; do echo "  $x = $x"; done
	  echo "  Roots = {}"; echo "  Born = {b}"
	  echo "  CHECK_CANT = $2"; echo "  REVIVE = $3"; echo "  RCLEAR = FALSE"; echo "  BORN_REHASH = TRUE"
	  echo '  MARK = "uncovered"'; echo '  KEEP = "never"'; echo "  EBUSY = \"$4\""; echo '  MUT = "none"'
	  echo "CONSTRAINT Constraint"; echo "INVARIANT IInv"; } > "$1.cfg"
	mkdir -p "$meta/$1/tmp"
	java -Xmx48g -XX:+UseParallelGC -Djava.io.tmpdir="$meta/$1/tmp" -cp "$jar" tlc2.TLC \
		-workers "$workers" -deadlock -metadir "$meta/$1/meta" -config "$1.cfg" MountedBitInv.tla > "$1.log" 2>&1
	rm -rf "$meta/$1"
	echo "$1: $(grep -m1 -oE '^Error: .*|No error has been found' "$1.log") $(grep -oE '[0-9]+ distinct states found' "$1.log" | tail -1)"
}
run fixes_revive FALSE TRUE enoent > r1.txt &
run fixes_norevive FALSE FALSE retry > r2.txt &
run nofixes_revive TRUE TRUE retry > r3.txt &
run nofixes_norevive TRUE FALSE enoent > r4.txt &
wait
cat r1.txt r2.txt r3.txt r4.txt > RESULTS.txt && rm -f r1.txt r2.txt r3.txt r4.txt
cat RESULTS.txt
