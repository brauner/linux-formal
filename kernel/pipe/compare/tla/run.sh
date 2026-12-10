#!/bin/bash
# ./run.sh <base|series|design> [cfg...]: run the configurations of a model
# (all of them without arguments) MAXJOBS at a time with 2 workers each,
# then logs/summary.txt.  On jens: MAXJOBS=16 taskset -c 224-239,480-495 ./run.sh base
set -u
cd "$(dirname "$0")" || exit 1
[ -d "$1" ] || python3 gen-cfgs.py || exit 1
cd "$1" || exit 1
shift
export TLA2TOOLS=${TLA2TOOLS:-$PWD/tla2tools.jar} TLC_HEAP=${TLC_HEAP:-8g} TLC_RECOVER=no
export TLC_METADIR=${TLC_METADIR:-/tmp/$USER-tlc-pipe-compare-$(basename "$PWD")}
mkdir -p logs
if [ $# -gt 0 ]; then cfgs=("$@"); else cfgs=($(ls *.cfg | sed 's/\.cfg$//')); fi
max=${MAXJOBS:-8}
for cfg in "${cfgs[@]}"; do
    cfg=${cfg%.cfg}
    while [ "$(jobs -rp | wc -l)" -ge "$max" ]; do wait -n; done
    rm -f "logs/$cfg.log"; rm -rf "$TLC_METADIR/$cfg"
    ./check.sh "$cfg" 2 > /dev/null 2>&1 &
done
wait
./summarize.sh > /dev/null
echo ALL-DONE >> logs/summary.txt
