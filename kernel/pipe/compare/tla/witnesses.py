#!/usr/bin/env python3
"""witnesses.py <model-a> <model-b>: for every outcome diff.py finds in
only one of the two models, the trace to it in the model that has it and
the run of the other model that shows it unreachable there, in
witness/<a>-<b>/<layout>-<n>.txt; then one line per outcome on stdout.
Runs TLC (check.sh) one configuration after the other."""
import os, subprocess, sys
from outcomes import outcomes
import witness

HERE = os.path.dirname(os.path.abspath(__file__))


def run(model, cfg):
    env = dict(os.environ, TLC_RECOVER="no", TLC_HEAP=os.environ.get("TLC_HEAP", "4g"),
               TLC_METADIR=os.environ.get("TLC_METADIR", "/tmp/%s-tlc-pipe-witness" % os.environ.get("USER", "u")))
    subprocess.run(["./check.sh", cfg, "2"], cwd=os.path.join(HERE, model), env=env,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    log = open(os.path.join(HERE, model, "logs", cfg + ".log")).read()
    if "Invariant NotOutcome is violated" in log:
        return "reached"
    if "No error has been found" in log:
        return "unreachable"
    return "ERROR"


def main():
    args = sys.argv[1:]
    most = 1000
    if args[0] == "--max":
        most = int(args[1])
        args = args[2:]
    a, b = args[0], args[1]
    out = os.path.join(HERE, "witness", "%s-%s" % (a, b))
    os.makedirs(out, exist_ok=True)
    lays = args[2:] or sorted(f[:-8] for f in os.listdir(os.path.join(HERE, a, "logs"))
                              if f.endswith("_obs.log"))
    for lay in lays:
        oa, ob = outcomes(a, lay), outcomes(b, lay)
        if oa is None or ob is None:
            continue
        diffs = [(a, b, x) for x in sorted(set(oa) - set(ob))][:most] + \
                [(b, a, x) for x in sorted(set(ob) - set(oa))][:most]
        for n, (has, lacks, x) in enumerate(diffs, 1):
            tag = "%s%s%d" % (has[0], lacks[0], n)
            mods = {}
            for m in (has, lacks):
                d = os.path.join(HERE, m)
                cfg = witness.write(d, lay, tag, x)
                mods[m] = (cfg, run(m, cfg))
            trace = subprocess.run([sys.executable, os.path.join(HERE, "show-trace.py"),
                                    os.path.join(HERE, has, "logs", mods[has][0] + ".log")],
                                   capture_output=True, text=True).stdout
            with open(os.path.join(out, "%s-%d.txt" % (lay, n)), "w") as f:
                f.write("outcome: %s\nonly in: %s (%s); %s: %s\n\n%s" % (
                    x, has, mods[has][1], lacks, mods[lacks][1], trace))
            print("%s-%d only %s: %s in %s, %s in %s" % (lay, n, has, mods[has][1], has,
                                                        mods[lacks][1], lacks), flush=True)


if __name__ == "__main__":
    main()
