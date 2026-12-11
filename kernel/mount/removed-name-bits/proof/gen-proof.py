#!/usr/bin/env python3
# Writes the TLAPS proof of MountedBit for the trap as merged
# (MARK = "uncovered"): MountedBitInv.tla, one module per action (MBP_*.tla)
# and MountedBitProofs.tla, which EXTENDS them all. tlapm takes the lemmas
# of EXTENDed modules as given and doesn't check their proofs again, so
# every module has to be checked on its own: check.sh does that.
#   gen-proof.py [MUT] [outdir]: MUT other than "none" writes the same proof
#   for a broken mark, which must fail.
import os, re, sys
MUT = sys.argv[1] if len(sys.argv) > 1 else "none"
OUT = sys.argv[2] if len(sys.argv) > 2 else "proof"
INVS = [
    ("Inv_Type", "TypeOK"),
    ("Inv_NsHolder", "ns # NoProc => pc[ns] \\in NsLabels"),
    ("Inv_NsOwner", "\\A p \\in Procs : pc[p] \\in NsLabels => ns = p"),
    ("Inv_Pin", "\\A p \\in Procs : pin[p] <=> pc[p] \\in PinLabels"),
    ("Inv_PinMp", "\\A p \\in Procs : pc[p] \\in PinLabels => mp[tgt[p]]"),
    ("Inv_Exact", "\\A d \\in Dentries : mbit[d] <=> mp[d]"),
    ("Inv_MountsMp", "\\A d \\in Dentries : named[d] + rooted[d] > 0 => mp[d]"),
    ("Inv_MpUsed", "\\A d \\in Dentries : mp[d] => named[d] + rooted[d] > 0 \\/ Pinned(d)"),
    ("Inv_Born", "\\A d \\in Born : cant[d] /\\ ~removed[d] /\\ ~neg[d]"),
    ("Inv_Cant", "\\A d \\in Dentries \\ Born : cant[d] <=> removed[d]"),
    ("Inv_Removed", "\\A d \\in Dentries : removed[d] => d \\notin Roots /\\ ~neg[d]"),
    ("Inv_Remover", '\\A p \\in Procs : pc[p] \\in {"rm_detach", "rm_umount", "rm_unpin", "rm_delete",\n'
                    '        "fn_delete"} => removed[tgt[p]]'),
    ("Inv_FnTgt", '\\A p \\in Procs : pc[p] = "fn_check" =>\n'
                  "        ~neg[tgt[p]] /\\ tgt[p] \\notin Roots /\\ tgt[p] \\notin Born"),
    ("Inv_InvTgt", '\\A p \\in Procs : pc[p] \\in {"inv_detach", "inv_umount", "inv_unpin"}\n'
                   "        => tgt[p] \\notin Born"),
    ("Inv_Rmv", "\\A p \\in Procs : pc[p] \\in Detaching /\\ rmv[p] =>\n"
                "        removed[tgt[p]] /\\ unc[tgt[p]]"),
    ("Inv_UnpinClean", '\\A p \\in Procs : pc[p] \\in {"rm_unpin", "inv_unpin"} =>\n'
                       "        named[tgt[p]] = 0 /\\ (~rmv[p] => rooted[tgt[p]] = 0)"),
    ("Inv_RootWalk", '\\A p \\in Procs : pc[p] = "wr_lookup" => ~lost[p]'),
    ("Inv_Unc", "\\A d \\in Dentries : unc[d] => cant[d] /\\ removed[d]"),
    ("Inv_GmBit", '\\A p \\in Procs : pc[p] \\in {"gm_alloc", "gm_set"} /\\ mbit[tgt[p]]\n'
                  "        => ~mp[tgt[p]]"),
    ("Inv_Steps", "\\A p \\in Procs : StepsOK(p)"),
    ("Inv_Spin", "~spin"),
    ("Inv_Ebusy", "~ebusy"),
    ("Inv_Nebusy", "~nebusy"),
    ("Inv_Lost", "\\A p \\in Procs : lost[p] /\\ pc[p] \\in WalkMid =>\n"
                 "        unc[tgt[p]] /\\ removed[tgt[p]]"),
    ("Inv_Rvu", "~rvu"),
    ("Inv_DetachUnhashed", "~REVIVE => \\A p \\in Procs : pc[p] \\in Detaching /\\ rmv[p] =>\n"
                           "        ~hashed[tgt[p]]"),
    ("Inv_LostUnhashed", "~REVIVE => \\A p \\in Procs : lost[p] /\\ pc[p] \\in WalkMid =>\n"
                         "        ~hashed[tgt[p]]"),
    ("Inv_Land", '~REVIVE => \\A p \\in Procs : pc[p] = "w_land" => ~lost[p]'),
]
HELPERS = ("Stale, Unlinked, Pinned, HeldByOther, Held, StepsOK, GM, Detaching, WalkMid, "
           "Labels, NsLabels, PinLabels, Keep, FreeSet, Free, Step, Fail, SetEnoent, Land, "
           "DetachBegin, DetachUmount, DetachUnpin, Repick, DeleteClear, ParentLabels, ParentLocked, "
           "dvars, pvars, gvars")
ACTIONS = [
    ("MountBegin", "p, d"), ("RmMark", "p, d"), ("WFind", "p, d"), ("InvPick", "p, d"),
    ("FnBegin", "p, d"), ("FnCheck", "p"), ("FnDelete", "p"),
    ("WFindRoot", "p, d"), ("WRLookup", "p"), ("CopyTree", "d"),
    ("GmMounted", "p"), ("GmUnlinked", "p"), ("GmLookup", "p"), ("GmAlloc", "p"),
    ("GmSet", "p"), ("Attach", "p"),
    ("RmDetachBegin", "p"), ("RmDetachUmount", "p"), ("RmDetachUnpin", "p"), ("RmDelete", "p"),
    ("InvDetachBegin", "p"), ("InvDetachUmount", "p"), ("InvDetachUnpin", "p"),
    ("WFlags", "p"), ("WLookup", "p"), ("WCheck1", "p"), ("WCheck2", "p"), ("WLand", "p"),
    ("Umount", "d"), ("Unhash", "d"), ("Rehash", "d"), ("Create", "d"), ("Evict", "d"),
]
invdefs = ", ".join(n for n, _ in INVS)

# The model, for which variables an action writes and a conjunct reads.
HERE = os.path.dirname(os.path.abspath(__file__))
MODEL = next(m for m in (os.environ.get("MODEL", ""), os.path.join(HERE, "MountedBit.tla"),
                         os.path.join(HERE, "..", "tla", "MountedBit.tla")) if m and os.path.exists(m))
def _strip(t):
    t = re.sub(r"\(\*.*?\*\)", " ", t, flags=re.S)
    return re.sub(r"\\\*[^\n]*", " ", t)
_raw = open(MODEL).read()
_text = _strip(_raw)
VARS = re.findall(r"[A-Za-z_][A-Za-z0-9_]*",
                  _strip(re.search(r"\nVARIABLES\n(.*?)\n\n", _raw, re.S).group(1)))
DEFS = {}
_cur = None
for _line in _text.split("\n"):
    _m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s*(\([^)]*\))?\s*==", _line)
    if _m:
        _cur = _m.group(1)
        DEFS[_cur] = _line[_m.end():] + "\n"
    elif re.match(r"^(ASSUME|THEOREM|LEMMA|CONSTANTS?|VARIABLES?|EXTENDS|-{4,}|={4,})", _line):
        _cur = None
    elif _cur is not None:
        DEFS[_cur] += _line + "\n"
DEFS["StepsOK"] = "pc steps"
def _closure(names):
    """the definitions reachable from names, in order"""
    out, todo = [], list(names)
    while todo:
        n = todo.pop(0)
        if n in out or n not in DEFS or n in VARS:
            continue
        out.append(n)
        todo += re.findall(r"[A-Za-z_][A-Za-z0-9_]*", DEFS[n])
    return out
def writes(act):
    body = "\n".join(DEFS[n] for n in _closure([act]))
    return {v for v in VARS if re.search(r"\b%s'" % v, body)}
def reads(body):
    toks = set(re.findall(r"[A-Za-z_][A-Za-z0-9_]*", body))
    for n in _closure(sorted(toks)):
        toks |= set(re.findall(r"[A-Za-z_][A-Za-z0-9_]*", DEFS[n]))
    return [v for v in VARS if v in toks]
def opdefs(names):
    """the operators to expand for names, without the variable tuples"""
    return [n for n in _closure(names) if n not in ("vars", "dvars", "pvars", "gvars")]

# Non-frame lemmas whose argument needs only a few conjuncts: the context
# is the conjunct, these and Inv_Type, instead of every conjunct.
CTX = {
    ("Attach", "Inv_Steps"): [],
    ("InvPick", "Inv_Steps"): [],
    ("GmSet", "Inv_Ebusy"): ["Inv_GmBit", "Inv_Exact"],
    ("GmSet", "Inv_Land"): [],
    ("InvDetachBegin", "Inv_Spin"): ["Inv_Exact"],
    ("FnCheck", "Inv_Nebusy"): ["Inv_Exact", "Inv_MpUsed"],
    ("Evict", "Inv_Lost"): [],
    ("FnDelete", "Inv_Lost"): [],
    ("GmAlloc", "Inv_Lost"): [],
    ("GmLookup", "Inv_Lost"): [],
    ("GmUnlinked", "Inv_Lost"): [],
    ("InvDetachUmount", "Inv_Lost"): ["Inv_Rmv"],
    ("InvDetachUnpin", "Inv_Lost"): [],
    # timed out under load with every conjunct in the context (v4 audit F3)
    ("Attach", "Inv_DetachUnhashed"): ["Inv_NsOwner"],
    ("GmUnlinked", "Inv_LostUnhashed"): [],
}
LOCKS = ["Inv_Type", "Inv_NsHolder", "Inv_NsOwner", "Inv_Pin", "Inv_PinMp", "Inv_MountsMp", "Inv_MpUsed", "Inv_Exact"]
os.makedirs(OUT, exist_ok=True)
inv = ["-------------------------- MODULE MountedBitInv --------------------------",
       "(***************************************************************************)",
       "(* The inductive invariant of MountedBit for the trap as merged:           *)",
       "(* DCACHE_UNCOVERED marks the removed name, DCACHE_MOUNTED as in mainline. *)",
       "(* CHECK_CANT, EBUSY and REVIVE are left open.                             *)",
       "(***************************************************************************)",
       "EXTENDS MountedBit", "",
       f'ASSUME Merged == MARK = "uncovered" /\\ KEEP = "never" /\\ MUT = "{MUT}" /\\ RCLEAR = FALSE', "",
       "\\* a get_mountpoint() step only goes forward",
       "StepsOK(p) ==",
       '    /\\ pc[p] = "gm_mounted" => steps[p] = 0',
       '    /\\ pc[p] = "gm_unlinked" => steps[p] = 1',
       '    /\\ pc[p] = "gm_lookup" => steps[p] = 2',
       '    /\\ pc[p] = "gm_alloc" => steps[p] \\in {1, 3}',
       '    /\\ pc[p] = "gm_set" => steps[p] \\in {2, 4}',
       "    /\\ steps[p] <= 5", ""]
for name, body in INVS:
    inv.append(f"{name} ==\n    {body}")
inv += ["", "IInv =="] + [f"    /\\ {n}" for n, _ in INVS] + ["", "=" * 77]
open(f"{OUT}/MountedBitInv.tla", "w").write("\n".join(inv) + "\n")
mods = []
def module(name, lines):
    body = [f"{'-' * 20} MODULE {name} {'-' * 20}", "EXTENDS MountedBitInv, TLAPS", ""] + lines + ["", "=" * 60]
    open(f"{OUT}/{name}.tla", "w").write("\n".join(body) + "\n")
    mods.append(name)
nframe = [0]
for act, params in ACTIONS:
    news = ", ".join(f"NEW {v} \\in {'Procs' if v == 'p' else 'Dentries'}" for v in params.split(", "))
    lines = []
    for name, _ in INVS:
        lines.append(f"LEMMA {act}_{name} == ASSUME IInv, {news}, {act}({params}) PROVE {name}'")
        ov = os.path.join(os.path.dirname(os.path.abspath(__file__)), "overrides", f"{act}_{name}.tla")
        if os.path.exists(ov):
            lines.append(open(ov).read().rstrip("\n"))
            continue
        body = dict(INVS)[name]
        rd = reads(body if name != "Inv_Type" else "TypeOK")
        if not set(rd) & writes(act):
            # a frame lemma: the action leaves everything the conjunct reads
            nframe[0] += 1
            lines.append(f"<1>1. UNCHANGED <<{', '.join(rd)}>>")
            lines.append(f"  BY SMTT(120) DEF {', '.join(opdefs([act]))}, dvars, pvars, gvars")
            idefs = ", ".join([name] + opdefs(re.findall(r"[A-Za-z_][A-Za-z0-9_]*", body)))
            lines.append(f"<1> QED BY <1>1 DEF IInv, {idefs}")
            continue
        if (act, name) in CTX:
            ctx = ", ".join(dict.fromkeys([name, "Inv_Type"] + CTX[(act, name)]))
            lines.append(f"  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, {ctx}, {act}, TypeOK, {HELPERS}")
        elif name == "Inv_Type":
            lines.append(f"  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, Inv_Type, {act}, TypeOK, {HELPERS}")
        elif name in LOCKS:
            # who holds namespace_sem and the pins: only the lock conjuncts
            lines.append(f"  BY ConstAssumptions, Merged, SMTT(300) DEF IInv, {', '.join(LOCKS)}, {act}, TypeOK, {HELPERS}")
        else:
            lines.append(f"  BY ConstAssumptions, Merged, SMTT(120) DEF IInv, {invdefs}, {act}, TypeOK, {HELPERS}")
    module(f"MBP_{act}", lines)
lines = []
for name, _ in INVS:
    lines.append(f"LEMMA Unchanged_{name} == ASSUME IInv, UNCHANGED vars PROVE {name}'")
    lines.append(f"  BY ConstAssumptions, Merged, SMTT(60) DEF IInv, {invdefs}, vars, TypeOK, {HELPERS}")
module("MBP_Unchanged", lines)
lines = ["LEMMA InitIInv == Init => IInv",
         "<1> SUFFICES ASSUME Init PROVE IInv OBVIOUS",
         "<1> USE ConstAssumptions, Merged",
         "<1>0. (CHOOSE d \\in Dentries : TRUE) \\in Dentries OBVIOUS"]
for i, (name, _) in enumerate(INVS, 1):
    lines.append(f"<1>{i}. {name} BY <1>0, SMTT(60) DEF Init, {name}, TypeOK, {HELPERS}")
lines.append(f"<1> QED BY {', '.join(f'<1>{i}' for i in range(1, len(INVS) + 1))} DEF IInv")
module("MBP_Init", lines)
out = ["------------------------- MODULE MountedBitProofs -------------------------",
       "(***************************************************************************)",
       "(* The trap as merged keeps its promises for any number of dentries, tasks *)",
       "(* and mounts, with and without vfs.fixes, with get_mountpoint()'s -EBUSY  *)",
       "(* retried or failed, and with removed directories hashed again or not.    *)",
       "(* The lemmas per action are in the MBP_* modules. tlapm takes them as     *)",
       "(* given here: they are proved only if every MBP_* module checks too,      *)",
       "(* see check.sh.                                                           *)",
       "(***************************************************************************)",
       f"EXTENDS {', '.join(mods)}, TLAPS", "",
       "LEMMA NextIInv == IInv /\\ [Next]_vars => IInv'",
       "<1> SUFFICES ASSUME IInv, [Next]_vars PROVE IInv' OBVIOUS"]
steps = []
for k, (act, params) in enumerate(ACTIONS, 1):
    bound = ", ".join(f"{v} \\in {'Procs' if v == 'p' else 'Dentries'}" for v in params.split(", "))
    out.append(f"<1>{k}. CASE \\E {bound} : {act}({params})")
    out.append(f"  <2>1. PICK {bound} : {act}({params}) BY <1>{k}")
    for name, _ in INVS:
        out.append(f"  <2>{name}. {name}' BY <2>1, {act}_{name}")
    out.append(f"  <2> QED BY {', '.join(f'<2>{n}' for n, _ in INVS)} DEF IInv")
    steps.append(f"<1>{k}")
k = len(ACTIONS) + 1
out.append(f"<1>{k}. CASE UNCHANGED vars")
out.append(f"  BY <1>{k}, {', '.join(f'Unchanged_{n}' for n, _ in INVS)} DEF IInv")
steps.append(f"<1>{k}")
out.append(f"<1> QED BY {', '.join(steps)} DEF Next, ProcStep")
out += ["",
        "THEOREM Invariant == Spec => []IInv",
        "BY InitIInv, NextIInv, PTL DEF Spec", "",
        "\\* what the invariant gives in every reachable state",
        "LEMMA IInvTypeOK == IInv => TypeOK BY DEF IInv, Inv_Type",
        "LEMMA IInvBounded == IInv => Bounded BY DEF IInv, Inv_Steps, StepsOK, Bounded",
        "LEMMA IInvExact == IInv => MountedExact BY DEF IInv, Inv_Exact, MountedExact",
        "LEMMA IInvNoEbusy == IInv => NoEbusy BY DEF IInv, Inv_Ebusy, NoEbusy",
        "LEMMA IInvUncCant == IInv => UncCant BY DEF IInv, Inv_Unc, UncCant",
        "LEMMA IInvNoSpin == IInv => NoSpin BY DEF IInv, Inv_Spin, NoSpin",
        "LEMMA IInvNoRevealUnhashed == IInv => NoRevealUnhashed",
        "  BY DEF IInv, Inv_Rvu, NoRevealUnhashed",
        "LEMMA IInvNoNotifyEbusy == IInv => NoNotifyEbusy BY DEF IInv, Inv_Nebusy, NoNotifyEbusy",
        "LEMMA IInvEbusyRemoved == IInv => EbusyRemoved",
        "  BY DEF IInv, Inv_Type, TypeOK, Inv_GmBit, Inv_Exact, EbusyRemoved",
        "LEMMA IInvNoStaleLive == IInv => NoStaleLive BY DEF IInv, Inv_Exact, NoStaleLive, Stale",
        "LEMMA IInvNoReveal == IInv => (~REVIVE => NoReveal)",
        "  BY ConstAssumptions DEF IInv, Inv_Land, NoReveal", "",
        "\\* get_mountpoint() takes at most five steps, also with mainline's retry;",
        "\\* DCACHE_MOUNTED is set exactly when a struct mountpoint exists, so",
        "\\* d_set_mounted() never answers -EBUSY; DCACHE_UNCOVERED is only on",
        "\\* removed names; d_invalidate() doesn't spin; a walk whose cover went",
        "\\* with the removed name never goes on with it while it is unhashed; and",
        "\\* FUSE_NOTIFY_DELETE never sees -EBUSY on a name nothing is mounted on; the",
        "\\* checks for the earlier shapes, EbusyRemoved and NoStaleLive, hold trivially",
        "THEOREM Safety == Spec => [](TypeOK /\\ Bounded /\\ MountedExact /\\ NoEbusy /\\",
        "                             UncCant /\\ NoSpin /\\ NoRevealUnhashed /\\ NoNotifyEbusy /\\",
        "                             EbusyRemoved /\\ NoStaleLive)",
        "<1>1. IInv => TypeOK /\\ Bounded /\\ MountedExact /\\ NoEbusy /\\ UncCant /\\",
        "              NoSpin /\\ NoRevealUnhashed /\\ NoNotifyEbusy /\\ EbusyRemoved /\\ NoStaleLive",
        "  BY IInvTypeOK, IInvBounded, IInvExact, IInvNoEbusy, IInvUncCant, IInvNoSpin,",
        "     IInvNoRevealUnhashed, IInvNoNotifyEbusy, IInvEbusyRemoved, IInvNoStaleLive",
        "<1> QED BY <1>1, Invariant, PTL", "",
        "\\* without revival the walk never goes on with the name at all",
        "THEOREM Trap == Spec => [](~REVIVE => NoReveal)",
        "BY IInvNoReveal, Invariant, PTL", "",
        "=" * 77]
open(f"{OUT}/MountedBitProofs.tla", "w").write("\n".join(out) + "\n")
print(f"{len(mods)} modules in {OUT}, MUT = {MUT}, {nframe[0]} frame lemmas")
