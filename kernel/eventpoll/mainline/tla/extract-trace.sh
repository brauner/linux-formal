#!/bin/bash
# Print the error trace of a TLC log compactly: step, action, pc of every
# task, what went wrong so far: ./extract-trace.sh logs/<config>.log
awk '
/^State [0-9]+:/ { if (n) flush(); n = $2; sub(":", "", n);
                   act = $3; sub("<", "", act); pc = ""; bad = ""; next }
/^\/\\ pc = /     { pc = substr($0, 9) }
/^\/\\ bad = /    { bad = substr($0, 10) }
function flush() { printf "%3d %-10s %s %s\n", n, act, pc, (bad == "{}" ? "" : "bad=" bad) }
END { if (n) flush() }' "$1"
