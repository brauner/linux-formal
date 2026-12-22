#!/usr/bin/env python3
"""Compare what the READMEs of the dcache models say with what ran.

  ./check-readme.py

- tla/RESULTS.txt of both models: every configuration came out as
  expected, every one that fails has a trace and no other has.
- The Results table of both tla/README.md: every configuration is in one
  row, and the result, the properties, the counts and the states of the
  row are those of RESULTS.txt.
- The Results table of atomic-count/litmus/README.md against
  RESULTS-lkmm.txt, the .out files and the Expected: lines. A test that
  hasn't run yet has no .out and no line in RESULTS-lkmm.txt, and its row
  says "not run".
- atomic-count/litmus/freeze-order: RESULTS-lkmm.txt against the .out
  files and the Expected: lines, the programs of every variant against
  those of its test, and the two tables of its README.md cell by cell.
- Every configuration and every litmus test that a README names exists,
  and where a README says `configuration`: `Property` that is the
  property the configuration violates.
- The two tables of README.md. A property of the first one is an
  invariant of every mix. And for every switch of a specification the
  second one has a row that names it together with the properties that
  the configurations violate which differ from mix3.cfg in that switch
  alone.

- tree/: RESULTS.txt and the traces as for the other two, the three
  tables of the Results of tree/tla/README.md (the states of both counts
  for every scenario, what each configuration with a protection off
  gives for either count, which witnesses are reached), and every
  configuration that the two READMEs of tree/ name.

It runs no checker. It exits with 1 when something differs.
"""
import fnmatch
import glob
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MODELS = ("lockref-count", "atomic-count")
LITMUS = os.path.join(HERE, "atomic-count", "litmus")
FREEZE_ORDER = os.path.join(LITMUS, "freeze-order")
# the freeze and the unfreeze of a litmus test, by ordering
FREEZES = {"mb": "atomic_fetch_or(", "acq": "atomic_fetch_or_acquire(", "rlx": "atomic_fetch_or_relaxed("}
UNFREEZES = {"mb": "atomic_fetch_andnot(", "rel": "atomic_fetch_andnot_release(",
             "rlx": "atomic_fetch_andnot_relaxed("}
# the columns A, B, C and D of freeze-order/README.md
PAIRS = (("acq", "rel"), ("rlx", "rel"), ("mb", "rel"), ("acq", "mb"))
CFG_NAME = re.compile(r"^((fixed|cas|live|prio|sb|full|no|witness|wrap|zone|small|imb|range)_[a-z0-9_*]+"
                      r"|mix[0-9c*][a-z0-9_*]*|limit)$")
problems = []


def problem(where, what):
    problems.append(f"{where}: {what}")


def short(n):
    """A state count the way the READMEs write it."""
    if n < 10000:
        return str(n)
    if n < 999500:
        return f"{int(n / 1000 + 0.5)}k"
    return f"{n / 1e6:.1f}M"


def results(model):
    """tla/RESULTS.txt as {configuration: (expected, result, violated, states, check)}."""
    path = os.path.join(HERE, model, "tla", "RESULTS.txt")
    res, seen_header = {}, False
    for line in open(path):
        f = line.split()
        if not seen_header:
            seen_header = f[:2] == ["config", "expected"]
            continue
        if len(f) < 7:
            problem(path, f"short line: {line.strip()}")
            continue
        res[f[0]] = (f[1], f[2], f[3], int(f[4]), f[-1])
    return res


def table(path, heading, first):
    """The rows of the table under heading whose header starts with first."""
    text = open(path).read()
    start = text.find(heading)
    if start < 0:
        problem(path, f"no {heading.strip()}")
        return []
    rows, inside = [], False
    for line in text[start:].split("\n")[1:]:
        if line.startswith("## "):
            break
        if not line.startswith("|"):
            inside = False if rows else inside
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if cells[0] == first:
            inside = True
            continue
        if inside and not set(line) <= set("|- "):
            rows.append(cells)
    return rows


def expand(cell):
    """The items of a Configurations cell as (pattern, count or None)."""
    items, last = [], None
    for name, count in re.findall(r"`([^`]+)`(?: \((\d+)\))?", cell):
        if name.startswith("_"):
            name = last + name
        else:
            last = name
        items.append((name, int(count) if count else None))
    return items


def check_results(model, res):
    where = f"{model}/tla/RESULTS.txt"
    traces = {os.path.basename(p)[:-4] for p in glob.glob(os.path.join(HERE, model, "tla", "traces", "*.txt"))}
    for cfg, (expected, result, violated, states, check) in sorted(res.items()):
        if check != "ok" or expected != result:
            problem(where, f"{cfg}: expected {expected}, got {result} ({check})")
        cfgfile = os.path.join(HERE, model, "tla", cfg + ".cfg")
        if not os.path.exists(cfgfile):
            problem(where, f"{cfg}: no {cfg}.cfg")
            continue
        head = open(cfgfile).read().split("\n")[:2]
        want = "pass" if "expected: pass" in head[0] else "violation"
        prop = head[1].split("violated:")[1].strip() if "violated:" in head[1] else "-"
        if (want, prop) != (result, violated):
            problem(where, f"{cfg}: the .cfg says {want} {prop}, the result is {result} {violated}")
        if (result == "violation") != (cfg in traces):
            problem(where, f"{cfg}: " + ("no trace" if result == "violation" else
                                         "a trace for a configuration that passes"))
    for cfg in sorted(traces - set(res)):
        problem(where, f"traces/{cfg}.txt has no configuration")
    cfgs = {os.path.basename(p)[:-4] for p in glob.glob(os.path.join(HERE, model, "tla", "*.cfg"))}
    for cfg in sorted(cfgs ^ set(res)):
        problem(where, f"{cfg}: {'has not run' if cfg in cfgs else 'has no .cfg'}")


def check_table(model, res):
    path = os.path.join(HERE, model, "tla", "README.md")
    where = f"{model}/tla/README.md"
    rows = table(path, "## Results\n", "Configurations")
    owner = {}
    # exact names first, then the longest pattern that matches
    parsed = []
    for cells in rows:
        if len(cells) != 4:
            problem(where, f"row with {len(cells)} cells: {cells[0]}")
            continue
        parsed.append((cells, expand(cells[0])))
    patterns = []
    for i, (cells, items) in enumerate(parsed):
        for name, count in items:
            if "*" in name:
                patterns.append((len(name.replace("*", "")), name, i))
            elif name not in res:
                problem(where, f"`{name}` is no configuration")
            elif name in owner:
                problem(where, f"`{name}` is in two rows")
            else:
                owner[name] = (i, name)
    for cfg in res:
        if cfg in owner:
            continue
        match = sorted((p for p in patterns if fnmatch.fnmatchcase(cfg, p[1])), reverse=True)
        if not match:
            problem(where, f"`{cfg}` is in no row of the table")
        else:
            owner[cfg] = (match[0][2], match[0][1])
    for i, (cells, items) in enumerate(parsed):
        mine = [c for c in res if owner.get(c, (None,))[0] == i]
        for name, count in items:
            n = sum(1 for c in mine if owner[c][1] == name)
            if count is not None and count != n:
                problem(where, f"`{name}` ({count}): {n} configurations")
            if "*" in name and count is None and n == 0:
                problem(where, f"`{name}` matches nothing")
        ordered = []
        for name, count in items:
            ordered += sorted(c for c in mine if owner[c][1] == name)
        got = {res[c][2] for c in mine if res[c][1] == "violation"}
        passed = [c for c in mine if res[c][1] == "pass"]
        want = set(re.findall(r"`([A-Za-z]+)`", cells[1]))
        if cells[1] == "pass":
            if len(passed) != len(mine):
                problem(where, f"{cells[0]}: pass, but {sorted(set(mine) - set(passed))} fail")
            if any("*" in name for name, count in items):
                states = [res[c][3] for c in mine]
                text = f"{short(min(states))} to {short(max(states))}" if states else ""
            else:
                text = ", ".join(short(res[c][3]) for c in ordered)
            if cells[2] != text:
                problem(where, f"{cells[0]}: states \"{cells[2]}\", RESULTS.txt has \"{text}\"")
        elif cells[1] == "violated":
            bad = [c for c in mine if res[c][1] != "violation" or not res[c][2].startswith("No")]
            if bad:
                problem(where, f"{cells[0]}: not reached: {bad}")
            if cells[2]:
                problem(where, f"{cells[0]}: states for a row that fails")
        else:
            if passed:
                problem(where, f"{cells[0]}: {cells[1]}, but {passed} pass")
            if want != got:
                problem(where, f"{cells[0]}: {cells[1]}, RESULTS.txt has {sorted(got)}")
            if cells[2]:
                problem(where, f"{cells[0]}: states for a row that fails")
    for m in re.finditer(r"\b(\d+) in all\b", open(path).read()):
        if int(m.group(1)) != len(res):
            problem(where, f"\"{m.group(0)}\": {len(res)} configurations")


def litmus_results():
    """RESULTS-lkmm.txt as {test: (expected, observation)}."""
    res = {}
    for line in open(os.path.join(LITMUS, "RESULTS-lkmm.txt")):
        f = line.split()
        if len(f) >= 3 and f[0].startswith("DREF-"):
            res[f[0]] = (f[1], f[2], "MISMATCH" in line or "ERROR" in line)
    return res


def litmus_tests():
    return {os.path.basename(p)[:-7] for p in glob.glob(os.path.join(LITMUS, "DREF-*.litmus"))}


def check_litmus(lit):
    """The tests that haven't run yet."""
    where = "atomic-count/litmus"
    tests = litmus_tests()
    notrun = tests - set(lit)
    for t in sorted(set(lit) - tests):
        problem(where, f"{t}: has no .litmus")
    for t in sorted(notrun):
        if os.path.exists(os.path.join(LITMUS, t + ".out")):
            problem(where, f"{t}: a .out but no line in RESULTS-lkmm.txt")
    for t, (expected, observed, flagged) in sorted(lit.items()):
        if flagged or expected != observed:
            problem(where, f"{t}: expected {expected}, got {observed}")
        if t not in tests:
            continue
        header = re.search(r"Expected: (\w+)", open(os.path.join(LITMUS, t + ".litmus")).read())
        if not header or header.group(1) != expected:
            problem(where, f"{t}: the Expected: line of the test differs from RESULTS-lkmm.txt")
        out = os.path.join(LITMUS, t + ".out")
        obs = re.search(r"^Observation (\S+) (\w+) ", open(out).read(), re.M) if os.path.exists(out) else None
        if not obs or obs.group(1) != t or obs.group(2) != observed:
            problem(where, f"{t}: no .out, or its Observation line differs from RESULTS-lkmm.txt")
    seen = set()
    for cells in table(os.path.join(LITMUS, "README.md"), "## Results\n", "Test"):
        for name in re.findall(r"`([^`]+)`", cells[0]):
            t = "DREF-" + name
            if t not in tests:
                problem(where + "/README.md", f"`{name}` is no test")
            elif t in seen:
                problem(where + "/README.md", f"`{name}` is in two rows")
            elif t in notrun and cells[1] != "not run":
                problem(where + "/README.md", f"`{name}`: {cells[1]}, but it hasn't run")
            elif t in lit and lit[t][1] != cells[1]:
                problem(where + "/README.md", f"`{name}`: {cells[1]}, herd7 says {lit[t][1]}")
            seen.add(t)
    for t in sorted(tests - seen):
        problem(where + "/README.md", f"{t} is not in the table")
    return notrun


def programs(path):
    """A litmus test behind its header comment, and the orderings of its freeze and unfreeze."""
    text = open(path).read()
    prog = text[text.index(" *)\n") + 4:]
    f = [k for k, v in FREEZES.items() if v in prog]
    u = [k for k, v in UNFREEZES.items() if v in prog]
    return prog, (f[0] if f else "none"), (u[0] if u else "none")


def check_freeze_order(lit):
    """The variants of freeze-order/, their results and the tables of its README."""
    where = "atomic-count/litmus/freeze-order"
    res = {}
    for line in open(os.path.join(FREEZE_ORDER, "RESULTS-lkmm.txt")):
        f = line.split()
        if len(f) >= 3 and f[0].startswith("DREF-"):
            res[f[0]] = (f[1], f[2], "MISMATCH" in line or "ERROR" in line)
    files = {os.path.basename(p)[:-7] for p in glob.glob(os.path.join(FREEZE_ORDER, "DREF-*.litmus"))}
    for t in sorted(files ^ set(res)):
        problem(where, f"{t}: a test without a result, or a result without a test")
    tests = litmus_tests()
    for t in sorted(files & set(res)):
        expected, observed, flagged = res[t]
        if flagged or expected != observed:
            problem(where, f"{t}: expected {expected}, got {observed}")
        path = os.path.join(FREEZE_ORDER, t + ".litmus")
        header = re.search(r"Expected: (\w+)", open(path).read())
        if not header or header.group(1) != expected:
            problem(where, f"{t}: the Expected: line of the test differs from RESULTS-lkmm.txt")
        out = os.path.join(FREEZE_ORDER, t + ".out")
        obs = re.search(r"^Observation (\S+) (\w+) ", open(out).read(), re.M) if os.path.exists(out) else None
        if not obs or obs.group(1) != t or obs.group(2) != observed:
            problem(where, f"{t}: no .out, or its Observation line differs from RESULTS-lkmm.txt")
        base, _, pair = t.partition("+")
        if base not in tests:
            problem(where, f"{t}: {base} is no test")
            continue
        prog, f1, u1 = programs(path)
        want, f0, u0 = programs(os.path.join(LITMUS, base + ".litmus"))
        if pair != f"{f1}+{u1}":
            problem(where, f"{t}: its programs have {f1}+{u1}")
        if f0 in FREEZES and f1 in FREEZES:
            want = want.replace(FREEZES[f0], FREEZES[f1])
        if u0 in UNFREEZES and u1 in UNFREEZES:
            want = want.replace(UNFREEZES[u0], UNFREEZES[u1])
        if prog != want:
            problem(where, f"{t}: its programs aren't those of {base} with that freeze and unfreeze")
    seen = set()

    def cell(name, got, f, u):
        t = "DREF-" + name
        _, f0, u0 = programs(os.path.join(LITMUS, t + ".litmus"))
        f1, u1 = (f if f0 == "mb" else f0), (u if u0 == "mb" else u0)
        if (f1, u1) == (f0, u0):
            want = lit[t][1]
        else:
            v = f"{t}+{f1}+{u1}"
            seen.add(v)
            want = res[v][1] if v in res else "no such variant"
        if got.strip("*") != want:
            problem(where + "/README.md", f"`{name}` with {f}+{u}: {got}, herd7 says {want}")
        elif got.startswith("**") != (want != lit[t][1]):
            problem(where + "/README.md", f"`{name}` with {f}+{u}: bold is for a result that isn't the test's")

    for cells in table(os.path.join(FREEZE_ORDER, "README.md"), "## Results\n", "Test"):
        name = cells[0].strip("`")
        if "DREF-" + name not in lit:
            problem(where + "/README.md", f"`{name}` is no test")
            continue
        if cells[1] != lit["DREF-" + name][1]:
            problem(where + "/README.md", f"`{name}`: {cells[1]}, herd7 says {lit['DREF-' + name][1]}")
        if len(cells) == 6:
            for got, (f, u) in zip(cells[2:], PAIRS):
                if got:
                    cell(name, got, f, u)
        else:
            for got, f in zip(cells[2:], ("acq", "rlx")):
                cell(name, got, f, "rlx")
    for t in sorted(files - seen):
        problem(where + "/README.md", f"{t} is in no table")
    return len(files)


def check_prose(res, lit):
    ids = {re.match(r"DREF-([A-Z]\d[a-z]*)-", t).group(1) for t in litmus_tests()}
    readmes = ["README.md"] + [f"{m}/README.md" for m in MODELS] + [f"{m}/tla/README.md" for m in MODELS]
    readmes.append("atomic-count/litmus/README.md")
    readmes.append("atomic-count/litmus/freeze-order/README.md")
    both = set(res["lockref-count"]) | set(res["atomic-count"])
    for rel in readmes:
        text = open(os.path.join(HERE, rel)).read()
        model = rel.split("/")[0] if "/" in rel else None
        own = set(res[model]) if model else both
        for name in set(re.findall(r"`([a-z0-9_*]+)`", text)):
            if CFG_NAME.match(name) and not fnmatch.filter(both, name):
                problem(rel, f"`{name}` is no configuration")
        for cfg, prop in re.findall(r"`([a-z0-9_]+)`:\s+`([A-Z][A-Za-z]+)`", text):
            if not CFG_NAME.match(cfg):
                continue
            src = res[model] if model and cfg in own else None
            if src is None:
                src = res["atomic-count"] if cfg in res["atomic-count"] else res["lockref-count"]
            if cfg not in src:
                problem(rel, f"`{cfg}`: `{prop}`: no such configuration")
            elif src[cfg][2] != prop:
                problem(rel, f"`{cfg}`: `{prop}`, RESULTS.txt has {src[cfg][2]}")
        # a test is named with DREF- anywhere, and without it next to the tests
        bare = "?" if rel in ("atomic-count/README.md", "atomic-count/litmus/README.md",
                              "atomic-count/litmus/freeze-order/README.md") else ""
        for name in set(re.findall(r"(?<![A-Za-z0-9_\"])(?:DREF-)" + bare
                                   + r"([ABDFHKLMPRSUW]\d[a-z]{0,2})(?![A-Za-z0-9_\"(])", text)):
            if name not in ids:
                problem(rel, f"{name} is no litmus test")


# what a layout sets, and what is no protection
NEUTRAL = {"K1", "K2", "K3", "K4", "K5", "K6", "Kinds", "START", "BITS", "BaseRefs", "TRACK_HIST", "GET",
           "NEG_POLICY"}


def constants(model, cfg):
    text = open(os.path.join(HERE, model, "tla", cfg + ".cfg")).read()
    body = text.split("CONSTANTS", 1)[1]
    body = re.split(r"^(?:INVARIANTS|PROPERTIES)", body, maxsplit=1, flags=re.M)[0]
    return dict(re.findall(r"^\s*(\w+) = (.*?)\s*$", body, re.M))


def invariants(model, cfg):
    text = open(os.path.join(HERE, model, "tla", cfg + ".cfg")).read()
    return set(re.split(r"^INVARIANTS", text, flags=re.M)[1].split()) - {"PROPERTIES", "Terminates"}


def check_shared(res):
    """The property table and the protection table of README.md."""
    path, where = os.path.join(HERE, "README.md"), "README.md"
    known = set()
    for m in MODELS:
        known |= invariants(m, "mix3") | {"Terminates"}
        # and the properties that only some configurations check
        for cfg in res[m]:
            if "INVARIANTS" in open(os.path.join(HERE, m, "tla", cfg + ".cfg")).read():
                known |= {i for i in invariants(m, cfg) if not i.startswith("No") or i in ("NoBalancedWarn",)}
    for col, m in enumerate(MODELS):
        named = set()
        for cells in table(path, "## Properties shared by the models\n", "Property"):
            if not cells[2 + col].startswith("("):
                named |= set(re.findall(r"`(\w+)`", cells[0]))
        checked = invariants(m, "mix3") - {"TypeOK", "ModelOK"} | {"Terminates"}
        if named != checked:
            problem(where, f"{m}: properties {sorted(named ^ checked)} are in the table or in mix3.cfg only")
        for cfg in res[m]:
            if cfg.startswith(("live_", "prio_")) and "Terminates" not in open(
                    os.path.join(HERE, m, "tla", cfg + ".cfg")).read().split("PROPERTIES")[-1]:
                problem(where, f"{m}: {cfg} doesn't check Terminates")
        base = constants(m, "mix3")
        changed = {}
        for cfg in res[m]:
            if cfg.startswith("witness_"):
                continue
            c = constants(m, cfg)
            changed[cfg] = {k for k in c if k not in NEUTRAL and c[k] != base.get(k)
                            and not (k in ("GET_ORDER", "PUT_ORDER") and c[k] == '"full"')}
        rows = table(path, "What each protection is", "Protection")
        covered = set()
        for cells in rows:
            cell = cells[1 + col]
            if cell.startswith("the same"):
                cell = cells[1]
            switches = set(re.findall(r"`([A-Z][A-Z_]+)`", cell)) & set(base)
            props = set(re.findall(r"`([A-Z][a-z][A-Za-z]+)`", cell)) & known
            if not switches:
                continue
            covered |= switches
            for sw in sorted(switches):
                if not any(sw in ch for ch in changed.values()):
                    problem(where, f"{m}: no configuration changes {sw}")
            only = [cfg for cfg, ch in changed.items() if ch and ch <= switches]
            got = {res[m][cfg][2] for cfg in only if res[m][cfg][1] == "violation"}
            if got != props:
                problem(where, f"{m}: {sorted(switches)}: the table says {sorted(props)}, "
                               f"the configurations {sorted(only)} violate {sorted(got)}")
        missing = {k for k in base if k not in NEUTRAL} - covered - {"PRIO", "SB"}
        if missing:
            problem(where, f"{m}: no row for {sorted(missing)}")


def check_tree():
    """tree/: one module for both counts, lr_* and at_* configurations."""
    res = results("tree")
    check_results("tree", res)
    where = "tree/tla/README.md"
    path = os.path.join(HERE, "tree", "tla", "README.md")
    seen = set()

    def one(cfg):
        seen.add(cfg)
        return res.get(cfg)

    for cells in table(path, "## Results", "Scenario"):
        name = cells[0].strip("`")
        for col, pre in ((3, "lr_"), (4, "at_")):
            r = one(pre + "fixed_" + name)
            if r is None or r[1] != "pass":
                problem(where, f"{pre}fixed_{name}: the table has it, RESULTS.txt has {r}")
            elif f"{r[3]:,}" != cells[col]:
                problem(where, f"{pre}fixed_{name}: {cells[col]} states in the table, {r[3]:,} in RESULTS.txt")
            live = one(pre + "live_" + name) if pre + "live_" + name in res else None
            if (cells[5] == "yes") != (live is not None and live[1] == "pass"):
                problem(where, f"{pre}live_{name}: the table says '{cells[5]}'")
    for first, prefix, words in (("Configuration", "", None),
                                 ("Case", "witness_", {"violation": "reached", "pass": "never"})):
        for cells in table(path, "## Results", first):
            name = prefix + cells[0].strip("`")
            for col, pre in ((3, "lr_"), (4, "at_")):
                r = one(pre + name)
                if r is None:
                    want = "-"
                elif words:
                    want = words[r[1]]
                else:
                    want = "passes" if r[1] == "pass" else f"`{r[2]}`"
                if cells[col] != want:
                    problem(where, f"{pre}{name}: the table says {cells[col]}, RESULTS.txt gives {want}")
            reached = [res[pre + name][2] for pre in ("lr_", "at_")
                       if pre + name in res and res[pre + name][1] == "violation"]
            if words and reached and cells[1].strip("`") not in reached:
                problem(where, f"{name}: the table names {cells[1]}")
    for cfg in sorted(set(res) - seen):
        problem(where, f"{cfg} is in no table")
    for rel in ("tree/README.md", "tree/tla/README.md"):
        text = open(os.path.join(HERE, rel)).read()
        for name in set(re.findall(r"`((?:lr_|at_)?(?:fixed|live|no|witness)_[a-z0-9_*]+)`", text)):
            pats = [name] if name[:3] in ("lr_", "at_") else ["lr_" + name, "at_" + name]
            if not any(fnmatch.filter(res, q) for q in pats):
                problem(rel, f"`{name}` is no configuration")
        for cfg, prop in re.findall(r"`((?:lr|at)_[a-z0-9_]+)`:\s+`([A-Z][A-Za-z]+)`", text):
            if cfg in res and res[cfg][2] != prop:
                problem(rel, f"`{cfg}`: `{prop}`, RESULTS.txt has {res[cfg][2]}")
    return len(res)


def main():
    res = {m: results(m) for m in MODELS}
    for m in MODELS:
        check_results(m, res[m])
        check_table(m, res[m])
    check_shared(res)
    lit = litmus_results()
    notrun = check_litmus(lit)
    nvar = check_freeze_order(lit)
    check_prose(res, lit)
    ntree = check_tree()
    for p in problems:
        print(p)
    n = {m: len(res[m]) for m in MODELS}
    pending = f" (not run yet: {', '.join(sorted(notrun))})" if notrun else ""
    print(f"readme: {n['lockref-count']} and {n['atomic-count']} configurations, {ntree} of the tree, "
          f"{len(lit)} litmus tests{pending} and {nvar} variants, {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
