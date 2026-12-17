#!/bin/bash
# ./diff.sh: the three diffs, base-series, series-design, base-design, of
# the runs in base/, series/ and design/ (run.sh first), and of the
# variants of the series against mainline and the series.
cd "$(dirname "$0")"
for pair in "base series" "series design" "base design" "base seriespre" "series seriespre" \
            "base seriesr4" "series seriesr4" "base seriesr3" "series seriesr3" \
            "base seriesr5" "series seriesr5" "series seriesr6a" "series seriesr6c" "series seriesr6f" "series seriesr6g" \
            "series seriesspin" "series seriesspinf" "series seriesspinb" "series seriesspinx" \
            "base seriesg1" "series seriesg1" "base seriesg2" "series seriesg2" \
            "base seriesg1a" "series seriesg1a" "base seriesg2a" "series seriesg2a" \
            "base seriesg1ax" "series seriesg1ax" "base seriesg2ax" "series seriesg2ax" \
            "base seriesg2ac" "series seriesg2ac" "base seriesg1ai" "series seriesg1ai" \
            "base seriesg2ai" "series seriesg2ai"; do
    set -- $pair
    echo "######## $1 vs $2"
    ./diff.py "$1" "$2"
done
