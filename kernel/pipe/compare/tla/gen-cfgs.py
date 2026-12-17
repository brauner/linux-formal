#!/usr/bin/env python3
"""Generate the configurations of the three models, base/, series/ and
design/, each with MC_<layout>.tla extending its module (see README.md).

The layouts are those of kernel/pipe/unlocked-io (imported from its
gen-cfgs.py, so that the names and tasks are the same), those of
kernel/pipe/spinlock for the design, and MLAYOUTS below, the layouts of
kernel/pipe/mainline that unlocked-io doesn't have.  The configurations:

  check     the configurations of the focused model with every protection
            on, under their names there (series, design): same verdicts
  <layout>_safe   the invariants of PipeCommon, deadlock checked if the
                  layout ends
  <layout>_obs    OBS: prints the outcome of every terminal state
                  (outcomes.py collects them)
  <layout>_live   NoLostWakeup
  <layout>_alone_<task>  LiveSpecSF, Done_<task>, ALONE = task: only the
                  task's own environment steps all happen
  <layout>_done_<task>   LiveSpecSF, Done_<task>
  mainline  kernel/pipe/mainline's configurations under their names
"""
import importlib.util, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location(
    "uio", os.path.join(HERE, "..", "..", "unlocked-io", "tla", "gen-cfgs.py"))
uio = importlib.util.module_from_spec(spec)
spec.loader.exec_module(uio)

spec2 = importlib.util.spec_from_file_location(
    "spin", os.path.join(HERE, "..", "..", "spinlock", "tla", "gen-cfgs.py"))
spin = importlib.util.module_from_spec(spec2)
spec2.loader.exec_module(spin)

MODELS = {"base": "PipeBase", "series": "PipeSeries", "design": "PipeDesign",
          "seriesg1": "PipeSeries", "seriesg2": "PipeSeries",
          "seriesg1a": "PipeSeries", "seriesg2a": "PipeSeries",
          "seriesg1ax": "PipeSeries", "seriesg2ax": "PipeSeries", "seriesg2ac": "PipeSeries",
          "seriesg1ai": "PipeSeries", "seriesg2ai": "PipeSeries", "seriespre": "PipeSeries",
          "seriesr4": "PipeSeries", "seriesr3": "PipeSeries", "seriesr5": "PipeSeries",
          "seriesr6a": "PipeSeries", "seriesr6c": "PipeSeries", "seriesr6f": "PipeSeries",
          "seriesr6g": "PipeSeries", "seriesspin": "PipeSeries",
          "seriesspinf": "PipeSeries", "seriesspinb": "PipeSeries", "seriesspinx": "PipeSeries"}
# seriesg1, seriesg2: the series with the fixes of E1 (a read's wait for
# claimed data restarts on a signal) and C1 (the turn at a claimed tail),
# the turn kept for its owner when a claim ends (g1) or when the claimer's
# call ends (g2); every configuration, with the invariants of the turn.
# seriesg1a, seriesg2a: the same, and a sleeper that finds the tail claimed
# and nobody's turn leaves its wait to ask for it.
# seriesg1ax, seriesg2ax: those two with E1 decided on the last look of the
# wait; seriesg2ac: on pipe_claimed() after the wait; only the layouts with
# signals, where that is all they change.
SIGLAY = {"sigrd", "sigwr", "sigsp", "sigfl", "sighand", "eturn", "eturnz", "sigfrz",
          "lsigfrz", "teesig", "teefrz", "lteefrz", "aiord"}
TURNS = {"seriesg1": ("g1", False, "empty", None), "seriesg2": ("g2", False, "empty", None),
         "seriesg1a": ("g1", True, "empty", None), "seriesg2a": ("g2", True, "empty", None),
         "seriesg1ax": ("g1", True, "x", SIGLAY), "seriesg2ax": ("g2", True, "x", SIGLAY),
         "seriesg2ac": ("g2", True, "claimed", SIGLAY),
         "seriesg1ai": ("g1", True, "i", SIGLAY), "seriesg2ai": ("g2", True, "i", SIGLAY),
         # the series is the folded series, with G2, asking in the wait and E1
         # as implemented; seriespre keeps the series before the fixes
         "series": ("g2", True, "i", None), "seriespre": ("none", False, "none", None),
         # the series before r5 (->confirm() with the pipe lock held)
         "seriesr4": ("g2", True, "i", None),
         # the series before r4: no cond_resched() in a write's fault round
         "seriesr3": ("g2", True, "i", {"lockw", "lockr", "lockd"}),
         # the series before r6 (102d49454d35): r5 at eb98cefcc584
         "seriesr5": ("g2", True, "i", None),
         # the series is c0d1a8d852ea (r6 since 8edfb2003359); seriesr6a is r6 at 102d49454d35,
         # on the layouts that show what changed between them
         "seriesr6a": ("g2", True, "i", {"dry", "ldry", "nomem", "hsw", "lhsw", "mix", "rel",
                                         "lrel", "reld", "relz", "rel2", "relsig", "lrelsig"}),
         # r6 with the claim count set to what is left of the batch before a
         # release without the lock, in place of pipe_shrink_wait() taking no
         # more of it than the pipe holds; the layouts with such releases
         "seriesr6f": ("g2", True, "i", {"rel", "lrel", "reld", "relz", "rel2", "relsig",
                                         "lrelsig"}),
         # r6 with the pages of a write as at 1d8ea2b824be: its own and the
         # pool's looked at before the first buffer of a hold
         "seriesr6c": ("g2", True, "i", {"dry", "ldry", "nomem", "nomemm", "hsw", "lhsw",
                                         "dryen"}),
         # r6 with the EOF wakeup of a release gated on the mark
         "seriesr6g": ("g2", True, "i", {"rel", "lrel", "lrelt", "reld", "relz", "rel2",
                                         "relsig", "lrelsig"}),
         # the pipe lock a spinlock (seriesspin), taken in the order of
         # arrival (seriesspinf), with a bound on the buffers of a hold too,
         # as in pipes of more slots than it (seriesspinb); without SIGIO in
         # the wakeup an unclaim owes (seriesspinx)
         "seriesspin": ("g2", True, "i", None), "seriesspinf": ("g2", True, "i", None),
         "seriesspinb": ("g2", True, "i", None), "seriesspinx": ("g2", True, "i", None)}
SPINV = {"seriesspin", "seriesspinf", "seriesspinb", "seriesspinx"}
R5ON = {"series", "seriesr5", "seriesr6a", "seriesr6c", "seriesr6f", "seriesr6g"} | SPINV
R6ON = {"series", "seriesr6a", "seriesr6c", "seriesr6f", "seriesr6g"} | SPINV
# what differs from EXTRA, which has the values of the variants before the
# series: B2 (vmsplice() takes the pages that are there with the pipe
# locked) since 3db2cd439e7e; at c0d1a8d852ea a feed goes back to
# splice_from_pipe_next() after a release with the lock dropped, and
# nobody waits for the lock killably; then the wakeups owed until the
# unlock, coalesced, the next turn by name, turns in arrival order granted
# at the unlock with the turn in the waiter's own wait entry, and the head
# remembered in place of the byte caps, F_SETPIPE_SZ keeping head and tail
SERIES = dict(B2=True, KILLABLE=False, FEED_HANDBACK=True, DEFER=True, COALESCE=True,
              QUIET=True, TARGET=True, FIFO_TURN="unlock", TURN_ENTRY=True, RHEAD=True,
              REL_SLEEP=False,
              EMPTY_EOF=False,
              END_DEFER=True)
# the pipe lock as a spinlock on top of all of that
SPINLOCK = dict(SERIES, SLEEPLOCK=False, SPIN=True, HOLD_BYTES=1, HOLD_REL=1)
R6SW = {"seriesr6a": dict(POOL_DRY="publish", CLAIM_DROP="keep", VEC="maxu", EMPTY_EOF=False,
                          DROP_WAKE="none"),
        "seriesr6g": dict(DROP_WAKE="gated", B2=True),
        "seriesr6c": dict(POOL_DRY="check", B2=True),
        "series": dict(SERIES),
        # the lock taken in any order (a test-and-set lock, the pv qspinlock),
        # or in the order of arrival (the native qspinlock)
        "seriesspin": dict(SPINLOCK),
        "seriesspinf": dict(SPINLOCK, LOCK_FIFO=True),
        "seriesspinb": dict(SPINLOCK, HOLD_BUFS=1),
        "seriesspinx": dict(SPINLOCK, RDSIG=False),
        "seriesr6f": dict(CLAIM_DROP="fit", B2=True)}
VLAYOUTS = None
SHARED_INVS = ["TypeOK", "Integrity", "Accounting", "RoomWaiters", "Claims", "NoBad"]
LAYOUTS = dict(uio.LAYOUTS)
LAYOUTS_MAINLINE = None  # filled in below, once MLAYOUTS is defined
for _n, _l in spin.LAYOUTS.items():
    LAYOUTS.setdefault(_n, _l)
EXTRA = dict(FIX_NOFAULT_FIRST=True, NB_CLAIMED="eagain", SMALL_ONE_HOLD=False,
             LOCK_FIFO=False, OBS=False, ALONE="none", B2=False, SLEEPLOCK=True,
             CLAIM_TURN="none", E1_MODE="none", ASK_IN_WAIT=False, R5=False,
             SCHED=False, COND_RESCHED=True, R6=False, POOL_DRY="fault",
             CLAIM_DROP="clamp", VEC="ring", EMPTY_EOF=True, DROP_WAKE="eof",
             KILLABLE=True, DEFER=False, COALESCE=False, QUIET=False, TARGET=False,
             HOLD_BYTES=0, HOLD_BUFS=0, SPIN=False, SAW=False, RDSIG=True, QUIET_SIG=False,
             FEED_HANDBACK=False, HOLD_REL=0, FIFO_TURN="none", TW=False, RHEAD=False,
             TURN_ENTRY=False,
             REL_SLEEP=True,
             END_DEFER=False)
assert "FIX_NOFAULT_FIRST" not in uio.SWITCHES


def tla_val(v):
    return uio.tla_val(v)


def write_mc(d, mod, name, lay):
    text = []
    for line in open(os.devnull):
        pass
    tasks = lay["tasks"]
    lines = ["---------------------------- MODULE MC_%s ----------------------------" % name,
             "(* The %s layout for %s: %s. *)" % (name, mod, lay["desc"]),
             "(* Generated by gen-cfgs.py. *)",
             "EXTENDS %s" % mod, "",
             "TasksDef == {%s}" % ", ".join('"%s"' % t for t in tasks),
             "RoleDef == [t \\in TasksDef |->"]
    first = True
    for t, r in tasks.items():
        lines.append("    %s t = \"%s\" -> %s" % ("CASE" if first else "  []", t,
                                                    uio.role(r)[:-1]
                                                    + (", sig |-> %s, hs |-> %s, oe |-> %s, pkt |-> %s, "
                                                       "zb |-> %s, ce |-> %s, nm |-> %s, rs |-> %s, "
                                                       "mv |-> %s, rx |-> %s, cs |-> %s, pd |-> %s, "
                                                       "sm |-> %s, pt |-> %s, um |-> %s, rb |-> %s, "
                                                       "iou |-> %s]")
                                                    % (tla_val(r.get("sig", False)),
                                                       tla_val(r.get("hs", False)),
                                                       tla_val(r.get("oe", "none")),
                                                       tla_val(r.get("pkt", False)),
                                                       tla_val(r.get("zb", False)),
                                                       tla_val(r.get("ce", False)),
                                                       tla_val(r.get("nm", False)),
                                                       tla_val(r.get("rs", False)),
                                                       tla_val(r.get("mv", False)),
                                                       tla_val(r.get("rx", False)),
                                                       tla_val(r.get("cs", False)),
                                                       tla_val(r.get("pd", False)),
                                                       tla_val(r.get("sm", False)),
                                                       tla_val(r.get("pt", False)),
                                                       tla_val(r.get("um", False)),
                                                       tla_val(r.get("rb", 0)),
                                                       tla_val(r.get("iou", False)))))
        first = False
    lines[-1] += "]"
    lines.append("UnfairDef == {%s}" % ", ".join('"%s"' % u for u in lay.get("unfair", ["kill"])))
    lines.append("SlotsDef == %d" % lay["slots"])
    lines.append("TrackDef == %s" % tla_val(lay.get("track", True)))
    lines.append("TornDef == %s" % tla_val(lay.get("torn", False)))
    lines.append("ParityDef == %s" % tla_val("unfair" in lay))
    for t in tasks:
        lines.append("Done_%s == Done(\"%s\")" % (t, t))
        lines.append("NeverDone_%s == pc[\"%s\"] # \"done\"" % (t, t))
        lines.append("NoLostWakeup_%s == NoLostWakeupOf(\"%s\")" % (t, t))
    lines.append("=" * 77)
    with open(os.path.join(d, "MC_%s.tla" % name), "w") as f:
        f.write("\n".join(lines) + "\n")


def write_cfg(d, mod, name, c, extra):
    lay = LAYOUTS[c["layout"]]
    spec = c["spec"] or "Spec"
    lines = ["\\* generated by gen-cfgs.py: %s, expected: %s" % (mod, c["expect"])]
    if not c["deadlock"]:
        lines.append("\\* deadlock: ignore")
    lines += ["SPECIFICATION %s" % spec, "CONSTANTS",
              "  Tasks <- TasksDef", "  Role <- RoleDef", "  Unfair <- UnfairDef",
              "  Slots0 <- SlotsDef", "  Track <- TrackDef", "  Torn <- TornDef",
              "  Parity <- ParityDef" if spec.startswith("Live") else "  Parity = FALSE",
              "  PG = 2"]
    for s in uio.SWITCHES:
        lines.append("  %s = %s" % (s, tla_val(c["sw"].get(s, True))))
    for k, v in extra.items():
        if k == "SLEEPLOCK" and mod == "PipeDesign":
            v = False           # nothing sleeps under the spinlock
        lines.append("  %s = %s" % (k, tla_val(v)))
    if c["invs"]:
        lines.append("INVARIANTS " + " ".join(c["invs"]))
    if c["props"]:
        lines.append("PROPERTIES " + " ".join(c["props"]))
    with open(os.path.join(d, name + ".cfg"), "w") as f:
        f.write("\n".join(lines) + "\n")


def main():
    # gen-cfgs.py [model...]: only these
    only_models = set(sys.argv[1:])
    for model, mod in MODELS.items():
        if only_models and model not in only_models:
            continue
        d = os.path.join(HERE, model)
        os.makedirs(d, exist_ok=True)
        for f in os.listdir(d):
            if f.endswith(".cfg") or (f.startswith("MC_") and f.endswith(".tla")):
                os.remove(os.path.join(d, f))
        for link, target in [("PipeCommon.tla", "../PipeCommon.tla"),
                             (mod + ".tla", "../%s.tla" % mod),
                             ("check.sh", "../check.sh"), ("summarize.sh", "../summarize.sh"),
                             ("show-trace.py", "../show-trace.py"),
                             ("tla2tools.jar", "../tla2tools.jar")]:
            path = os.path.join(d, link)
            if not os.path.lexists(path):
                os.symlink(target, path)
        used = set()
        n = 0
        # check: the fixed configurations of the focused model, same names
        focused = {"series": uio, "seriesg1": uio, "seriesg2": uio,
                   "seriesg1a": uio, "seriesg2a": uio, "seriesg1ax": uio, "seriesg2ax": uio,
                   "seriesg2ac": uio, "seriesg1ai": uio, "seriesg2ai": uio, "seriespre": uio,
                   "seriesr4": uio, "seriesr3": uio, "seriesr5": uio, "seriesr6a": uio,
                   "seriesr6c": uio, "seriesr6f": uio, "seriesr6g": uio, "seriesspin": uio,
                   "seriesspinf": uio, "seriesspinb": uio, "seriesspinx": uio,
                   "design": spin}.get(model)
        if focused:
            for name, c in focused.CONFIGS.items():
                if c["fifo"] is not None or (c["layout"] in BIG and model not in BIGOK):
                    continue
                if any(not v for v in c["sw"].values()):
                    continue
                if name == "resize_witness_shrinkwaits" and R6SW.get(model, {}).get("HOLD_BUFS"):
                    # B7: a reservation holds HOLD_BUFS slots at most
                    c = dict(c, expect="pass: a reservation holds one slot at most, so a "
                                       "shrink to one slot never waits for one (B7)")
                extra = dict(EXTRA)
                if model == "design":
                    extra.update(NB_CLAIMED=c["d3"], SMALL_ONE_HOLD=c["small"],
                                 FIX_NOFAULT_FIRST=c["sw"].get("FIX_NOFAULT_FIRST", True))
                write_cfg(d, mod, name, c, extra)
                used.add(c["layout"])
                n += 1
        # the fairness of LiveSpec in the base model: CanStep()/CanEnv()
        if model == "base":
            for lay in ["two", "edge", "tee", "killd", "drain", "fill", "vmsf"]:
                c = dict(layout=lay, sw=FIXED, fifo=None, invs=["CanStepOK", "CanEnvOK"],
                         props=[], spec=None, deadlock=True,
                         expect="pass: CanStep() and CanEnv() hold exactly when TLC finds "
                                "the steps enabled")
                write_cfg(d, mod, lay + "_enabled", c, EXTRA)
                used.add(lay)
                n += 1
        # the comparison: the same configurations for every model
        for name, c in cmp_configs().items():
            write_cfg(d, mod, name, c, dict(EXTRA, OBS=c.get("obs", False),
                                            ALONE=c.get("alone", "none")))
            used.add(c["layout"])
            n += 1
        # row 31: watch queues
        for name, c in w_configs(mod).items():
            write_cfg(d, mod, name, c, dict(EXTRA, OBS=c.get("obs", False),
                                            ALONE=c.get("alone", "none")))
            used.add(c["layout"])
            n += 1
        # row 29: failed confirms, -ENOMEM
        for name, c in c_configs().items():
            write_cfg(d, mod, name, c, dict(EXTRA, OBS=c.get("obs", False)))
            used.add(c["layout"])
            n += 1
        # rows 1 and 30: packets, empty buffers
        for name, c in p_configs().items():
            write_cfg(d, mod, name, c, dict(EXTRA, OBS=c.get("obs", False),
                                            ALONE=c.get("alone", "none")))
            used.add(c["layout"])
            n += 1
        # row 3: FIFOs
        for name, c in o_configs().items():
            write_cfg(d, mod, name, c, dict(EXTRA, OBS=c.get("obs", False),
                                            ALONE=c.get("alone", "none")))
            used.add(c["layout"])
            n += 1
        # the sleeps with the pipe mutex held
        for name, c in h_configs().items():
            write_cfg(d, mod, name, c, dict(EXTRA, OBS=c.get("obs", False),
                                            ALONE=c.get("alone", "none")))
            used.add(c["layout"])
            n += 1
        # rows 21 and 23: F_GETPIPE_SZ, FIONREAD
        for name, c in q_configs().items():
            write_cfg(d, mod, name, c, dict(EXTRA, OBS=c.get("obs", False),
                                            ALONE=c.get("alone", "none")))
            used.add(c["layout"])
            n += 1
        # rows 11 and 14: /dev/fuse
        for name, c in fuse_configs().items():
            write_cfg(d, mod, name, c, dict(EXTRA, OBS=c.get("obs", False)))
            used.add(c["layout"])
            n += 1
        # row 28: signals
        for name, c in sig_configs().items():
            write_cfg(d, mod, name, c, dict(EXTRA, OBS=c.get("obs", False)))
            used.add(c["layout"])
            n += 1
        # kernel/pipe/mainline's configurations
        for name, c in mainline_configs(model).items():
            write_cfg(d, mod, name, c, dict(EXTRA, LOCK_FIFO=c["lock_fifo"]))
            used.add(c["layout"])
            n += 1
        # scheduling points
        if mod != "PipeDesign":
            for name, c in sched_configs().items():
                write_cfg(d, mod, name, c, dict(EXTRA, SCHED=True))
                used.add(c["layout"])
                n += 1
        # r5
        if mod != "PipeDesign":
            for name, c in r5_configs().items():
                write_cfg(d, mod, name, c, dict(EXTRA, OBS=c.get("obs", False),
                                                ALONE=c.get("alone", "none")))
                used.add(c["layout"])
                n += 1
        # r6
        for name, c in r6_configs(mod).items():
            if name in ("asyncho_safe", "lasync_live") and R6SW.get(model, {}).get("RDSIG") is False:
                # the control of Q7
                c = dict(c, expect="violation: without the SIGIO an unclaim owes, a reader "
                                   "turned away by a claim gets none (Q7)")
            write_cfg(d, mod, name, c, dict(EXTRA, OBS=c.get("obs", False),
                                            ALONE=c.get("alone", "none"),
                                            TW=c.get("tw", False)))
            used.add(c["layout"])
            n += 1
        for name, c in spin_configs(model).items():
            write_cfg(d, mod, name, c, dict(EXTRA, SAW=True))
            used.add(c["layout"])
            n += 1
        # E1 and C1: the signal layouts and the turn
        for name, c in e1c1_configs().items():
            write_cfg(d, mod, name, c, dict(EXTRA, OBS=c.get("obs", False),
                                            ALONE=c.get("alone", "none")))
            used.add(c["layout"])
            n += 1
        # EmptyNoClaim: every layout gets a check of it where no ->release()
        # sleeps, one that only has liveness configurations a safety-only
        # one; rel_relsleep is the control, with the sleeping ->release()
        noclaim = R6SW.get(model, {}).get("REL_SLEEP", True) is False
        if noclaim:
            have = os.listdir(d)
            for lay in sorted(used):
                if not any(f.startswith(lay + "_") and f.endswith(".cfg") and
                           "\nSPECIFICATION Spec\n" in open(os.path.join(d, f)).read()
                           for f in have):
                    write_cfg(d, mod, lay + "_noclaim",
                              dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK", "EmptyNoClaim"],
                                   props=[], spec=None, deadlock=False,
                                   expect="pass: an empty pipe has no claim"), EXTRA)
                    n += 1
            if "rel" in used:
                write_cfg(d, mod, "rel_relsleep",
                          dict(layout="rel", sw=FIXED, fifo=None, invs=["TypeOK", "EmptyNoClaim"],
                               props=[], spec=None, deadlock=False,
                               expect="violation: EmptyNoClaim, a ->release() that sleeps leaves "
                                      "the pipe empty with the claim on"), EXTRA)
                n += 1
        if model in TURNS:
            only = TURNS[model][3]
            if only:
                used &= only
                n = 0
            for f in sorted(os.listdir(d)):
                if not f.endswith(".cfg"):
                    continue
                path = os.path.join(d, f)
                if only and f.split("_")[0] not in only:
                    os.remove(path)
                    continue
                if only:
                    n += 1
                text = open(path).read()
                assert '  CLAIM_TURN = "none"' in text and '  E1_MODE = "none"' in text, f
                text = text.replace('  CLAIM_TURN = "none"', '  CLAIM_TURN = "%s"' % TURNS[model][0])
                text = text.replace('  E1_MODE = "none"', '  E1_MODE = "%s"' % TURNS[model][2])
                if model in R5ON:
                    text = text.replace("  R5 = FALSE", "  R5 = TRUE")
                if model in R6ON:
                    text = text.replace("  R6 = FALSE", "  R6 = TRUE")
                for k, v in R6SW.get(model, {}).items():
                    text, nsub = re.subn(r'(?m)^  %s = .*$' % k, '  %s = %s' % (k, tla_val(v)), text)
                    assert nsub == 1, (f, k)
                if f == "rel_relsleep.cfg":
                    text = text.replace("  REL_SLEEP = FALSE", "  REL_SLEEP = TRUE")
                    text = text.replace("  EMPTY_EOF = FALSE", "  EMPTY_EOF = TRUE")
                if model == "seriesr3":
                    text = text.replace("  COND_RESCHED = TRUE", "  COND_RESCHED = FALSE")
                if TURNS[model][1]:
                    text = text.replace("  ASK_IN_WAIT = FALSE", "  ASK_IN_WAIT = TRUE")
                fifo = R6SW.get(model, {}).get("FIFO_TURN", "none") != "none"
                entry = R6SW.get(model, {}).get("TURN_ENTRY", False)
                assert not entry or R6SW[model]["FIFO_TURN"] == "unlock", model
                text = "\n".join(l + " TurnHeld HandoffSane" + (" TurnQueued" if fifo else "")
                                 + (" GrantSane HandoffBacked" if entry else "")
                                 + (" EmptyNoClaim" if noclaim and " EmptyNoClaim" not in l else "")
                                 if l.startswith("INVARIANTS ") and " TypeOK" in " " + l[11:]
                                 else l for l in text.split("\n"))
                if fifo:
                    if re.search(r"(?m)^PROPERTIES ", text):
                        text = re.sub(r"(?m)^(PROPERTIES .*)$", r"\1 TurnOrder", text)
                    else:
                        text = text.rstrip("\n") + "\nPROPERTIES TurnOrder\n"
                open(path, "w").write(text)
        for name in used:
            write_mc(d, mod, name, LAYOUTS[name])
        print("%s: %d layouts, %d configurations" % (model, len(used), n))


FIXED = {s: True for s in uio.SWITCHES}
# Layouts whose liveness runs take long (three slots, four tasks): checked in
# the focused models only, and there only in the series and the spinlock
# on top of it, whose wakeups go out after the unlock, coalesced, and
# after holds of bounded length.
BIG = {"lepoll", "lpoll"}
BIGOK = {"series", "seriesspin", "seriesspinf", "seriesspinb"}


# The layouts of kernel/pipe/mainline that unlocked-io doesn't have, every step
# fair.  With the starve* layouts of unlocked-io they are mainline's twelve.
R = uio.R
SPLICE = R("f", 2, sock=True, loop=True)
MLAYOUTS = {
    "starvef": dict(
        desc="as starver, the splice() reads from a file that always has data: it "
             "fills the room it gets",
        slots=2, track=False, unfair=["kill"],
        tasks=dict(f1=R("f", 2, loop=True), r1=R("r", 2, loop=True), w1=R("w", 1))),
    "calmw": dict(
        desc="a read() of 1 unit in a loop until EOF; a write() of 3 units once; 2 slots",
        slots=2, track=False, unfair=["kill"], tasks=dict(r1=R("r", 1, ops=0), w1=R("w", 3))),
    "calmv": dict(
        desc="a read() of 1 unit in a loop until EOF; a vmsplice() of 3 units once; 2 slots",
        slots=2, track=False, unfair=["kill"], tasks=dict(r1=R("r", 1, ops=0), v1=R("v", 3))),
    "calmt": dict(
        desc="a read() of 1 unit in a loop until EOF; a tee() of 3 units once; 2 slots",
        slots=2, track=False, unfair=["kill"], tasks=dict(r1=R("r", 1, ops=0), t1=R("t", 3))),
    "calmwv": dict(
        desc="a read() of 1 unit in a loop until EOF; a write() of 2 units and a "
             "vmsplice() of 2 units, each once: two that sleep for room; 2 slots",
        slots=2, track=False, unfair=["kill"],
        tasks=dict(r1=R("r", 1, ops=0), w1=R("w", 2), v1=R("v", 2))),
    "pause": dict(
        desc="as starve, but the splice() stops after 2 calls; the reader reads until EOF",
        slots=2, track=False, unfair=["kill"],
        tasks=dict(f1=R("f", 2, sock=True, ops=2), r1=R("r", 1, ops=0), w1=R("w", 1))),
}
# Row 28 of the coverage: non-fatal signals without SA_RESTART.
def S(r):
    return dict(r, sig=True)
SIGLAYOUTS = {
    "sigrd": dict(
        desc="a write() of 3 units; a read() of 1 unit that may fault, once; a read() of 2 "
             "units until EOF that takes signals without SA_RESTART and reads again after "
             "-EINTR; 2 slots",
        slots=2, tasks=dict(w1=R("w", 3), r1=R("r", 1, ops=1, flt="slow"),
                            r2=S(R("r", 2, ops=0)))),
    "sigwr": dict(
        desc="two splice()s of 1 unit into the pipe from a socket with 1 unit, the second "
             "gets EOF; a write() of 2 units that takes signals; a read() of 1 unit until "
             "EOF; 2 slots",
        slots=2, tasks=dict(f1=R("f", 1, ops=2, src=1, sock=True), w1=S(R("w", 2)),
                            r1=R("r", 1, ops=0))),
    "sigsp": dict(
        desc="a write() of 3 units; a read() of 1 unit that may fault, once; a splice() of "
             "2 units out of the pipe until EOF that takes signals; 2 slots",
        slots=2, tasks=dict(w1=R("w", 3), r1=R("r", 1, ops=1, flt="slow"),
                            d1=S(R("d", 2, ops=0)))),
    "sigfl": dict(
        desc="a splice() of 2 units into the pipe from a file with 2 units that takes "
             "signals; a write() of 2 units that may fault; a read() of 1 unit until EOF; "
             "2 slots",
        slots=2, tasks=dict(f1=S(R("f", 2, src=2)), w1=R("w", 2, flt="slow"),
                            r1=R("r", 1, ops=0))),
}
MLAYOUTS.update(SIGLAYOUTS)

# Rows 11 and 14: splice() out of the pipe to /dev/fuse.
FUSELAYOUTS = {
    "fusew": dict(
        desc="a write() of three pages that waits for room; /dev/fuse takes 2 units out of "
             "the pipe whenever there are, in a loop (fuse_dev_splice_write()); 2 slots",
        slots=2, unfair=["kill"], tasks=dict(w1=R("w", 6), x1=R("x", 2, loop=True))),
    "fusec": dict(
        desc="a write() of 3 units; a read() of 1 unit that may fault, once; /dev/fuse "
             "takes 2 units out of the pipe once; 2 slots",
        slots=2, tasks=dict(w1=R("w", 3), r1=R("r", 1, ops=1, flt="slow"),
                            x1=R("x", 2))),
}
MLAYOUTS.update(FUSELAYOUTS)

# Rows 21 and 23: F_GETPIPE_SZ and FIONREAD.
QLAYOUTS = {
    "getsz": dict(
        desc="two splice()s of 1 unit into the pipe from a socket with 1 unit, which "
             "reserve all the room; F_GETPIPE_SZ once; a read() of 1 unit until EOF; 2 slots",
        slots=2, tasks=dict(f1=R("f", 1, ops=2, src=1, sock=True), g1=R("g", 0),
                            r1=R("r", 1, ops=0))),
    "fionrd": dict(
        desc="a write() of 2 units; a read() of 2 units that may fault, once; FIONREAD "
             "once; 2 slots",
        slots=2, tasks=dict(w1=R("w", 2), r1=R("r", 2, ops=1, flt="slow"), n1=R("n", 0))),
    "lquery": dict(
        desc="liveness: a splice() of 1 unit into the pipe from a socket with 1 unit; "
             "F_GETPIPE_SZ once; FIONREAD once; 2 slots",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(f1=R("f", 1, src=1, sock=True), g1=R("g", 0), n1=R("n", 0))),
}
MLAYOUTS.update(QLAYOUTS)

# The pipe mutex of mainline and the series held across a sleep that isn't a
# page fault or I/O: an allocation, ->confirm() of a page cache buffer,
# ->release() of an SMC buffer (lock_sock()), cond_resched() (SLEEPLOCK).
def H(r):
    return dict(r, hs=True)
HLAYOUTS = {
    "hsw": dict(
        desc="a write() of 2 units that may sleep with the pipe mutex held (an "
             "allocation); a write() of 1 unit; a read() of 1 unit until EOF; 2 slots",
        slots=2, tasks=dict(w1=H(R("w", 2)), w2=R("w", 1), r1=R("r", 1, ops=0))),
    "lhsw": dict(
        desc="liveness: as hsw, the sleep may never end",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(w1=H(R("w", 2)), w2=R("w", 1), r1=R("r", 1, ops=0))),
    "lhsr": dict(
        desc="liveness: a write() of 2 units; a read() of 1 unit, once, that may sleep "
             "with the pipe mutex held (->confirm(), ->release()); a read() of 1 unit "
             "until EOF; 2 slots",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(w1=R("w", 2), r1=H(R("r", 1, ops=1)), r2=R("r", 1, ops=0))),
}
MLAYOUTS.update(HLAYOUTS)

# Row 3: open() of a FIFO.
def O(oe, nb=False):
    return dict(R("o", 0, nb=nb), oe=oe)
OLAYOUTS = {
    "fifo": dict(
        desc="a blocking O_RDONLY open and a blocking O_WRONLY open of a FIFO that "
             "nobody holds yet: each waits for the other; 2 slots",
        slots=2, tasks=dict(o1=O("rd"), o2=O("wr"))),
    "fifonb": dict(
        desc="an O_WRONLY|O_NONBLOCK open (-ENXIO without a reader) and an "
             "O_RDONLY|O_NONBLOCK open of a FIFO that nobody holds yet; 2 slots",
        slots=2, tasks=dict(o1=O("wr", nb=True), o2=O("rd", nb=True))),
    "lfifo": dict(
        desc="liveness: an O_RDWR open of a FIFO next to a write() of 2 units that may "
             "fault and a read() of 1 unit until EOF; 2 slots",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(o1=O("rdwr"), w1=R("w", 2, flt="slow"), r1=R("r", 1, ops=0))),
}
MLAYOUTS.update(OLAYOUTS)

# Rows 1 and 30: packets, and a splice source that hands out an empty buffer.
def P(r):
    return dict(r, pkt=True)
def Z(r):
    return dict(r, zb=True)
PLAYOUTS = {
    "pkt": dict(
        desc="packet mode: a write() of 3 units (two packets) and a write() of 1 unit "
             "into a pipe opened O_DIRECT; a read() of 1 unit until EOF, which takes a "
             "packet whole; 2 slots",
        slots=2, tasks=dict(w1=P(R("w", 3)), w2=P(R("w", 1)), r1=R("r", 1, ops=0))),
    "pktf": dict(
        desc="packet mode: a write() of 3 units, a write() of 1 unit; a read() of 2 units "
             "until EOF that may fault (the batch of a packet is the packet); 2 slots",
        slots=2, tasks=dict(w1=P(R("w", 3)), w2=P(R("w", 1)),
                            r1=R("r", 2, ops=0, flt="slow"))),
    "zb": dict(
        desc="two splice()s of 1 unit into the pipe from a socket that may hand out an "
             "empty buffer as well; a write() of 1 unit; a read() of 2 units until EOF that "
             "may fault; 3 slots",
        slots=3, tasks=dict(f1=Z(R("f", 1, ops=2, src=2, sock=True)), w1=R("w", 1),
                            r1=R("r", 2, ops=0, flt="slow"))),
    "lzb": dict(
        desc="liveness: a splice() of 1 unit from a socket that may hand out an empty "
             "buffer; an O_NONBLOCK read() of 1 unit until EOF that waits with EPOLLET; "
             "3 slots",
        slots=3, track=False, unfair=uio.ENV,
        tasks=dict(f1=Z(R("f", 1, src=1, sock=True)),
                   r1=R("r", 1, ops=0, nb=True, ew="epoll"))),
}
MLAYOUTS.update(PLAYOUTS)

# Row 29: a ->confirm() that fails, an allocation that fails.
CLAYOUTS = {
    "cerr": dict(
        desc="a splice() of 2 units into the pipe from a file whose page may fail "
             "->confirm(); a write() of 1 unit; a read() of 2 units until EOF that may "
             "fault and gives up on -EIO; 3 slots",
        slots=3, tasks=dict(f1=dict(R("f", 2, src=2), ce=True), w1=R("w", 1),
                            r1=R("r", 2, ops=0, flt="slow"))),
    "nomem": dict(
        desc="a write() of 3 units whose page allocations may fail (gives up on "
             "-ENOMEM); a write() of 1 unit; a read() of 1 unit until EOF; 2 slots",
        slots=2, tasks=dict(w1=dict(R("w", 3), nm=True), w2=R("w", 1),
                            r1=R("r", 1, ops=0))),
    "nomemm": dict(
        desc="two write()s of 1 unit by one task, the second merges into the first's "
             "buffer; its allocations may fail (gives up on -ENOMEM) and its memory may "
             "need a page fault; FIONREAD once, which holds the read end and takes "
             "nothing; 2 slots",
        slots=2, tasks=dict(w1=dict(R("w", 1, ops=2, flt="slow"), nm=True), n1=R("n", 0))),
}
MLAYOUTS.update(CLAYOUTS)

# Row 31: a watch queue (write() is -EXDEV and splice() doesn't take its
# pipe, so a poster and readers).
WLAYOUTS = {
    "wq": dict(
        desc="a watch queue: 3 notifications of 1 unit, posted without the pipe lock (with "
             "it in the design); a read() of 2 units until EOF whose memory may need a page "
             "fault or be missing; a read() of 1 unit until EOF; 2 slots",
        slots=2, tasks=dict(y1=R("y", 1, ops=3), r1=R("r", 2, ops=0, flt="efault"),
                            r2=R("r", 1, ops=0))),
    "wqnb": dict(
        desc="a watch queue: 2 notifications of 2 units; a read() of 1 unit until EOF, "
             "which gives up on -ENOBUFS; a read() of 3 units until EOF that may fault; "
             "1 slot",
        slots=1, tasks=dict(y1=R("y", 2, ops=2), r1=R("r", 1, ops=0),
                            r2=R("r", 3, ops=0, flt="slow"))),
    "wqen": dict(
        desc="a watch queue with 2 notifications of 1 unit, the second lost unless a read "
             "came first; a read() of 1 unit whose memory may need a page fault or be "
             "missing; two read()s of 1 unit; 1 slot (small enough for CanStep() against "
             "ENABLED)",
        slots=1, tasks=dict(y1=R("y", 1, ops=2), r1=R("r", 1, flt="efault"),
                            r2=R("r", 1, ops=2))),
    "lwq": dict(
        desc="liveness: a watch queue with 2 notifications of 1 unit; two read()s of 1 "
             "unit until EOF that may fault; 1 slot",
        slots=1, track=False, unfair=uio.ENV,
        tasks=dict(y1=R("y", 1, ops=2), r1=R("r", 1, ops=0, flt="slow"),
                   r2=R("r", 1, ops=0, flt="slow"))),
}
MLAYOUTS.update(WLAYOUTS)

SLEEPER = {"starve": "w1", "starve3": "w1", "starver": "w1", "starvea": "w1",
           "starvev": "v1", "starvet": "t1", "starvef": "w1"}
CALM = {"calmw": ["w1", "r1"], "calmv": ["v1", "r1"], "calmt": ["t1", "r1"],
        "calmwv": ["w1", "v1", "r1"], "pause": ["w1", "f1", "r1"]}
LOCKS = {"wf": (False, "LiveSpec"), "sf": (False, "LiveSpecSF"), "fifo": (True, "LiveSpec")}


def mainline_configs(model):
    """kernel/pipe/mainline's configurations under their names there, but its
    witnesses (they name its places).  The verdicts must be the same."""
    out = {}
    def add(name, fifo, invs=(), props=(), spec=None, expect="pass", deadlock=None):
        out[name] = dict(layout=name.split("_")[0], sw=FIXED, fifo=None, lock_fifo=fifo,
                         invs=list(invs) or ["TypeOK"], props=list(props), spec=spec,
                         deadlock=(not props) if deadlock is None else deadlock,
                         expect=expect)
    for lay, s in SLEEPER.items():
        for what, (fifo, spec) in LOCKS.items():
            add("%s_%s" % (lay, what), fifo, props=["Done_%s" % s], spec=spec,
                expect="violation: F5, %s sleeps for room for ever next to the splice "
                       "loop (mainline: %s_%s)" % (s, lay, what))
        add(lay + "_safe", False, invs=SHARED_INVS, expect="pass: mainline %s_safe" % lay)
        add(lay + "_safefifo", True, invs=SHARED_INVS, expect="pass: mainline %s_safefifo" % lay)
        add(lay + "_nlw", False, props=["NoLostWakeup"], spec="LiveSpec",
            expect="pass: mainline %s_nlw" % lay)
    for lay, ts in CALM.items():
        for what, (fifo, spec) in LOCKS.items():
            add("%s_%s" % (lay, what), fifo, props=["Done_%s" % t for t in ts], spec=spec,
                expect="pass: everybody gets through (mainline: %s_%s)" % (lay, what))
        add(lay + "_safe", False, invs=SHARED_INVS, expect="pass: mainline %s_safe" % lay)
        add(lay + "_safefifo", True, invs=SHARED_INVS, expect="pass: mainline %s_safefifo" % lay)
        add(lay + "_nlw", False, props=["NoLostWakeup"], spec="LiveSpec",
            expect="pass: mainline %s_nlw" % lay)
    for lay in ["starvea", "starvev", "starvet", "calmwv"]:
        add(lay + "_enabled", False, invs=["CanStepOK", "CanEnvOK"], deadlock=True,
            expect="pass: CanStep() and CanEnv() hold exactly when TLC finds the steps enabled")
        add(lay + "_enabledfifo", True, invs=["CanStepOK", "CanEnvOK"], deadlock=True,
            expect="pass: the same with the FIFO lock")
    if model == "base":
        add("starvea_nosleeplocked", False, invs=["NoSleepLocked"],
            expect="violation: NoSleepLocked, the write() faults with the pipe mutex held")
        add("starve_nosleeplocked", False, invs=["NoSleepLocked"],
            expect="violation: NoSleepLocked, the splice reads its source with the pipe "
                   "mutex held")
        # mainline's witnesses that don't need its own places
        for name, inv, what, fifo in [
                ("starve_witness_waitsforlock", "NeverWaitsForLock", "a task waits for the pipe mutex", False),
                ("starve_witness_sleepsforroom", "NeverSleepsForRoom", "the write() sleeps for room", False),
                ("starve_witness_spliceread", "NeverSpliceRead", "the splice reads with the pipe locked", False),
                ("starve_witness_queued", "NeverQueued", "a task queues on the FIFO lock", True),
                ("starve_witness_donew1", "NeverDone_w1", "the write() gets through", False),
                ("starvea_witness_fault", "NeverHeldFault", "the write() faults with the pipe locked", False),
                ("starvea_witness_donew1", "NeverDone_w1", "the write() gets through", False),
                ("starvev_witness_donev1", "NeverDone_v1", "vmsplice() gets through", False),
                ("starvet_witness_donet1", "NeverDone_t1", "tee() gets through", False)]:
            add(name, fifo, invs=[inv], expect="violation: witness, %s (mainline: %s)" % (what, name))
    return out


# E1 and C1: what the fixes change (for every model, so that the diffs show
# it).  sighand: a read with signals behind a claim that takes all.
ELAYOUTS = {
    "sighand": dict(
        desc="a write() of 1 unit, then one more; a read() of 1 unit that may fault, "
             "once; a read() of 1 unit until EOF that takes signals without SA_RESTART "
             "and reads again after -EINTR; 2 slots",
        slots=2, tasks=dict(w1=R("w", 1, ops=2), r1=R("r", 1, ops=1, flt="slow"),
                            r2=S(R("r", 1, ops=0)))),
    "eturn": dict(
        desc="a write() of 2 units; a splice() of 1 unit out of the pipe, twice; a read() "
             "of 1 unit until EOF that takes signals and may be killed; 2 slots (small "
             "enough for CanStep() against ENABLED)",
        slots=2, tasks=dict(w1=R("w", 2), d1=R("d", 1, ops=2),
                            r1=dict(S(R("r", 1, ops=0)), kill=True))),
    "sigfrz": dict(
        desc="sighand with a stop or freeze in place of the signal: the read restarts on "
             "-ERESTARTSYS as well",
        slots=2, tasks=dict(w1=R("w", 1, ops=2), r1=R("r", 1, ops=1, flt="slow"),
                            r2=dict(S(R("r", 1, ops=0)), rs=True))),
    "lsigfrz": dict(
        desc="liveness: a write() of 1 unit, then one more; a read() of 1 unit that may "
             "fault, once; a read() of 1 unit until EOF that gets stop or freeze requests; "
             "2 slots",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(w1=R("w", 1, ops=2), r1=R("r", 1, ops=1, flt="slow"),
                   r2=dict(S(R("r", 1, ops=0)), rs=True))),
    # tee() and splice() from the pipe to another pipe, aio, io_uring
    "teec": dict(
        desc="liveness: a write() of 2 units; a splice() of 2 units out of the pipe until EOF "
             "that may fail and is retried at once; a tee() of 1 unit to another pipe; 2 slots",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(w1=R("w", 2), d1=R("d", 2, ops=0), k1=R("k", 1))),
    "p2pc": dict(
        desc="liveness: as teec with a splice() of 1 unit to another pipe in place of tee()",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(w1=R("w", 2), d1=R("d", 2, ops=0), k1=dict(R("k", 1), mv=True))),
    "teesig": dict(
        desc="a write() of 3 units; a read() of 1 unit that may fault, once; two tee()s of 1 "
             "unit to another pipe that take signals and may be killed; 2 slots",
        slots=2, tasks=dict(w1=R("w", 3), r1=R("r", 1, ops=1, flt="slow"),
                            k1=dict(S(R("k", 1, ops=2)), kill=True))),
    "teefrz": dict(
        desc="teesig with stops or freezes in place of the signals, a splice() to another "
             "pipe in place of tee(), and no kill",
        slots=2, tasks=dict(w1=R("w", 3), r1=R("r", 1, ops=1, flt="slow"),
                            k1=dict(S(R("k", 1, ops=2)), rs=True, mv=True))),
    "lteefrz": dict(
        desc="liveness: teefrz",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(w1=R("w", 3), r1=R("r", 1, ops=1, flt="slow"),
                   k1=dict(S(R("k", 1, ops=2)), rs=True, mv=True))),
    "aiord": dict(
        desc="a write() of 3 units; a read() of 1 unit that may fault, once; an aio read of 2 "
             "units until EOF that takes signals (restart codes complete it with -EINTR); "
             "2 slots",
        slots=2, tasks=dict(w1=R("w", 3), r1=R("r", 1, ops=1, flt="slow"),
                            r2=dict(S(R("r", 2, ops=0)), rx=True))),
    "iourc": dict(
        desc="liveness: a write() of 2 units; a splice() of 2 units out of the pipe until EOF "
             "that may fail and is retried at once; an io_uring read of 1 unit until EOF "
             "(IOCB_NOWAIT, then poll arming and a retry); 2 slots",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(w1=R("w", 2), d1=R("d", 2, ops=0), r1=R("r", 1, ops=0, nb=True, ew="poll"))),
    "lturn": dict(
        desc="liveness: a write() of a page for ever; a splice() of 1 unit out of the pipe "
             "for ever, whose ->write_iter() may take nothing; two read()s of 1 unit for "
             "ever; 2 slots",
        slots=2, track=False, unfair=["kill"],
        tasks=dict(w1=R("w", 2, loop=True), d1=R("d", 1, loop=True), r1=R("r", 1, loop=True),
                   r2=R("r", 1, loop=True))),
    "lturnk": dict(
        desc="two write()s of a page; a splice() of 1 unit out of the pipe until EOF; a "
             "read() of 1 unit until EOF that may be killed; a read() of 1 unit until EOF "
             "that takes signals without SA_RESTART and reads again after -EINTR; 2 slots",
        slots=2, tasks=dict(w1=R("w", 2, ops=2), d1=R("d", 1, ops=0),
                            r1=R("r", 1, ops=0, kill=True), r2=S(R("r", 1, ops=0)))),
    # in line behind a claim with a turn holder that claims nothing: a read
    # into memory that is there, tee(), F_SETPIPE_SZ, /dev/fuse
    "lturnn": dict(
        desc="two write()s of a page; a splice() of 1 unit out of the pipe until EOF whose "
             "->write_iter() may take nothing; two read()s of 1 unit into memory that is "
             "there; 2 slots",
        slots=2, tasks=dict(w1=R("w", 2, ops=2), d1=R("d", 1, ops=0), r1=R("r", 1),
                            r2=R("r", 1))),
    # the looping layouts with one slot: the same races, a state space TLC's
    # liveness check gets through
    "lturn1": dict(
        desc="liveness: as lturn with one slot and a write() of 1 unit",
        slots=1, track=False, unfair=["kill"],
        tasks=dict(w1=R("w", 1, loop=True), d1=R("d", 1, loop=True), r1=R("r", 1, loop=True),
                   r2=R("r", 1, loop=True))),
    "lpass31": dict(
        desc="liveness: as lpass3 with one slot and a write() of 1 unit",
        slots=1, track=False, unfair=["kill"],
        tasks=dict(w1=R("w", 1, loop=True), r1=R("r", 1, loop=True, flt="slow"),
                   r2=R("r", 1, loop=True, flt="slow"), r3=R("r", 1, loop=True))),
    "lpass3": dict(
        desc="liveness: a write() of a page for ever; two read()s of 1 unit for ever that "
             "may fault, which claim; a read() of 1 unit for ever into memory that is there, "
             "which sleeps for data; 2 slots",
        slots=2, track=False, unfair=["kill"],
        tasks=dict(w1=R("w", 2, loop=True), r1=R("r", 1, loop=True, flt="slow"),
                   r2=R("r", 1, loop=True, flt="slow"), r3=R("r", 1, loop=True))),
    "lturnn2": dict(
        desc="as lturnn, with a third read() of 1 unit into memory that is there, so that "
             "two are in line behind the first",
        slots=2, tasks=dict(w1=R("w", 2, ops=2), d1=R("d", 1, ops=0), r1=R("r", 1),
                            r2=R("r", 1), r3=R("r", 1))),
    "lturnt2": dict(
        desc="as lturnt, with a second read() of 1 unit into memory that is there",
        slots=2, tasks=dict(w1=R("w", 2, ops=2), d1=R("d", 1, ops=0), k1=R("k", 1),
                            r2=R("r", 1), r3=R("r", 1))),
    "lturnt": dict(
        desc="as lturnn, with a tee() of 1 unit in place of the first read()",
        slots=2, tasks=dict(w1=R("w", 2, ops=2), d1=R("d", 1, ops=0), k1=R("k", 1),
                            r2=R("r", 1))),
    "lturnz": dict(
        desc="as lturnn, with F_SETPIPE_SZ to 2 slots in place of the first read()",
        slots=2, tasks=dict(w1=R("w", 2, ops=2), d1=R("d", 1, ops=0), z1=R("z", 2),
                            r2=R("r", 1))),
    "lturnx": dict(
        desc="as lturnn, with /dev/fuse taking 1 unit in place of the first read()",
        slots=2, tasks=dict(w1=R("w", 2, ops=2), d1=R("d", 1, ops=0), x1=R("x", 1),
                            r2=R("r", 1))),
    "iourcb": dict(
        desc="liveness: as iourc, the io_uring read of a file that isn't O_NONBLOCK, without "
             "RWF_NOWAIT: a oneshot poll arm that issues the read again on every wakeup, and "
             "after 2 rounds of -EAGAIN (APOLL_MAX_RETRY) the read goes to io-wq and blocks",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(w1=R("w", 2), d1=R("d", 2, ops=0),
                   r1=dict(R("r", 1, ops=0, nb=True, ew="epoll"), rb=2, iou=True))),
    # r5: ->confirm() without the pipe lock
    "csrd": dict(
        desc="a splice() of 1 unit into the pipe from a file whose folio isn't uptodate "
             "(the confirm waits); a write() of 1 unit; a read() of 2 units until EOF; 3 slots",
        slots=3, tasks=dict(f1=dict(R("f", 1, src=1), cs=True), w1=R("w", 1),
                            r1=R("r", 2, ops=0))),
    "lcsw": dict(
        desc="liveness: a splice() of 1 unit into the pipe from a file whose folio isn't "
             "uptodate; a read() of 1 unit until EOF; a write() of 1 unit; 3 slots",
        slots=3, track=False, unfair=uio.ENV,
        tasks=dict(f1=dict(R("f", 1, src=1), cs=True), r1=R("r", 1, ops=0), w1=R("w", 1))),
    "csdir": dict(
        desc="a write() of 1 unit; a splice() of 1 unit into the pipe from a file whose "
             "confirm fails; a splice() of 2 units out of the pipe, twice; 3 slots",
        slots=3, tasks=dict(w1=R("w", 1), f1=dict(R("f", 1, src=1), ce=True),
                            d1=R("d", 2, ops=2))),
    "sigcs": dict(
        desc="a splice() of 2 units into the pipe from a file whose folio isn't uptodate; a "
             "read() of 1 unit, once; a read() of 2 units until EOF that takes signals; 3 slots",
        slots=3, tasks=dict(f1=dict(R("f", 2, src=2), cs=True), r1=R("r", 1, ops=1),
                            r2=S(R("r", 2, ops=0)))),
    "aiocs": dict(
        desc="sigcs with an aio read in place of the read that takes signals",
        slots=3, tasks=dict(f1=dict(R("f", 2, src=2), cs=True), r1=R("r", 1, ops=1),
                            r2=dict(S(R("r", 2, ops=0)), rx=True))),
    # scheduling points: a faulting write, read or splice next to a fast partner
    "lockw": dict(
        desc="a write() of 6 units whose memory may need page faults; a read() of 2 units "
             "until EOF; 2 slots",
        slots=2, tasks=dict(w1=R("w", 6, flt="slow"), r1=R("r", 2, ops=0))),
    "lockr": dict(
        desc="a read() of 6 units whose memory may need page faults, once; a write() of 6 "
             "units; 2 slots",
        slots=2, tasks=dict(r1=R("r", 6, ops=1, flt="slow"), w1=R("w", 6))),
    "lockd": dict(
        desc="a splice() of 6 units out of the pipe, once; a write() of 6 units; 2 slots",
        slots=2, tasks=dict(d1=R("d", 6, ops=1), w1=R("w", 6))),
    "eturnz": dict(
        desc="a write() of 2 units; a splice() of 1 unit out of the pipe, twice; "
             "F_SETPIPE_SZ to 1 slot that takes signals and may be killed; 2 slots",
        slots=2, tasks=dict(w1=R("w", 2), d1=R("d", 1, ops=2),
                            z1=dict(S(R("z", 1)), kill=True))),
}
MLAYOUTS.update(ELAYOUTS)


# r6: a write whose pages may run out in the pool (pd), and a splice() into
# the pipe from an SMC socket, whose buffers' ->release() may sleep (sm).
def PD(r):
    return dict(r, pd=True)
def SM(r):
    return dict(r, sm=True)
R6LAYOUTS = {
    "dry": dict(
        desc="a write() of two pages that fits, whose pages may run out in the pool; a "
             "write() of a page; a read() of 2 units until EOF; 3 slots",
        slots=3, tasks=dict(w1=PD(R("w", 4)), w2=R("w", 2), r1=R("r", 2, ops=0))),
    "ldry": dict(
        desc="liveness: as dry",
        slots=3, track=False, unfair=uio.ENV,
        tasks=dict(w1=PD(R("w", 4)), w2=R("w", 2), r1=R("r", 2, ops=0))),
    "rel": dict(
        desc="two splice()s of 1 unit into the pipe from an SMC socket with 2 units, whose "
             "buffers' ->release() may sleep; a write() of 1 unit; a read() of 2 units until "
             "EOF that may fault; 2 slots",
        slots=2, tasks=dict(f1=SM(R("f", 1, ops=2, src=2, sock=True)), w1=R("w", 1),
                            r1=R("r", 2, ops=0, flt="slow"))),
    "lrel": dict(
        desc="liveness: two splice()s of 1 unit into the pipe from an SMC socket; a read() "
             "of 2 units until EOF that may fault; an O_NONBLOCK read() of 1 unit until EOF "
             "that waits with EPOLLET; 2 slots",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(f1=SM(R("f", 1, ops=2, src=2, sock=True)),
                   r1=R("r", 2, ops=0, flt="slow"), r2=R("r", 1, ops=0, nb=True, ew="epoll"))),
    "reld": dict(
        desc="two splice()s of 1 unit into the pipe from an SMC socket with 2 units; a "
             "write() of 1 unit; a splice() of 2 units out of the pipe until EOF; 2 slots",
        slots=2, tasks=dict(f1=SM(R("f", 1, ops=2, src=2, sock=True)), w1=R("w", 1),
                            d1=R("d", 2, ops=0))),
    "rel2": dict(
        desc="three splice()s of 1 unit into the pipe from an SMC socket with 3 units; two "
             "read()s until EOF that may fault, of 2 units and of 1 unit; 2 slots",
        slots=2, tasks=dict(f1=SM(R("f", 1, ops=3, src=3, sock=True)),
                            r1=R("r", 2, ops=0, flt="slow"), r2=R("r", 1, ops=0, flt="slow"))),
    "relsig": dict(
        desc="two splice()s of 1 unit into the pipe from an SMC socket with 2 units; a "
             "read() of 2 units until EOF that may fault; a read() of 1 unit until EOF "
             "that takes signals without SA_RESTART and reads again after -EINTR; 2 slots",
        slots=2, tasks=dict(f1=SM(R("f", 1, ops=2, src=2, sock=True)),
                            r1=R("r", 2, ops=0, flt="slow"), r2=S(R("r", 1, ops=0)))),
    "lrelt": dict(
        desc="liveness: as lrel, with the pipe_poll() of the EPOLLET reader in two steps "
             "(head and tail, then the claim and the writers)",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(f1=SM(R("f", 1, ops=2, src=2, sock=True)),
                   r1=R("r", 2, ops=0, flt="slow"),
                   r2=dict(R("r", 1, ops=0, nb=True, ew="epoll"), pt=True))),
    "lrelsig": dict(
        desc="liveness: as relsig",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(f1=SM(R("f", 1, ops=2, src=2, sock=True)),
                   r1=R("r", 2, ops=0, flt="slow"), r2=S(R("r", 1, ops=0)))),
    # small enough for CanStep() against ENABLED
    "relen": dict(
        desc="a splice() of 1 unit into the pipe from an SMC socket with 1 unit; a read() "
             "of 1 unit that may fault; an O_NONBLOCK read() of 1 unit that waits with "
             "EPOLLET, whose pipe_poll() is two steps; 1 slot",
        slots=1, tasks=dict(f1=SM(R("f", 1, src=1, sock=True)), r1=R("r", 1, flt="slow"),
                            r2=dict(R("r", 1, nb=True, ew="epoll"), pt=True))),
    "dryen": dict(
        desc="a write() of a page whose pool may be dry; a read() of 2 units, once; 2 slots",
        slots=2, tasks=dict(w1=PD(R("w", 2)), r1=R("r", 2))),
    "lasync": dict(
        desc="liveness: two write()s of a page; a read() of 2 units until EOF that may "
             "fault; an O_NONBLOCK read() of 1 unit until EOF with O_ASYNC that waits for "
             "SIGIO; 2 slots",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(w1=R("w", 2, ops=2), r1=R("r", 2, ops=0, flt="slow"),
                   r2=R("r", 1, ops=0, nb=True, ew="sigio"))),
    "asyncho": dict(
        desc="a write() of two pages; a read() of 1 unit and a read() of 2 units that may "
             "fault; an O_NONBLOCK read() of 1 unit with O_ASYNC that waits for SIGIO after "
             "-EAGAIN; 2 slots",
        slots=2, tasks=dict(w1=R("w", 4), r1=R("r", 1, flt="slow"), r2=R("r", 2, flt="slow"),
                            r3=R("r", 1, nb=True, ew="sigio"))),
    "feedrel": dict(
        desc="two splice()s of 1 unit into the pipe from an SMC socket with 2 units; a "
             "splice() of 2 units to /dev/null; a read() of 1 unit that may fault; 2 slots",
        slots=2, tasks=dict(f1=SM(R("f", 1, ops=2, src=2, sock=True)), s1=R("s", 2),
                            r1=R("r", 1, flt="slow"))),
    "feedrelu": dict(
        desc="as feedrel, with a vmsplice() of 2 units to memory that doesn't fault in "
             "place of the splice() to /dev/null",
        slots=2, tasks=dict(f1=SM(R("f", 1, ops=2, src=2, sock=True)),
                            s1=dict(R("s", 2), um=True), r1=R("r", 1, flt="slow"))),
    # the head a call remembers: merges into its last buffer, writes after it,
    # resizes while it let go of the lock
    "rhm": dict(
        desc="three write()s of 1 unit, which merge into the last buffer where they can; a "
             "read() of 4 units that may fault; 2 slots",
        slots=2, tasks=dict(w1=R("w", 1, ops=3), r1=R("r", 4, flt="slow"))),
    "rhd": dict(
        desc="three write()s of 1 unit; a splice() of 4 units out of the pipe, whose "
             "->write_iter() may take some; 2 slots",
        slots=2, tasks=dict(w1=R("w", 1, ops=3), d1=R("d", 4))),
    "rhu": dict(
        desc="two splice()s of 1 unit into the pipe from an SMC socket; two write()s of 1 "
             "unit; a vmsplice() of 4 units to memory; 2 slots",
        slots=2, tasks=dict(f1=SM(R("f", 1, ops=2, src=2, sock=True)), w1=R("w", 1, ops=2),
                            s1=dict(R("s", 4), um=True))),
    "rhz1": dict(
        desc="two write()s of a page; a read() of 4 units that may fault; F_SETPIPE_SZ to 3 "
             "slots; 2 slots",
        slots=2, tasks=dict(w1=R("w", 2, ops=2), r1=R("r", 4, flt="slow"), z1=R("z", 3))),
    "rhz2": dict(
        desc="as rhz1 with F_SETPIPE_SZ to 1 slot",
        slots=2, tasks=dict(w1=R("w", 2, ops=2), r1=R("r", 4, flt="slow"), z1=R("z", 1))),
    "lfeedrel": dict(
        desc="liveness: as feedrel, the splice() to /dev/null and the read() until EOF",
        slots=2, track=False, unfair=uio.ENV,
        tasks=dict(f1=SM(R("f", 1, ops=2, src=2, sock=True)), s1=R("s", 2, ops=0),
                   r1=R("r", 1, ops=0, flt="slow"))),
    "relz": dict(
        desc="three splice()s of 1 unit into the pipe from an SMC socket with 3 units, which "
             "reserve all the room; a read() of 2 units until EOF that may fault; "
             "F_SETPIPE_SZ to 1 slot; 2 slots",
        slots=2, tasks=dict(f1=SM(R("f", 1, ops=3, src=3, sock=True)),
                            r1=R("r", 2, ops=0, flt="slow"), z1=R("z", 1))),
}
MLAYOUTS.update(R6LAYOUTS)


def spin_configs(model):
    """The owed wakeups: witnesses that the coalesce, the quiet hand-over, the
    turn woken by name and a later wakeup of a coalesced mark are reached."""
    sw = R6SW.get(model, {})
    out = {}
    def wit(lay, inv, what):
        out["%s_witness_%s" % (lay, inv[5:].lower())] = dict(
            layout=lay, sw=FIXED, fifo=None, invs=["TypeOK", inv], props=[], spec=None,
            deadlock=False, expect="violation: witness, " + what)
    if sw.get("COALESCE"):
        wit("lclaim", "NeverCoalesce", "the splice claims the tail again after a short write "
            "and the wakeup of the reader goes")
        wit("lclaim", "NeverRewake", "after that, the end of the claim wakes the reader")
    if sw.get("QUIET") and sw.get("TARGET"):
        if sw.get("FIFO_TURN", "none") != "unlock":
            wit("eturn", "NeverQuiet", "the splice hands the tail over and only the reader whose "
                "turn it is is woken")
        else:
            # the tail is handed over at the unlock, which wakes the next turn
            # by name in place of the owed wakeup itself
            out["eturn_witness_quiet"] = dict(
                layout="eturn", sw=FIXED, fifo=None, invs=["TypeOK", "NeverQuiet"], props=[],
                spec=None, deadlock=False,
                expect="pass: the tail is handed over at the unlock, which wakes the next turn "
                       "by name in place of the owed wakeup, so QUIET has nothing to do")
    if sw.get("TARGET"):
        wit("eturn", "NeverTurnWake", "the reader whose turn it is is woken by name")
    if sw.get("FIFO_TURN", "none") != "none":
        for lay in ["lturnn", "lturnt", "lturnz", "lturnx"]:
            out[lay + "_witness_turnrace"] = dict(
                layout=lay, sw=FIXED, fifo=None, invs=["TypeOK", "NeverTurnRace"], props=[],
                spec=None, deadlock=False,
                expect="compare: a turn holder that claims nothing ends its turn with data "
                       "left and the whole line woken, which races (has to fail at the call "
                       "sites, has to pass at the unlock)")
    if sw.get("RHEAD"):
        for lay in ["rhm", "rhd", "rhu", "rhz1"]:
            if lay == "rhu" and sw.get("REL_SLEEP", True) is False and not sw.get("HOLD_REL"):
                # the cap stop needs a lock drop in the middle of a feed
                out["rhu_witness_capstop"] = dict(
                    layout="rhu", sw=FIXED, fifo=None, invs=["TypeOK", "NeverCapStop"], props=[],
                    spec=None, deadlock=False,
                    expect="pass: the cap stop needs a lock drop in the middle of a feed, and "
                           "there is none without a sleeping release and with HOLD_REL 0; "
                           "it is reached with HOLD_REL and in rhm, rhd and rhz1")
                continue
            wit(lay, "NeverCapStop", "the call stops at the head it remembered while the pipe "
                "has data after it")
    if sw.get("HOLD_BUFS"):
        wit("dry", "NeverBoundSplit", "a write of two pages that fits reserves one slot a "
            "round (root-sized pipes)")
        wit("dry", "NeverBoundSeen", "a reader takes the first page of it before the second "
            "is in")
    return out


def r6_configs(mod):
    """r6: the pool of a write that runs dry, ->release() without the lock."""
    out = {}
    own = ["ClaimOwned"] if mod == "PipeSeries" else []
    for lay in ["dry", "rel", "reld", "relz", "rel2", "relsig"]:
        base = dict(layout=lay, sw=FIXED, fifo=None)
        out[lay + "_safe"] = dict(base, invs=SHARED_INVS + (own if lay != "dry" else []),
                                  props=[], spec=None, deadlock=True,
                                  expect="pass: the invariants, no deadlock")
        out[lay + "_obs"] = dict(base, invs=["TypeOK"], props=[], spec=None, deadlock=False,
                                 obs=True, expect="pass: prints the outcomes")
    for lay in ["dry", "nomem", "hsw"]:
        out[lay + "_whole"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK", "WholeWrite"],
                                   props=[], spec=None, deadlock=False,
                                   expect="compare: a write that fits goes in whole")
    # what an empty vector does (eof-with-data) left out
    for lay in ["reld", "relz", "mix"]:
        out[lay + "_rel"] = dict(layout=lay, sw=FIXED, fifo=None,
                                 invs=SHARED_INVS[:-1] + ["NoOtherBad"] + own, props=[], spec=None,
                                 deadlock=False,
                                 expect="compare: the invariants but for eof-with-data")
    if mod in ("PipeSeries", "PipeBase"):
        # the race for new data: a write, a splice() out of the pipe and two
        # reads for ever; does every read that is in a call end it?
        for lay in ["lturn1", "lturn"]:
            out[lay + "_reads"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"],
                                       props=["ReadsEnd"], spec="LiveSpec", deadlock=False,
                                       expect="compare: a read that is in a call ends it, "
                                              "next to a claimer that comes back for ever")
            # with every step strongly fair, so that no unfair lock is the reason
            out[lay + "_readssf"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"],
                                         props=["ReadsEnd"], spec="LiveSpecSF", deadlock=False,
                                         expect="compare: a read that is in a call ends it, "
                                                "next to a claimer that comes back for ever, "
                                                "with a fair lock")
    if mod == "PipeSeries":
        # turns: whether every sleeper for a claimed tail gets its turn
        out["lturn_served"] = dict(layout="lturn", sw=FIXED, fifo=None, invs=["TypeOK"],
                                   props=["TurnServed"], spec="LiveSpec", deadlock=False,
                                   tw=True,
                                   expect="compare: every sleeper for a claimed tail gets "
                                          "through or gets its turn")
        for lay in ["lturnn", "lturnt", "lturnz", "lturnx", "lturnn2", "lturnt2"]:
            out[lay + "_safe"] = dict(layout=lay, sw=FIXED, fifo=None,
                                      invs=SHARED_INVS + own, props=[], spec=None,
                                      deadlock=True,
                                      expect="compare: the invariants, turn-overtake among them: "
                                             "nobody takes the tail ahead of the first in line")
        for lay in ["lturnn"]:
            out[lay + "_served"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"],
                                        props=["TurnServed"], spec="LiveSpec", deadlock=False,
                                        tw=True,
                                        expect="compare: every sleeper for a claimed tail gets "
                                               "through or gets its turn")
            out[lay + "_live"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"],
                                      props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                                      expect="pass: comparison")
        out["lpass3_live"] = dict(layout="lpass3", sw=FIXED, fifo=None, invs=["TypeOK"],
                                  props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                                  expect="compare: a sleeper for data gets woken, and so in "
                                         "line, while two readers pass the tail on")
        # the same, one task at a time: each run's liveness graph is the
        # part of the whole one that task's NoLostWakeup needs
        for tk in LAYOUTS["lpass3"]["tasks"]:
            out["lpass3_live_" + tk] = dict(layout="lpass3", sw=FIXED, fifo=None, invs=["TypeOK"],
                                            props=["NoLostWakeup_" + tk], spec="LiveSpec",
                                            deadlock=False,
                                            expect="compare: NoLostWakeup of %s in lpass3" % tk)
        for lay in ["rhm", "rhd", "rhu", "rhz1", "rhz2"]:
            out[lay + "_safe"] = dict(layout=lay, sw=FIXED, fifo=None, invs=SHARED_INVS + own,
                                      props=[], spec=None, deadlock=True,
                                      expect="pass: the invariants, cap-overrun among them: a "
                                             "call takes no buffer past the head it remembered")
        for lay in ["rhm", "rhd", "rhu"]:
            out[lay + "_obs"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"], props=[],
                                     spec=None, deadlock=False, obs=True,
                                     expect="pass: prints the outcomes")
        out["lturn1_served"] = dict(layout="lturn1", sw=FIXED, fifo=None, invs=["TypeOK"],
                                    props=["TurnServed"], spec="LiveSpec", deadlock=False,
                                    tw=True,
                                    expect="compare: every sleeper for a claimed tail gets "
                                           "through or gets its turn")
        # CanStep() against ENABLED split by the kind of step: all kinds but
        # the locked steps in one configuration, the locked steps in another
        for lay in ["two", "eturn", "eturnz", "tee", "killd", "killw", "feedrel", "resizec",
                    "relen", "dryen"]:
            out[lay + "_enk"] = dict(layout=lay, sw=FIXED, fifo=None,
                                     invs=["CanStepOKWait", "CanStepOKPost", "CanStepOKLeave",
                                           "CanStepOKRest", "CanEnvOK"],
                                     props=[], spec=None, deadlock=True,
                                     expect="pass: CanStep() and CanEnv() hold exactly when TLC "
                                            "finds the steps enabled, but for the locked steps")
            out[lay + "_enl"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["CanStepOKLock"],
                                     props=[], spec=None, deadlock=True,
                                     expect="pass: CanStep() holds exactly when TLC finds a "
                                            "locked step enabled")
        out["lturn1_servedall"] = dict(layout="lturn1", sw=FIXED, fifo=None, invs=["TypeOK"],
                                       props=["TurnServedAll"], spec="LiveSpec", deadlock=False,
                                       tw=True,
                                       expect="compare: every sleeper in line gets through or "
                                              "gets its turn, also across an empty pipe")
        out["lturn1_live"] = dict(layout="lturn1", sw=FIXED, fifo=None, invs=["TypeOK"],
                                  props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                                  expect="pass: comparison")
        out["lpass31_live"] = dict(layout="lpass31", sw=FIXED, fifo=None, invs=["TypeOK"],
                                   props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                                   expect="pass: comparison")
        out["lpass31_data"] = dict(layout="lpass31", sw=FIXED, fifo=None, invs=["TypeOK"],
                                   props=["DataServed"], spec="LiveSpec", deadlock=False,
                                   expect="compare: a sleeper for data is woken while two "
                                          "readers pass the tail on")
        out["lpass3_data"] = dict(layout="lpass3", sw=FIXED, fifo=None, invs=["TypeOK"],
                                  props=["DataServed"], spec="LiveSpec", deadlock=False,
                                  expect="compare: a sleeper for data is woken while two "
                                         "readers pass the tail on")
        out["lturn_live"] = dict(layout="lturn", sw=FIXED, fifo=None, invs=["TypeOK"],
                                 props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                                 expect="pass: comparison")
        out["lturnk_safe"] = dict(layout="lturnk", sw=FIXED, fifo=None,
                                  invs=SHARED_INVS + own, props=[], spec=None, deadlock=True,
                                  expect="pass: the invariants, no deadlock")
        out["lturnk_obs"] = dict(layout="lturnk", sw=FIXED, fifo=None, invs=["TypeOK"],
                                 props=[], spec=None, deadlock=False, obs=True,
                                 expect="pass: prints the outcomes")
        out["lturnk_live"] = dict(layout="lturnk", sw=FIXED, fifo=None, invs=["TypeOK"],
                                  props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                                  expect="pass: comparison")
        out["lturnk_served"] = dict(layout="lturnk", sw=FIXED, fifo=None, invs=["TypeOK"],
                                    props=["TurnServed"], spec="LiveSpec", deadlock=False,
                                    tw=True,
                                    expect="compare: every sleeper for a claimed tail gets "
                                           "through or gets its turn, a kill or a signal "
                                           "next to the turn")
        # C2 with io_uring's bound on the poll arms of a read (rb)
        out["iourcb_live"] = dict(layout="iourcb", sw=FIXED, fifo=None, invs=["TypeOK"],
                                  props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                                  expect="pass: comparison")
        out["iourcb_c1"] = dict(layout="iourcb", sw=FIXED, fifo=None, invs=["TypeOK"],
                                props=["Done_r1"], spec="LiveSpecSF", deadlock=False, alone="d1",
                                expect="compare: C2, the io_uring read gets through next to "
                                       "d1 once it blocks in io-wq and asks for the turn")
        for lay in ["feedrel", "feedrelu"]:
            out[lay + "_safe"] = dict(layout=lay, sw=FIXED, fifo=None, invs=SHARED_INVS + own,
                                      props=[], spec=None, deadlock=True,
                                      expect="compare: a feed that releases with the lock "
                                             "dropped takes no buffer someone claimed meanwhile")
            out[lay + "_obs"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"], props=[],
                                     spec=None, deadlock=False, obs=True,
                                     expect="pass: prints the outcomes")
        out["feedrel_enabled"] = dict(layout="feedrel", sw=FIXED, fifo=None,
                                      invs=["CanStepOK", "CanEnvOK"], props=[], spec=None,
                                      deadlock=True,
                                      expect="pass: CanStep() and CanEnv() hold exactly when "
                                             "TLC finds the steps enabled")
        out["lfeedrel_live"] = dict(layout="lfeedrel", sw=FIXED, fifo=None, invs=["TypeOK"],
                                    props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                                    expect="pass: comparison")
        out["asyncho_safe"] = dict(layout="asyncho", sw=FIXED, fifo=None,
                                   invs=SHARED_INVS + own, props=[], spec=None, deadlock=True,
                                   expect="pass: the invariants, sigio-lost among them: a "
                                          "reader turned away by a claim gets SIGIO when "
                                          "the claim ends with data left")
        for lay in ["relen", "dryen"]:
            out[lay + "_enabled"] = dict(layout=lay, sw=FIXED, fifo=None,
                                         invs=["CanStepOK", "CanEnvOK"], props=[], spec=None,
                                         deadlock=True,
                                         expect="pass: CanStep() and CanEnv() hold exactly when "
                                                "TLC finds the steps enabled")
        out["dry_witness_torn"] = dict(layout="dry", sw=FIXED, fifo=None, invs=["NeverWriteTorn"],
                                       props=[], spec=None, deadlock=False,
                                       expect="compare: witness, a write that fits drops the "
                                              "lock with a part of it in the pipe")
    out["relsig_e1"] = dict(layout="relsig", sw=FIXED, fifo=None, invs=["TypeOK"],
                            props=["EintrOnlyEmpty"], spec=None, deadlock=False,
                            expect="compare: -EINTR only from an empty pipe")
    out["lrelsig_served"] = dict(layout="lrelsig", sw=FIXED, fifo=None, invs=["TypeOK"],
                                 props=["SigServed"], spec="LiveSpecSF", deadlock=False,
                                 alone="r2",
                                 expect="compare: a signal of the reader is served while the "
                                        "others may stall")
    for lay, tasks in [("ldry", ["w1", "w2", "r1"]), ("lrel", ["f1", "r1", "r2"]),
                       ("lrelt", []), ("lrelsig", ["r2"]), ("lasync", [])]:
        out[lay + "_live"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"],
                                  props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                                  expect="pass: comparison")
        for t in tasks:
            out["%s_alone_%s" % (lay, t)] = dict(
                layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"], props=["Done_%s" % t],
                spec="LiveSpecSF", deadlock=False, alone=t,
                expect="compare: whether a stall of the others keeps the task from ending")
    return out


R5LAY = {"csrd", "lcsw", "csdir", "sigcs", "aiocs"}


def sched_configs():
    """Scheduling points (SCHED)."""
    out = {}
    for lay, inv in [("lockw", "WriteSched"), ("lockr", "ReadSched"), ("lockd", "SpliceSched")]:
        out[lay + "_sched"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK", inv],
                                   props=[], spec=None, deadlock=False, sched=True,
                                   expect="compare: %s" % inv)
    return out


def r5_configs():
    """r5: ->confirm() without the pipe lock (not for the design)."""
    out = {}
    for lay in ["csrd", "csdir", "sigcs", "aiocs"]:
        base = dict(layout=lay, sw=FIXED, fifo=None)
        out[lay + "_safe"] = dict(base, invs=SHARED_INVS, props=[], spec=None,
                                  deadlock=True, expect="pass: the invariants, no deadlock")
        out[lay + "_obs"] = dict(base, invs=["TypeOK"], props=[], spec=None,
                                 deadlock=False, obs=True, expect="pass: prints the outcomes")
    for lay in ["sigcs", "aiocs"]:
        out[lay + "_e1"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"],
                                props=["EintrOnlyEmpty"], spec=None, deadlock=False,
                                expect="compare: -EINTR only from an empty pipe")
    out["csdir_first"] = dict(layout="csdir", sw=FIXED, fifo=None, invs=["TypeOK"],
                              props=["ConfFailAtTail"], spec=None, deadlock=False,
                              expect="compare: a failed confirm ends a splice only at the tail")
    out["lcsw_live"] = dict(layout="lcsw", sw=FIXED, fifo=None, invs=["TypeOK"],
                            props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                            expect="pass: comparison")
    for t in ["w1", "r1", "f1"]:
        out["lcsw_alone_" + t] = dict(layout="lcsw", sw=FIXED, fifo=None, invs=["TypeOK"],
                                      props=["Done_" + t], spec="LiveSpecSF", deadlock=False,
                                      alone=t, expect="compare: whether a stall of the others "
                                                      "keeps the task from ending")
    return out


def e1c1_configs():
    """E1 and C1: the property of E1, its remaining difference, the turn."""
    out = {}
    out["sigrd_e1"] = dict(layout="sigrd", sw=FIXED, fifo=None, invs=["TypeOK"],
                           props=["EintrOnlyEmpty"], spec=None, deadlock=False,
                           expect="compare: a read() gets -EINTR only from an empty pipe")
    for lay, who, task in [("teec", "d1", "k1"), ("p2pc", "d1", "k1"), ("iourc", "d1", "r1")]:
        out[lay + "_live"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"],
                                  props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                                  expect="pass: comparison")
        out[lay + "_c1"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"],
                                props=["Done_" + task], spec="LiveSpecSF", deadlock=False,
                                alone=who,
                                expect="compare: C1, %s gets through next to %s, which "
                                       "retries at once" % (task, who))
    for lay in ["teesig", "teefrz", "aiord"]:
        base = dict(layout=lay, sw=FIXED, fifo=None)
        out[lay + "_safe"] = dict(base, invs=SHARED_INVS, props=[], spec=None,
                                  deadlock=True, expect="pass: the invariants, no deadlock")
        out[lay + "_obs"] = dict(base, invs=["TypeOK"], props=[], spec=None,
                                 deadlock=False, obs=True, expect="pass: prints the outcomes")
        out[lay + "_e1"] = dict(base, invs=["TypeOK"], props=["EintrOnlyEmpty"], spec=None,
                                deadlock=False,
                                expect="compare: -EINTR only from an empty pipe")
    out["lteefrz_served"] = dict(layout="lteefrz", sw=FIXED, fifo=None, invs=["TypeOK"],
                                 props=["SigServed"], spec="LiveSpecSF", deadlock=False,
                                 alone="k1",
                                 expect="compare: a stop or freeze of the splice is served")
    out["lsigfrz_served"] = dict(layout="lsigfrz", sw=FIXED, fifo=None, invs=["TypeOK"],
                                 props=["SigServed"], spec="LiveSpecSF", deadlock=False,
                                 alone="r2",
                                 expect="compare: a stop or freeze of the reader is served "
                                        "while the others may stall")
    for lay in ["sighand", "eturn", "eturnz", "sigfrz"]:
        base = dict(layout=lay, sw=FIXED, fifo=None)
        out[lay + "_safe"] = dict(base, invs=SHARED_INVS, props=[], spec=None,
                                  deadlock=True, expect="pass: the invariants, no deadlock")
        out[lay + "_obs"] = dict(base, invs=["TypeOK"], props=[], spec=None,
                                 deadlock=False, obs=True, expect="pass: prints the outcomes")
        out[lay + "_e1"] = dict(base, invs=["TypeOK"], props=["EintrOnlyEmpty"], spec=None,
                                deadlock=False,
                                expect="compare: a read() gets -EINTR only from an empty pipe")
    out["sighand_witness_handler"] = dict(
        layout="sighand", sw=FIXED, fifo=None, invs=["NeverHandlerWait"], props=[], spec=None,
        deadlock=False, expect="compare: a handler ran in the claim wait, the claim took "
                               "all and the read sleeps on (only with the E1 fix)")
    for lay in ["sigrd", "sighand"]:
        out[lay + "_e1claim"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"],
                                     props=["NoEintrAfterClaim"], spec=None, deadlock=False,
                                     expect="compare: no -EINTR with data after a wait that "
                                            "found the tail claimed")
    out["sighand_witness_unclaimed"] = dict(
        layout="sighand", sw=FIXED, fifo=None, invs=["NeverRestartUnclaimed"], props=[],
        spec=None, deadlock=False,
        expect="compare: a read restarts with data nobody had claimed (only with the E1 "
               "fix)")
    for lay in ["eturn", "eturnz"]:
        out[lay + "_enabled"] = dict(layout=lay, sw=FIXED, fifo=None,
                                     invs=["CanStepOK", "CanEnvOK"], props=[], spec=None,
                                     deadlock=True,
                                     expect="pass: CanStep() and CanEnv() hold exactly when "
                                            "TLC finds the steps enabled")
    return out


def sig_configs():
    """Row 28: the invariants, the outcomes and NoLostWakeup of the layouts
    with signals, for every model."""
    out = {}
    for lay in SIGLAYOUTS:
        base = dict(layout=lay, sw=FIXED, fifo=None)
        out[lay + "_safe"] = dict(base, invs=SHARED_INVS, props=[], spec=None,
                                  deadlock=True, expect="pass: the invariants, no deadlock")
        out[lay + "_obs"] = dict(base, invs=["TypeOK"], props=[], spec=None,
                                 deadlock=False, obs=True,
                                 expect="pass: prints the outcomes")
    return out


def fuse_configs():
    """Rows 11 and 14: /dev/fuse as a consumer of the pipe."""
    out = {}
    out["fusew_safe"] = dict(layout="fusew", sw=FIXED, fifo=None, invs=SHARED_INVS, props=[],
                             spec=None, deadlock=False,
                             expect="pass: the invariants (the loop of /dev/fuse never ends)")
    out["fusew_live"] = dict(layout="fusew", sw=FIXED, fifo=None, invs=["TypeOK"],
                             props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                             expect="violation: NoLostWakeup, /dev/fuse makes room and "
                                    "tells nobody, the writer sleeps on room that is there "
                                    "(mainline too: a pre-existing bug)")
    out["fusec_safe"] = dict(layout="fusec", sw=FIXED, fifo=None, invs=SHARED_INVS, props=[],
                             spec=None, deadlock=True, expect="compare: the invariants, deadlock")
    out["fusec_obs"] = dict(layout="fusec", sw=FIXED, fifo=None, invs=["TypeOK"], props=[],
                            spec=None, deadlock=False, obs=True,
                            expect="pass: prints the outcomes")
    return out


def q_configs():
    """Rows 21 and 23."""
    out = {}
    for lay in ["getsz", "fionrd"]:
        base = dict(layout=lay, sw=FIXED, fifo=None)
        out[lay + "_safe"] = dict(base, invs=SHARED_INVS, props=[], spec=None,
                                  deadlock=True, expect="pass: the invariants, no deadlock")
        out[lay + "_obs"] = dict(base, invs=["TypeOK"], props=[], spec=None,
                                 deadlock=False, obs=True, expect="pass: prints the outcomes")
    for t in ["g1", "n1"]:
        out["lquery_alone_%s" % t] = dict(
            layout="lquery", sw=FIXED, fifo=None, invs=["TypeOK"], props=["Done_%s" % t],
            spec="LiveSpecSF", deadlock=False, alone=t,
            expect="compare: whether a stall of the others keeps the task from ending")
    return out


def h_configs():
    """The sleeps with the pipe mutex held."""
    out = {}
    base = dict(layout="hsw", sw=FIXED, fifo=None)
    out["hsw_safe"] = dict(base, invs=SHARED_INVS, props=[], spec=None, deadlock=True,
                           expect="pass: the invariants, no deadlock")
    out["hsw_obs"] = dict(base, invs=["TypeOK"], props=[], spec=None, deadlock=False,
                          obs=True, expect="pass: prints the outcomes")
    for lay, tasks in [("lhsw", ["w1", "w2", "r1"]), ("lhsr", ["w1", "r1", "r2"])]:
        out[lay + "_live"] = dict(layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"],
                                  props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                                  expect="pass: comparison")
        for t in tasks:
            out["%s_alone_%s" % (lay, t)] = dict(
                layout=lay, sw=FIXED, fifo=None, invs=["TypeOK"], props=["Done_%s" % t],
                spec="LiveSpecSF", deadlock=False, alone=t,
                expect="compare: whether a stall of the others keeps the task from ending")
    return out


def o_configs():
    """Row 3: open() of a FIFO."""
    out = {}
    for lay in ["fifo", "fifonb"]:
        base = dict(layout=lay, sw=FIXED, fifo=None)
        out[lay + "_safe"] = dict(base, invs=SHARED_INVS, props=[], spec=None, deadlock=True,
                                  expect="pass: the invariants, no deadlock")
        out[lay + "_obs"] = dict(base, invs=["TypeOK"], props=[], spec=None, deadlock=False,
                                 obs=True, expect="pass: prints the outcomes")
    out["lfifo_live"] = dict(layout="lfifo", sw=FIXED, fifo=None, invs=["TypeOK"],
                             props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                             expect="pass: comparison")
    out["lfifo_alone_o1"] = dict(layout="lfifo", sw=FIXED, fifo=None, invs=["TypeOK"],
                                 props=["Done_o1"], spec="LiveSpecSF", deadlock=False,
                                 alone="o1",
                                 expect="compare: whether a stall of the others keeps the "
                                        "open from ending")
    return out


def p_configs():
    """Rows 1 and 30."""
    out = {}
    for lay in ["pkt", "pktf", "zb"]:
        base = dict(layout=lay, sw=FIXED, fifo=None)
        out[lay + "_safe"] = dict(base, invs=SHARED_INVS, props=[], spec=None, deadlock=True,
                                  expect="pass: the invariants, no deadlock")
        out[lay + "_obs"] = dict(base, invs=["TypeOK"], props=[], spec=None, deadlock=False,
                                 obs=True, expect="pass: prints the outcomes")
    out["lzb_live"] = dict(layout="lzb", sw=FIXED, fifo=None, invs=["TypeOK"],
                           props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                           expect="pass: comparison")
    out["lzb_alone_r1"] = dict(layout="lzb", sw=FIXED, fifo=None, invs=["TypeOK"],
                               props=["Done_r1"], spec="LiveSpecSF", deadlock=False, alone="r1",
                               expect="compare: whether a stall of the others keeps the task "
                                      "from ending")
    return out


def w_configs(mod):
    """Row 31."""
    out = {}
    wit = [("lossfault", "NeverLossFault", "the copy of the loss record faults")]
    if mod != "PipeBase":
        wit += [("losstaken", "NeverLossTaken", "someone else reports the loss while the "
                                                "copy of the record faults"),
                ("lossclaimed", "NeverLossClaimed", "a claimed notification gets the mark of "
                                                    "a loss")]
    for w, inv, what in wit:
        out["wq_witness_" + w] = dict(layout="wq", sw=FIXED, fifo=None, invs=[inv], props=[],
                                      spec=None, deadlock=False,
                                      expect="violation: witness, %s" % what)
    for lay in ["wq", "wqnb"]:
        base = dict(layout=lay, sw=FIXED, fifo=None)
        out[lay + "_safe"] = dict(base, invs=SHARED_INVS, props=[], spec=None, deadlock=True,
                                  expect="pass: the invariants, no deadlock")
        out[lay + "_obs"] = dict(base, invs=["TypeOK"], props=[], spec=None, deadlock=False,
                                 obs=True, expect="pass: prints the outcomes")
    out["wqen_enabled"] = dict(layout="wqen", sw=FIXED, fifo=None,
                               invs=["CanStepOK", "CanEnvOK"], props=[], spec=None,
                               deadlock=True,
                               expect="pass: CanStep() and CanEnv() hold exactly when TLC "
                                      "finds the steps enabled")
    for w, inv in [("lossfault", "NeverLossFault")] + (
            [("losstaken", "NeverLossTaken")] if mod != "PipeBase" else []):
        out["wqen_witness_" + w] = dict(layout="wqen", sw=FIXED, fifo=None, invs=[inv],
                                        props=[], spec=None, deadlock=False,
                                        expect="violation: witness, the path is in wqen_enabled")
    out["wq_enabled"] = dict(layout="wq", sw=FIXED, fifo=None, invs=["CanStepOK", "CanEnvOK"],
                             props=[], spec=None, deadlock=True,
                             expect="pass: CanStep() and CanEnv() hold exactly when TLC finds "
                                    "the steps enabled")
    out["lwq_live"] = dict(layout="lwq", sw=FIXED, fifo=None, invs=["TypeOK"],
                           props=["NoLostWakeup"], spec="LiveSpec", deadlock=False,
                           expect="pass: comparison")
    out["lwq_alone_r1"] = dict(layout="lwq", sw=FIXED, fifo=None, invs=["TypeOK"],
                               props=["Done_r1"], spec="LiveSpecSF", deadlock=False, alone="r1",
                               expect="compare: whether a stall of the others keeps the task "
                                      "from ending")
    return out


def c_configs():
    """Row 29."""
    out = {}
    for lay in ["cerr", "nomem", "nomemm"]:
        base = dict(layout=lay, sw=FIXED, fifo=None)
        out[lay + "_safe"] = dict(base, invs=SHARED_INVS, props=[], spec=None, deadlock=True,
                                  expect="pass: the invariants, no deadlock")
        out[lay + "_obs"] = dict(base, invs=["TypeOK"], props=[], spec=None, deadlock=False,
                                 obs=True, expect="pass: prints the outcomes")
    return out


def cmp_configs():
    """The comparison set: per layout of unlocked-io but the FIFO copies,
    _safe (the shared invariants, deadlock if the layout ends), _obs (the
    projection of every terminal state), and for the layouts with
    environment steps that may never happen _live (NoLostWakeup) and
    _done_<task> (Done_<task>)."""
    out = {}
    for lay, l in uio.LAYOUTS.items():
        if l.get("fifo") or lay in BIG:
            continue
        closed = "unfair" not in l
        looping = any(r["loop"] for r in l["tasks"].values())
        base = dict(layout=lay, sw=FIXED, fifo=None)
        if closed:
            out[lay + "_safe"] = dict(base, invs=SHARED_INVS, props=[], spec=None,
                                      deadlock=True, expect="pass: comparison")
            out[lay + "_obs"] = dict(base, invs=["TypeOK"], props=[], spec=None,
                                     deadlock=False, obs=True,
                                     expect="pass: prints the outcomes")
        else:
            out[lay + "_live"] = dict(base, invs=["TypeOK"], props=["NoLostWakeup"],
                                      spec="LiveSpec", deadlock=False,
                                      expect="pass: comparison")
            for t, r in l["tasks"].items():
                if r["loop"]:
                    continue
                starve = lay.startswith("starve")
                # t's own faults, I/O and calls happen, the others' may not:
                # can someone else's stall keep t from ending?
                # Strong fairness: a task that can take the lock infinitely
                # often takes it, as the handoff of a mutex makes sure; with
                # weak fairness the mutex of the base model could be taken
                # from under a waiter for ever, which no kernel does.
                out["%s_alone_%s" % (lay, t)] = dict(
                    base, invs=["TypeOK"], props=["Done_%s" % t], spec="LiveSpecSF",
                    deadlock=False, alone=t,
                    expect="compare: whether a stall of the others keeps the task from "
                           "ending")
                out["%s_done_%s" % (lay, t)] = dict(
                    base, invs=["TypeOK"], props=["Done_%s" % t], spec="LiveSpecSF",
                    deadlock=False,
                    expect="compare: F5 in every model, no progress guarantee next "
                           "to a splice loop" if starve else
                           "compare: whether the task can be kept from ending")
    return out


LAYOUTS.update(MLAYOUTS)

if __name__ == "__main__":
    main()
