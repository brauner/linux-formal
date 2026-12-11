#!/bin/bash
# ./diff.sh: the three diffs, base-series, series-design, base-design, of
# the runs in base/, series/ and design/ (run.sh first).
cd "$(dirname "$0")"
for pair in "base series" "series design" "base design" "series seriesb2"; do
    set -- $pair
    echo "######## $1 vs $2"
    ./diff.py "$1" "$2"
done
