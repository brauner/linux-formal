#!/bin/bash
# After run-parallel.sh: copy the summary to RESULTS.txt and the counterexample
# of every configuration that is expected to fail to traces/<cfg>.txt, as
# show-trace.py prints it.  ./collect-traces.sh "<where the runs were made>"
cd "$(dirname "$0")"
mkdir -p traces
rm -f traces/*.txt
{ echo "# TLC 2.19, ${1:-jens}, $(date +%Y-%m-%d)"
  cat logs/summary.txt; } > RESULTS.txt
for cfg in $(grep -l -E 'expected: (violation|deadlock)' *.cfg | sed 's/\.cfg$//'); do
	[ -f "logs/$cfg.log" ] || continue
	case "$cfg" in *_witness_*) continue;; esac
	{ sed -n '1s/.*expected: /expected: /p' "$cfg.cfg"; echo
	  ./show-trace.py "logs/$cfg.log"; } > "traces/$cfg.txt"
done
ls traces | wc -l
