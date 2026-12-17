#!/bin/bash
# ./collect.sh "<where the runs were made>": after run.sh of the three
# models, RESULTS-<model>.txt (the summaries), OUTCOMES.txt (the outcomes
# of every layout in every model) and DIFF.txt (the three diffs).
cd "$(dirname "$0")"
for m in base series design seriespre seriesr4 seriesr3 seriesr5 seriesr6a seriesr6c seriesr6f seriesr6g seriesspin seriesspinf seriesspinb seriesspinx seriesg1 seriesg2 seriesg1a seriesg2a seriesg1ax seriesg2ax seriesg2ac seriesg1ai seriesg2ai; do
    [ -d $m ] || continue
    (cd $m && ./summarize.sh > /dev/null)
    # without the witnesses of single outcomes (witness.py)
    { echo "# TLC 2.19, ${1:-jens}, $(date +%Y-%m-%d)"
      grep -v -e '^ALL-DONE' -e '^[a-z0-9]*X[a-z0-9]*_wit ' $m/logs/summary.txt; } > RESULTS-$m.txt
done
{ for m in base series design seriespre seriesr4 seriesr3 seriesr5 seriesr6a seriesr6c seriesr6f seriesr6g seriesspin seriesspinf seriesspinb seriesspinx seriesg1 seriesg2 seriesg1a seriesg2a seriesg1ax seriesg2ax seriesg2ac seriesg1ai seriesg2ai; do [ -d $m ] || continue; echo "######## $m"; ./outcomes.py $m; done; } > OUTCOMES.txt
./diff.sh > DIFF.txt
grep -c 'NEW$' DIFF.txt
