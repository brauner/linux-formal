---------------------------- MODULE DentryTree ----------------------------
(***************************************************************************)
(* The reference count of a dentry in a tree of dentries: rename and       *)
(* d_splice_alias() next to the path walk, dget_parent(), dput() and the   *)
(* shrinker, in fs/dcache.c and fs/namei.c.                                *)
(*                                                                         *)
(* COUNT picks the count.  "lockref" is the code as it is at 64d0b2eb8742: *)
(* an int that shares a word with ->d_lock, changed by a cmpxchg that only *)
(* goes through while the lock is free.  "atomic" is the series "dcache:   *)
(* scale the reference count" at 8892f3dccc93: an atomic_long_t next to    *)
(* the lock, with a bit that freezes it.  Everything else is the same      *)
(* text for both.                                                          *)
(*                                                                         *)
(* The world: a root R that is pinned, two directories P and Q under it,   *)
(* a dentry A under P, a dentry B under Q or under P, and a dentry C that  *)
(* is a child of A in some layouts.  A dentry has its                      *)
(* count, ->d_lock, ->d_parent, its place on the list of children of a     *)
(* parent, a name, its place in the hash, ->d_seq, the LRU and shrink list *)
(* bits, an inode and its memory.  A parent holds one reference for as     *)
(* long as it has children (d_add_child(), d_del_child()).                 *)
(*                                                                         *)
(* Up to six tasks, each running the operations of its kind:               *)
(*                                                                         *)
(*   move, xchg   d_move() and d_exchange(): __d_move() with rename_lock   *)
(*   splice       d_splice_alias() of the directory inode I for B: the     *)
(*                alias that is attached somewhere (__d_unalias()), the    *)
(*                alias that is a root, no alias (__d_add())               *)
(*   walk, into   the RCU path walk: __d_lookup_rcu(), the check of the    *)
(*                parent's ->d_seq, try_to_unlazy_next() or a step into    *)
(*                the child and try_to_unlazy()                            *)
(*   dgp          dget_parent(), both halves                               *)
(*   look         __d_lookup()                                             *)
(*   par          __d_alloc_parallel() of a name that another lookup is    *)
(*                busy with: the lookup in the hash, the dentry in the     *)
(*                in-lookup hash and d_wait_lookup()                       *)
(*   inval        d_invalidate()                                           *)
(*   dput         dput() with fast_dput(), finish_dput() and dentry_kill() *)
(*                up through the parents                                   *)
(*   lru          dentry_lru_isolate() and shrink_dentry_list()            *)
(*                                                                         *)
(* Every access to something that another task can see is one step.  The   *)
(* count is a number of references, a frozen bit and a dead bit, not the   *)
(* 64 bits: its zones and limits are in ../../atomic-count/.  Memory is    *)
(* sequentially consistent here: what the ordering of the atomics has to   *)
(* give is in ../../atomic-count/litmus/.                                  *)
(*                                                                         *)
(* Every protection is a switch.  With one off TLC finds the trace it      *)
(* prevents.                                                               *)
(***************************************************************************)
EXTENDS Integers, FiniteSets, Sequences, TLC

CONSTANTS
    COUNT,              \* "lockref": the base; "atomic": the series
    K1, K2, K3, K4, K5, K6, \* the kind of each task
    START,              \* the layouts to start from
    COLD,               \* the dentries that start without DCACHE_REFERENCED
    NOLRU,              \* the dentries that start off the LRU
    PIN,                \* the dentries that somebody else holds for good
    KILL,               \* lock_for_kill(): "freeze": d_set_need_lock_if_idle(); "look": a look at
                        \* the count, as the lockref has it
    LOOK_PARENT,        \* dentry_kill(): "after": d_idle(parent) after d_del_child();
                        \* "before": the look comes first
    PUT_WAIT,           \* fast_dput_slowpath() and a count that the decrement left frozen: "last":
                        \* it takes ->d_lock if no reference is left in the count and is done if
                        \* one is; "always": it takes ->d_lock whatever is left, as the first
                        \* version of the series had it; "never": it is done whatever is left
    FIX_CHILD_REF,      \* a parent holds a reference while it has children
    FIX_CHILD_PUT,      \* d_del_child() drops it with the last child
    FIX_KILL_UP,        \* dentry_kill() hands a parent that it left idle to its caller
    FIX_MOVE_PIN,       \* d_splice_alias() holds the old parent across __d_unalias()
    FIX_MOVE_SEQ,       \* __d_move() writes ->d_seq of both dentries
    FIX_MOVE_LOCKS,     \* __d_move() holds ->d_lock of the parents
    FIX_WALK_SEQ,       \* the path walk checks ->d_seq of the child after its gets
    FIX_PARENT_SEQ,     \* dget_parent() checks ->d_seq after its get
    FIX_PARENT_RECHECK, \* dget_parent() looks at ->d_parent again under the parent's ->d_lock
    FIX_SPLICE_REF,     \* d_splice_alias() takes a reference to the alias under ->i_lock
    FIX_PAR_DEAD,       \* __d_alloc_parallel() checks d_dead() before it takes a dentry from the
                        \* in-lookup hash
    FIX_PAR_RECHECK,    \* and looks at the dentry again after d_wait_lookup()
    TRACK_HIST          \* record the witnesses

Atom == COUNT = "atomic"
NoTask == "none"
None == "none"
Tasks == {"T1", "T2", "T3", "T4", "T5", "T6"}
Slot == [T1 |-> K1, T2 |-> K2, T3 |-> K3, T4 |-> K4, T5 |-> K5, T6 |-> K6]
Dentries == {"R", "P", "Q", "A", "B", "C"}

(* ---- what the tasks do -------------------------------------------------- *)

O(o, a, b) == <<o, a, b>>
\* the operations of each kind, one after the other
Program == [
    none |-> <<>>,
    \* rename(P/a, Q/b), rename(P/a, P/b) and the exchange, by somebody who
    \* holds both dentries and both directories
    mv   |-> <<O("move", "A", "B"), O("dput", "B", ""), O("dput", "A", ""), O("dput", "Q", ""), O("dput", "P", "")>>,
    mvs  |-> <<O("move", "A", "B"), O("dput", "B", ""), O("dput", "A", ""), O("dput", "P", ""), O("dput", "P", "")>>,
    xc   |-> <<O("xchg", "A", "B"), O("dput", "B", ""), O("dput", "A", ""), O("dput", "Q", ""), O("dput", "P", "")>>,
    \* the exchange and the exchange back
    xc2  |-> <<O("xchg", "A", "B"), O("xchg", "A", "B"), O("dput", "B", ""), O("dput", "A", ""),
               O("dput", "Q", ""), O("dput", "P", "")>>,
    \* a lookup of b in Q, or in P, that is told the inode I: d_splice_alias()
    sp   |-> <<O("splice", "B", ""), O("dput", "B", ""), O("dput", "Q", "")>>,
    sps  |-> <<O("splice", "B", ""), O("dput", "B", ""), O("dput", "P", "")>>,
    \* the RCU walk of a name in a directory
    wpa  |-> <<O("walk", "P", "a")>>,
    wqb  |-> <<O("walk", "Q", "b")>>,
    wpb  |-> <<O("walk", "P", "b")>>,
    ipa  |-> <<O("into", "P", "a")>>,
    iqb  |-> <<O("into", "Q", "b")>>,
    \* ... of c in A, the directory that moves
    wac  |-> <<O("walk", "A", "c")>>,
    iac  |-> <<O("into", "A", "c")>>,
    \* dget_parent() by a holder
    ga   |-> <<O("dgp", "A", ""), O("dput", "A", "")>>,
    gb   |-> <<O("dgp", "B", ""), O("dput", "B", "")>>,
    gc   |-> <<O("dgp", "C", ""), O("dput", "C", "")>>,
    \* __d_lookup() by a holder of the directory
    lpa  |-> <<O("look", "P", "a"), O("dput", "P", "")>>,
    lqb  |-> <<O("look", "Q", "b"), O("dput", "Q", "")>>,
    lpb  |-> <<O("look", "P", "b"), O("dput", "P", "")>>,
    lac  |-> <<O("look", "A", "c"), O("dput", "A", "")>>,
    \* a second lookup of b in Q, or in P, by a holder of the directory
    aqb  |-> <<O("par", "Q", "b"), O("dput", "Q", "")>>,
    apb  |-> <<O("par", "P", "b"), O("dput", "P", "")>>,
    \* d_invalidate() by a holder
    va   |-> <<O("inval", "A", ""), O("dput", "A", "")>>,
    vb   |-> <<O("inval", "B", ""), O("dput", "B", "")>>,
    \* a holder that drops its reference
    pa   |-> <<O("dput", "A", "")>>,
    pb   |-> <<O("dput", "B", "")>>,
    pp   |-> <<O("dput", "P", "")>>,
    pq   |-> <<O("dput", "Q", "")>>,
    pc   |-> <<O("dput", "C", "")>>,
    \* the LRU walk, twice, with shrink_dentry_list()
    ra   |-> <<O("lru", "A", ""), O("lru", "A", "")>>,
    rb   |-> <<O("lru", "B", ""), O("lru", "B", "")>>,
    rp   |-> <<O("lru", "P", ""), O("lru", "P", "")>>,
    rq   |-> <<O("lru", "Q", ""), O("lru", "Q", "")>>,
    rc   |-> <<O("lru", "C", ""), O("lru", "C", "")>> ]
AllKinds == DOMAIN Program
\* who moves dentries around: one of them at most, they exclude each other
\* by the locks of the directories, which the model doesn't have
Movers == {"mv", "mvs", "xc", "xc2", "sp", "sps"}

\* the references each kind starts with
H0 == [x \in Dentries |-> 0]
Holds == [k \in AllKinds |->
    CASE k \in {"mv", "xc", "xc2"} -> [H0 EXCEPT !["A"] = 1, !["B"] = 1, !["P"] = 1, !["Q"] = 1]
      [] k = "mvs" -> [H0 EXCEPT !["A"] = 1, !["B"] = 1, !["P"] = 2]
      [] k = "sp" -> [H0 EXCEPT !["B"] = 1, !["Q"] = 1]
      [] k = "sps" -> [H0 EXCEPT !["B"] = 1, !["P"] = 1]
      [] k \in {"ga", "pa", "va", "lac"} -> [H0 EXCEPT !["A"] = 1]
      [] k \in {"gc", "pc"} -> [H0 EXCEPT !["C"] = 1]
      [] k \in {"gb", "pb", "vb"} -> [H0 EXCEPT !["B"] = 1]
      [] k \in {"lpa", "lpb", "pp", "apb"} -> [H0 EXCEPT !["P"] = 1]
      [] k \in {"lqb", "pq", "aqb"} -> [H0 EXCEPT !["Q"] = 1]
      [] OTHER -> H0]

\* the layouts: pb is the parent of B; aino the inode of A, "I" for the
\* directory inode that d_splice_alias() is told; aroot: A is a root that
\* isn't connected; b: B is positive ("pos"), negative ("neg"), the new
\* dentry of a lookup that isn't hashed yet ("new"), or that and in the
\* in-lookup hash ("inl"); dcp, dca: P and A aren't worth keeping
\* (DCACHE_DONTCACHE); c: C is a child of A, and not worth keeping if A
\* isn't, otherwise it sits under R and nobody touches it
Lays == [
    cross   |-> [pb |-> "Q", aino |-> "own", aroot |-> FALSE, b |-> "pos", dcp |-> FALSE, dca |-> FALSE, c |-> FALSE],
    crossdc |-> [pb |-> "Q", aino |-> "own", aroot |-> FALSE, b |-> "pos", dcp |-> TRUE,  dca |-> FALSE, c |-> FALSE],
    neg     |-> [pb |-> "Q", aino |-> "own", aroot |-> FALSE, b |-> "neg", dcp |-> FALSE, dca |-> FALSE, c |-> FALSE],
    same    |-> [pb |-> "P", aino |-> "own", aroot |-> FALSE, b |-> "pos", dcp |-> FALSE, dca |-> FALSE, c |-> FALSE],
    killa   |-> [pb |-> "Q", aino |-> "own", aroot |-> FALSE, b |-> "pos", dcp |-> FALSE, dca |-> TRUE, c |-> FALSE],
    killap  |-> [pb |-> "Q", aino |-> "own", aroot |-> FALSE, b |-> "pos", dcp |-> TRUE,  dca |-> TRUE, c |-> FALSE],
    spl     |-> [pb |-> "Q", aino |-> "I",   aroot |-> FALSE, b |-> "new", dcp |-> FALSE, dca |-> FALSE, c |-> FALSE],
    spldc   |-> [pb |-> "Q", aino |-> "I",   aroot |-> FALSE, b |-> "new", dcp |-> TRUE,  dca |-> FALSE, c |-> FALSE],
    splsame |-> [pb |-> "P", aino |-> "I",   aroot |-> FALSE, b |-> "new", dcp |-> FALSE, dca |-> FALSE, c |-> FALSE],
    splroot |-> [pb |-> "Q", aino |-> "I",   aroot |-> TRUE,  b |-> "new", dcp |-> FALSE, dca |-> FALSE, c |-> FALSE],
    splnone |-> [pb |-> "Q", aino |-> "own", aroot |-> FALSE, b |-> "new", dcp |-> FALSE, dca |-> FALSE, c |-> FALSE],
    inl     |-> [pb |-> "Q", aino |-> "I",   aroot |-> FALSE, b |-> "inl", dcp |-> FALSE, dca |-> FALSE, c |-> FALSE],
    inlsame |-> [pb |-> "P", aino |-> "I",   aroot |-> FALSE, b |-> "inl", dcp |-> FALSE, dca |-> FALSE, c |-> FALSE],
    inlroot |-> [pb |-> "Q", aino |-> "I",   aroot |-> TRUE,  b |-> "inl", dcp |-> FALSE, dca |-> FALSE, c |-> FALSE],
    inlnone |-> [pb |-> "Q", aino |-> "own", aroot |-> FALSE, b |-> "inl", dcp |-> FALSE, dca |-> FALSE, c |-> FALSE],
    \* with C under A
    crossc  |-> [pb |-> "Q", aino |-> "own", aroot |-> FALSE, b |-> "pos", dcp |-> FALSE, dca |-> FALSE, c |-> TRUE],
    killc   |-> [pb |-> "Q", aino |-> "own", aroot |-> FALSE, b |-> "pos", dcp |-> TRUE,  dca |-> TRUE,  c |-> TRUE],
    splc    |-> [pb |-> "Q", aino |-> "I",   aroot |-> FALSE, b |-> "new", dcp |-> FALSE, dca |-> FALSE, c |-> TRUE],
    splrootc |-> [pb |-> "Q", aino |-> "I",  aroot |-> TRUE,  b |-> "new", dcp |-> FALSE, dca |-> FALSE, c |-> TRUE] ]
New(L) == L.b \in {"new", "inl"}

\* the kinds that make sense in a layout
KindsOK(L) ==
    /\ Cardinality({t \in Tasks : Slot[t] \in Movers}) <= 1
    /\ \A t \in Tasks :
        LET k == Slot[t] IN
        /\ k \in {"mv", "xc", "xc2"} => L.pb = "Q" /\ ~New(L) /\ ~L.aroot
        /\ k \in {"xc", "xc2"} => L.b = "pos"
        /\ k = "mvs" => L.pb = "P" /\ ~New(L) /\ ~L.aroot
        /\ k = "sp" => L.pb = "Q" /\ New(L)
        /\ k = "sps" => L.pb = "P" /\ New(L) /\ ~L.aroot
        /\ k \in {"gb", "pb", "rb", "vb"} => ~New(L)
        /\ k = "ga" => ~L.aroot
        /\ k \in {"wac", "iac", "gc", "lac", "pc", "rc"} => L.c
    /\ New(L) => \E t \in Tasks : Slot[t] \in {"sp", "sps"}

Lru0(x) == IF x \in NOLRU THEN "none" ELSE "lru"
Dir(x, nm, dc) ==
    [par |-> "R", sib |-> "R", name |-> nm, hash |-> "yes", seq |-> 0, lru |-> Lru0(x), shr |-> NoTask,
     refd |-> x \notin COLD, ino |-> "own", killed |-> FALSE, dc |-> dc, inl |-> FALSE]
\* the dentries at the start
De0(L) == [x \in Dentries |->
    CASE x = "R" -> [par |-> "R", sib |-> None, name |-> "/", hash |-> "no", seq |-> 0, lru |-> "none",
                     shr |-> NoTask, refd |-> FALSE, ino |-> "own", killed |-> FALSE, dc |-> FALSE,
                     inl |-> FALSE]
      [] x = "P" -> Dir("P", "p", L.dcp)
      [] x = "Q" -> Dir("Q", "q", FALSE)
      [] x = "A" -> [par |-> IF L.aroot THEN "A" ELSE "P", sib |-> IF L.aroot THEN None ELSE "P",
                     name |-> "a", hash |-> IF L.aroot THEN "no" ELSE "yes", seq |-> 0,
                     lru |-> IF L.aroot THEN "none" ELSE Lru0("A"), shr |-> NoTask, refd |-> "A" \notin COLD,
                     ino |-> L.aino, killed |-> FALSE, dc |-> L.aroot \/ L.dca, inl |-> FALSE]
      [] x = "B" -> [par |-> L.pb, sib |-> L.pb, name |-> "b", hash |-> IF New(L) THEN "no" ELSE "yes",
                     seq |-> 0, lru |-> IF New(L) THEN "none" ELSE Lru0("B"), shr |-> NoTask,
                     refd |-> "B" \notin COLD, ino |-> IF L.b = "pos" THEN "own" ELSE "none",
                     killed |-> FALSE, dc |-> FALSE, inl |-> L.b = "inl"]
      [] x = "C" -> [par |-> IF L.c THEN "A" ELSE "R", sib |-> IF L.c THEN "A" ELSE "R", name |-> "c",
                     hash |-> "yes", seq |-> 0, lru |-> Lru0("C"), shr |-> NoTask, refd |-> "C" \notin COLD,
                     ino |-> "own", killed |-> FALSE, dc |-> L.c /\ L.dca, inl |-> FALSE]]

ASSUME /\ COUNT \in {"lockref", "atomic"}
       /\ {K1, K2, K3, K4, K5, K6} \subseteq AllKinds
       /\ START \subseteq DOMAIN Lays
       /\ COLD \subseteq Dentries /\ NOLRU \subseteq Dentries /\ PIN \subseteq Dentries
       /\ KILL \in {"freeze", "look"} /\ LOOK_PARENT \in {"after", "before"}
       /\ PUT_WAIT \in {"last", "always", "never"}

VARIABLES
    cnt,    \* [Dentries -> the count]: n references, fz: frozen, dead
    dlock,  \* [Dentries -> the holder of ->d_lock]
    de,     \* [Dentries -> the dentry]: par (->d_parent, itself for a root), sib (whose list
            \* of children it is on), name, hash ("yes": in the hash; "off": taken off its
            \* chain by __d_move() and not back yet; "no": d_unhashed()), seq (->d_seq), lru
            \* ("none", "lru": DCACHE_LRU_LIST, "shrink": on a shrink list as well), shr (whose
            \* shrink list), refd (DCACHE_REFERENCED), ino ("none": negative, "own": an inode
            \* of its own, "I": the directory inode), killed (DCACHE_DENTRY_KILLED), dc (not
            \* worth keeping), inl (DCACHE_PAR_LOOKUP: in the in-lookup hash)
    ilock,  \* the holder of ->i_lock of the inode I
    rl,     \* the holder of rename_lock
    mem,    \* [Dentries -> the memory]: st "live" or "rcu" (call_rcu() done); gpw: the tasks
            \* the grace period waits for
    pc,     \* [Tasks -> label]
    reg,    \* [Tasks -> registers]
    own,    \* [Tasks -> [kind, refs: the references the task holds, rd: read-side nesting,
            \* todo: the operations it still has to do]]
    bad,    \* what went wrong (see the properties)
    hist    \* witnesses

vars == <<cnt, dlock, de, ilock, rl, mem, pc, reg, own, bad, hist>>

\* x, p: the dentry of a dput(), of the kill or of the LRU walk and its parent;
\* g: the dentry of a get, gt and gf where to go with and without the
\* reference, gz: lockref_get_not_zero(), pd: an increment on a frozen count;
\* d, k, c: the directory, the name and the dentry of a lookup, also the
\* dentry of dget_parent(); s, s2: what was read from ->d_seq; ma, mb, mo, mn,
\* mx, mr: __d_move() of ma to mb, from under mo to under mn, as an exchange,
\* and where to go afterwards; al, op, ok: the alias of d_splice_alias(), the
\* old parent it holds, and whether __d_unalias() went through; sh: the kill
\* is shrink_kill(); il: the kill holds ->i_lock; pi: an early look at the
\* parent
Reg0 == [x |-> None, p |-> None, g |-> None, gt |-> "", gf |-> "", gz |-> FALSE, pd |-> None,
         d |-> None, k |-> "", c |-> None, s |-> 0, s2 |-> 0, mode |-> "",
         ma |-> None, mb |-> None, mo |-> None, mn |-> None, mx |-> FALSE, mr |-> "",
         al |-> None, op |-> None, ok |-> FALSE, sh |-> FALSE, il |-> FALSE, pi |-> FALSE]

\* the registers at the start of an operation and its first label
Start(o) ==
    CASE o[1] \in {"move", "xchg"} -> [Reg0 EXCEPT !.ma = o[2], !.mb = o[3], !.mx = (o[1] = "xchg")]
      [] o[1] = "splice" -> [Reg0 EXCEPT !.mb = o[2]]
      [] o[1] \in {"walk", "into"} -> [Reg0 EXCEPT !.d = o[2], !.k = o[3], !.mode = o[1]]
      [] o[1] \in {"dgp", "dgps"} -> [Reg0 EXCEPT !.c = o[2]]
      [] o[1] \in {"look", "par"} -> [Reg0 EXCEPT !.d = o[2], !.k = o[3]]
      [] o[1] \in {"dput", "lru", "inval", "ldone"} -> [Reg0 EXCEPT !.x = o[2]]
Entry == [move |-> "mv0", xchg |-> "mv0", splice |-> "sp0", walk |-> "w0", into |-> "w0",
          dgp |-> "g0", dgps |-> "g5", look |-> "l1", dput |-> "dp", lru |-> "s1",
          par |-> "p1", inval |-> "v1", ldone |-> "ld"]

Kids(dd, p) == {c \in Dentries : dd[c].sib = p}
Neg(c) == c.fz \/ c.dead                        \* the count is negative
Idle(c) == ~c.dead /\ c.n = 0                   \* d_idle(): frozen at zero is idle as well
Cnt(c) == IF c.dead THEN 0 ELSE c.n             \* d_count()
Dec(n) == IF n > 0 THEN n - 1 ELSE 0
Even(s) == s - (s % 2)
\* in the hash under a parent and a name
OnChain(x, p, k) == de[x].hash = "yes" /\ de[x].par = p /\ de[x].name = k
\* worth keeping: hashed and not DCACHE_DONTCACHE
Keep(x) == de[x].hash # "no" /\ ~de[x].dc
\* what retain_dentry(dentry, true) does to a dentry that it keeps
Retained(r) == IF r.lru = "none" THEN [r EXCEPT !.lru = "lru"] ELSE [r EXCEPT !.refd = TRUE]

\* t touches the memory of x
Touch(t, x) == IF mem[x].st = "live" \/ t \in mem[x].gpw THEN {} ELSE {"uaf"}
InRcu(o, dl, il, r, u) == o[u].rd > 0 \/ il = u \/ r = u \/ \E x \in Dentries : dl[x] = u
\* the last conjunct of every step: call_rcu() for the dentries in F, and the
\* grace periods stop waiting for whoever left its read-side section
MemStep(F) ==
    mem' = [y \in Dentries |->
        IF y \in F
        THEN [st |-> "rcu", gpw |-> {u \in Tasks : InRcu(own', dlock', ilock', rl', u)}]
        ELSE [mem[y] EXCEPT !.gpw = {u \in @ : InRcu(own', dlock', ilock', rl', u)}]]

Hist(S) == IF TRACK_HIST THEN hist \cup S ELSE hist
\* the increments of dget_not_dead() that wait on the frozen count of x
Waiting(x) == Cardinality({u \in Tasks : reg[u].pd = x})
\* a put left nothing in a frozen count but increments that wait (see
\* PutDec)
PendPut == hist \cap {"put_pend_kill", "put_pend_lru"} # {}
Goto(t, l) == pc' = [pc EXCEPT ![t] = l]
\* the operation of t is over.  td is what it still has to do, rf the
\* references it holds and r its read-side nesting
Fin(t, td, rf, r) ==
    /\ pc' = [pc EXCEPT ![t] = IF td = <<>> THEN "done" ELSE Entry[Head(td)[1]]]
    /\ reg' = [reg EXCEPT ![t] = IF td = <<>> THEN Reg0 ELSE Start(Head(td))]
    /\ own' = [own EXCEPT ![t] = [kind |-> @.kind, refs |-> rf, rd |-> r,
                                  todo |-> IF td = <<>> THEN <<>> ELSE Tail(td)]]
Put(x) == <<O("dput", x, "")>>

\* __d_move() of some task holds ->d_lock of x
MoveLabels == {"m2", "m3", "m4", "m5", "m6", "m7", "m8", "m9", "m10", "m11", "m12", "m13"}
InMove(x) == dlock[x] # NoTask /\ pc[dlock[x]] \in MoveLabels

Hold0(x) == Holds[K1][x] + Holds[K2][x] + Holds[K3][x] + Holds[K4][x] + Holds[K5][x] + Holds[K6][x]
Pinned(x) == IF x = "R" \/ x \in PIN THEN 1 ELSE 0

Init ==
    \E n \in START :
        LET L == Lays[n]
            d0 == De0(L)
            n0 == [x \in Dentries |-> Hold0(x) + Pinned(x)
                                      + (IF FIX_CHILD_REF /\ Kids(d0, x) # {} THEN 1 ELSE 0)]
        IN
        /\ KindsOK(L)
        \* an idle dentry is on the LRU and worth keeping, or it would be gone
        /\ \A x \in Dentries : n0[x] > 0 \/ (d0[x].hash = "yes" /\ d0[x].lru = "lru" /\ ~d0[x].dc)
        /\ cnt = [x \in Dentries |-> [n |-> n0[x], fz |-> FALSE, dead |-> FALSE]]
        /\ dlock = [x \in Dentries |-> NoTask]
        /\ de = d0
        /\ ilock = NoTask
        /\ rl = NoTask
        /\ mem = [x \in Dentries |-> [st |-> "live", gpw |-> {}]]
        /\ pc = [t \in Tasks |-> IF Program[Slot[t]] = <<>> THEN "done"
                                 ELSE Entry[Head(Program[Slot[t]])[1]]]
        /\ reg = [t \in Tasks |-> IF Program[Slot[t]] = <<>> THEN Reg0
                                  ELSE Start(Head(Program[Slot[t]]))]
        /\ own = [t \in Tasks |-> [kind |-> Slot[t], refs |-> Holds[Slot[t]], rd |-> 0,
                                   todo |-> IF Program[Slot[t]] = <<>> THEN <<>>
                                            ELSE Tail(Program[Slot[t]])]]
        /\ bad = {}
        /\ hist = {}

(* ---- dget_not_dead() ---------------------------------------------------- *)
(* entered at "g" with reg.g, and reg.gt and reg.gf where to go with and     *)
(* without the reference                                                     *)

\* atomic: atomic_long_add_negative_relaxed(1).  lockref: the cmpxchg of
\* lockref_get_not_dead(), or of lockref_get_not_zero() with reg.gz, which
\* only goes through while ->d_lock is free, and with the lock held the same
\* under the lock, which is a wait for it
Get(t) ==
    LET x == reg[t].g
        c == cnt[x]
    IN
    /\ pc[t] = "g"
    /\ Atom \/ dlock[x] = NoTask
    /\ IF Atom /\ c.dead
       THEN /\ Goto(t, "gs")
            /\ UNCHANGED <<cnt, reg, own>>
       ELSE IF Atom /\ c.fz
       THEN \* the increment stays in the frozen count
            /\ cnt' = [cnt EXCEPT ![x].n = @ + 1]
            /\ reg' = [reg EXCEPT ![t].pd = x]
            /\ Goto(t, "gs")
            /\ UNCHANGED own
       ELSE IF ~Atom /\ (c.dead \/ (reg[t].gz /\ c.n = 0))
       THEN /\ Goto(t, reg[t].gf)
            /\ UNCHANGED <<cnt, reg, own>>
       ELSE /\ cnt' = [cnt EXCEPT ![x].n = @ + 1]
            /\ own' = [own EXCEPT ![t].refs[x] = @ + 1]
            /\ Goto(t, reg[t].gt)
            /\ UNCHANGED reg
    /\ bad' = bad \cup Touch(t, x)
    /\ hist' = Hist((IF Atom /\ c.fz THEN {"get_frozen"} ELSE {})
                    \cup (IF InMove(x) THEN {"get_mid_" \o reg[t].gt} ELSE {}))
    /\ UNCHANGED <<dlock, de, ilock, rl>>
    /\ MemStep({})

\* dget_not_dead_slowpath(): the count was unfrozen in the meantime
GetSlow(t) ==
    LET x == reg[t].g IN
    /\ pc[t] = "gs"
    /\ IF ~Neg(cnt[x])
       THEN /\ own' = [own EXCEPT ![t].refs[x] = @ + 1]
            /\ reg' = [reg EXCEPT ![t].pd = None]
            /\ Goto(t, reg[t].gt)
       ELSE /\ Goto(t, "gl")
            /\ UNCHANGED <<own, reg>>
    /\ bad' = bad \cup Touch(t, x)
    /\ hist' = Hist(IF Neg(cnt[x]) THEN {}
                    ELSE {"get_unfrozen"}
                         \cup (IF PendPut /\ cnt[x].n = Waiting(x) THEN {"pend_ref"} ELSE {}))
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl>>
    /\ MemStep({})

\* spin_lock(&dentry->d_lock)
GetLock(t) ==
    LET x == reg[t].g IN
    /\ pc[t] = "gl"
    /\ dlock[x] = NoTask
    /\ dlock' = [dlock EXCEPT ![x] = t]
    /\ Goto(t, "gk")
    /\ bad' = bad \cup Touch(t, x)
    /\ UNCHANGED <<cnt, de, ilock, rl, reg, own, hist>>
    /\ MemStep({})

\* with the lock: dead, or the increment is a reference now; spin_unlock()
GetLocked(t) ==
    LET x == reg[t].g
        c == cnt[x]
    IN
    /\ pc[t] = "gk"
    /\ dlock' = [dlock EXCEPT ![x] = NoTask]
    /\ IF c.dead
       THEN /\ Goto(t, reg[t].gf)
            /\ UNCHANGED own
       ELSE /\ own' = [own EXCEPT ![t].refs[x] = @ + 1]
            /\ Goto(t, reg[t].gt)
    /\ reg' = [reg EXCEPT ![t].pd = None]
    /\ bad' = bad \cup Touch(t, x) \cup (IF c.fz THEN {"warn"} ELSE {})
    /\ hist' = Hist(IF c.dead THEN {"get_dead"}
                    ELSE {"get_waited"}
                         \cup (IF PendPut /\ c.n = Waiting(x) THEN {"pend_ref"} ELSE {}))
    /\ UNCHANGED <<cnt, de, ilock, rl>>
    /\ MemStep({})

(* ---- dput() ------------------------------------------------------------- *)

\* fast_dput(): atomic_long_dec_return_release().  lockref:
\* lockref_put_return(), which doesn't go through while ->d_lock is held.
\* A count that the decrement leaves frozen is fast_dput_slowpath()'s: with
\* no reference left in it the put was the last one and waits for whoever
\* holds ->d_lock, else it is done.  An increment of dget_not_dead() that
\* waits counts as well.  PUT_WAIT = "always": it waits whatever is left;
\* "never": it is done whatever is left
PutDec(t) ==
    LET x == reg[t].x
        c == cnt[x]
        frozen == Atom /\ c.fz
        wait == frozen /\ (PUT_WAIT = "always" \/ (PUT_WAIT = "last" /\ c.n <= 1))
        \* the witnesses of a put that is done: who froze the count, and
        \* whether a reference is left in it or only increments that wait
        who == IF dlock[x] # NoTask /\ pc[dlock[x]] = "s3" THEN "lru" ELSE "kill"
        left == {(IF c.n - 1 > Waiting(x) THEN "put_left_" ELSE "put_pend_") \o who}
    IN
    /\ pc[t] = "dp"
    /\ IF Atom \/ (dlock[x] = NoTask /\ c.n > 0 /\ ~c.dead)
       THEN /\ cnt' = [cnt EXCEPT ![x].n = Dec(@)]
            /\ IF wait
               THEN \* frozen: wait for whoever holds ->d_lock
                    /\ own' = [own EXCEPT ![t].refs[x] = Dec(@), ![t].rd = @ + 1]
                    /\ Goto(t, "dl")
                    /\ UNCHANGED reg
               ELSE IF c.n = 1 /\ ~frozen
               THEN /\ own' = [own EXCEPT ![t].refs[x] = Dec(@), ![t].rd = @ + 1]
                    /\ Goto(t, "dr")
                    /\ UNCHANGED reg
               ELSE Fin(t, own[t].todo, [own[t].refs EXCEPT ![x] = Dec(@)], own[t].rd)
       ELSE /\ own' = [own EXCEPT ![t].rd = @ + 1]
            /\ Goto(t, "dl0")
            /\ UNCHANGED <<cnt, reg>>
    /\ bad' = bad \cup Touch(t, x) \cup (IF Atom /\ (c.dead \/ c.n = 0) THEN {"warn"} ELSE {})
    /\ hist' = Hist((IF frozen THEN {"put_frozen"} ELSE {})
                    \cup (IF frozen /\ ~wait /\ c.n > 1 THEN left ELSE {})
                    \cup (IF Atom /\ InMove(x) THEN {"put_mid"} ELSE {}))
    /\ UNCHANGED <<dlock, de, ilock, rl>>
    /\ MemStep({})

\* retain_dentry(dentry, false): the last reference is gone, and without the
\* lock the dentry can only be left alone
PutLook(t) ==
    LET x == reg[t].x IN
    /\ pc[t] = "dr"
    /\ IF Keep(x) /\ de[x].lru # "none" /\ de[x].refd
       THEN Fin(t, own[t].todo, own[t].refs, own[t].rd - 1)
       ELSE /\ Goto(t, "dl")
            /\ UNCHANGED <<reg, own>>
    /\ bad' = bad \cup Touch(t, x)
    /\ hist' = Hist(IF Keep(x) /\ de[x].lru # "none" /\ de[x].refd THEN {"retain_lockless"} ELSE {})
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl>>
    /\ MemStep({})

\* fast_dput_slowpath(): spin_lock().  lockref, when lockref_put_return() didn't
\* go through: the decrement with the lock held
PutLock(t) ==
    LET x == reg[t].x
        c == cnt[x]
        late == pc[t] = "dl0"
    IN
    /\ pc[t] \in {"dl", "dl0"}
    /\ dlock[x] = NoTask
    /\ dlock' = [dlock EXCEPT ![x] = t]
    /\ cnt' = IF late THEN [cnt EXCEPT ![x].n = Dec(@)] ELSE cnt
    /\ own' = [own EXCEPT ![t].refs[x] = IF late THEN Dec(@) ELSE @, ![t].rd = @ - 1]
    /\ Goto(t, "dk")
    /\ bad' = bad \cup Touch(t, x) \cup (IF late /\ (c.dead \/ c.n = 0) THEN {"warn"} ELSE {})
    /\ UNCHANGED <<reg, de, ilock, rl, hist>>
    /\ MemStep({})

\* with the lock: somebody else has it now or it was killed, or it is worth
\* keeping (retain_dentry(dentry, true)), or finish_dput()
PutLocked(t) ==
    LET x == reg[t].x
        c == cnt[x]
        busy == IF Atom THEN ~Idle(c) ELSE c.dead \/ c.n > 0
    IN
    /\ pc[t] = "dk"
    /\ IF busy \/ Keep(x)
       THEN /\ dlock' = [dlock EXCEPT ![x] = NoTask]
            /\ de' = IF busy THEN de ELSE [de EXCEPT ![x] = Retained(@)]
            /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
       ELSE /\ Goto(t, "k1")
            /\ UNCHANGED <<dlock, de, reg, own>>
    /\ hist' = Hist((IF busy THEN {"put_busy"} ELSE {})
                    \cup (IF ~busy /\ Keep(x) /\ de[x].lru = "none" /\ "pend_ref" \in hist
                          THEN {"pend_add"} ELSE {}))
    /\ UNCHANGED <<cnt, ilock, rl, bad>>
    /\ MemStep({})

(* ---- dentry_kill() ------------------------------------------------------ *)
(* entered at "k1" with ->d_lock of reg.x held; reg.sh: this is              *)
(* shrink_kill(), which doesn't ask whether a parent is worth keeping        *)

\* lock_for_kill(): d_set_need_lock_if_idle().  lockref, or KILL = "look": a
\* look at the count
Kill1(t) ==
    LET x == reg[t].x
        c == cnt[x]
        fz == Atom /\ KILL = "freeze"
    IN
    /\ pc[t] = "k1"
    /\ IF c.dead \/ (c.n > 0 /\ ~fz)
       THEN \* busy, or dead already
            /\ dlock' = [dlock EXCEPT ![x] = NoTask]
            /\ ilock' = IF reg[t].il THEN NoTask ELSE ilock
            /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
            /\ UNCHANGED cnt
       ELSE /\ cnt' = IF fz THEN [cnt EXCEPT ![x].fz = TRUE] ELSE cnt
            /\ Goto(t, IF c.n > 0 THEN "k1u" ELSE "k2")
            /\ UNCHANGED <<dlock, ilock, reg, own>>
    /\ hist' = Hist(IF c.dead \/ c.n > 0 THEN {"kill_refused"} ELSE {})
    /\ UNCHANGED <<de, rl, bad>>
    /\ MemStep({})

\* d_set_need_lock_if_idle() found references: d_clear_need_lock(), spin_unlock()
Kill1u(t) ==
    LET x == reg[t].x IN
    /\ pc[t] = "k1u"
    /\ cnt' = [cnt EXCEPT ![x].fz = FALSE]
    /\ dlock' = [dlock EXCEPT ![x] = NoTask]
    /\ ilock' = IF reg[t].il THEN NoTask ELSE ilock
    /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
    /\ UNCHANGED <<de, rl, bad, hist>>
    /\ MemStep({})

\* ->i_lock of the inode: spin_trylock(), or unfreeze, rcu_read_lock() and
\* spin_unlock() to take the two in order
Kill2(t) ==
    LET x == reg[t].x IN
    /\ pc[t] = "k2"
    /\ IF de[x].ino # "I" \/ reg[t].il
       THEN /\ Goto(t, "k3")
            /\ UNCHANGED <<cnt, dlock, ilock, reg, own>>
       ELSE IF ilock = NoTask
       THEN /\ ilock' = t
            /\ reg' = [reg EXCEPT ![t].il = TRUE]
            /\ Goto(t, "k3")
            /\ UNCHANGED <<cnt, dlock, own>>
       ELSE /\ cnt' = [cnt EXCEPT ![x].fz = FALSE]
            /\ dlock' = [dlock EXCEPT ![x] = NoTask]
            /\ own' = [own EXCEPT ![t].rd = @ + 1]
            /\ Goto(t, "k2a")
            /\ UNCHANGED <<ilock, reg>>
    /\ UNCHANGED <<de, rl, bad, hist>>
    /\ MemStep({})

\* spin_lock(&inode->i_lock)
Kill2a(t) ==
    /\ pc[t] = "k2a"
    /\ ilock = NoTask
    /\ ilock' = t
    /\ reg' = [reg EXCEPT ![t].il = TRUE]
    /\ Goto(t, "k2b")
    /\ UNCHANGED <<cnt, dlock, de, rl, own, bad, hist>>
    /\ MemStep({})

\* spin_lock(&dentry->d_lock), the inode may be gone, rcu_read_unlock(); then
\* d_set_need_lock_if_idle() again
Kill2b(t) ==
    LET x == reg[t].x IN
    /\ pc[t] = "k2b"
    /\ dlock[x] = NoTask
    /\ dlock' = [dlock EXCEPT ![x] = t]
    /\ ilock' = IF de[x].ino = "I" THEN ilock ELSE NoTask
    /\ reg' = [reg EXCEPT ![t].il = (de[x].ino = "I")]
    /\ own' = [own EXCEPT ![t].rd = @ - 1]
    /\ Goto(t, "k1")
    /\ bad' = bad \cup Touch(t, x)
    /\ UNCHANGED <<cnt, de, rl, hist>>
    /\ MemStep({})

\* d_mark_dead(), off the LRU unless a shrink list has it, __d_drop()
Kill3(t) ==
    LET x == reg[t].x IN
    /\ pc[t] = "k3"
    /\ cnt' = [cnt EXCEPT ![x] = [n |-> 0, fz |-> FALSE, dead |-> TRUE]]
    /\ de' = [de EXCEPT ![x].lru = IF @ = "lru" THEN "none" ELSE @,
                        ![x].hash = "no",
                        ![x].seq = IF de[x].hash = "no" THEN @ ELSE @ + 2]
    /\ Goto(t, "k4")
    /\ bad' = bad \cup (IF cnt[x].dead THEN {"kill_twice"} ELSE {})
    /\ hist' = Hist({"killed_" \o x})
    /\ UNCHANGED <<dlock, ilock, rl, reg, own>>
    /\ MemStep({})

\* dentry_unlink_inode() or spin_unlock()
Kill4(t) ==
    LET x == reg[t].x IN
    /\ pc[t] = "k4"
    /\ de' = IF de[x].ino = "none" THEN de ELSE [de EXCEPT ![x].ino = "none", ![x].seq = @ + 2]
    /\ dlock' = [dlock EXCEPT ![x] = NoTask]
    /\ ilock' = IF reg[t].il THEN NoTask ELSE ilock
    /\ reg' = [reg EXCEPT ![t].il = FALSE]
    /\ Goto(t, IF de[x].par = x THEN "k6" ELSE "k5")
    /\ UNCHANGED <<cnt, rl, own, bad, hist>>
    /\ MemStep({})

\* parent = dentry->d_parent, spin_lock(&parent->d_lock)
Kill5(t) ==
    LET x == reg[t].x
        p == de[x].par
    IN
    /\ pc[t] = "k5"
    /\ dlock[p] = NoTask
    /\ dlock' = [dlock EXCEPT ![p] = t]
    /\ reg' = [reg EXCEPT ![t].p = p]
    /\ Goto(t, "k6")
    /\ bad' = bad \cup Touch(t, p)
    /\ UNCHANGED <<cnt, de, ilock, rl, own, hist>>
    /\ MemStep({})

\* spin_lock(&dentry->d_lock).  LOOK_PARENT = "before": and a look at the
\* count of the parent, which is one if only its children hold it
Kill6(t) ==
    LET x == reg[t].x
        p == reg[t].p
    IN
    /\ pc[t] = "k6"
    /\ dlock[x] = NoTask
    /\ dlock' = [dlock EXCEPT ![x] = t]
    /\ reg' = [reg EXCEPT ![t].pi = (p # None /\ Kids(de, p) = {x} /\ ~Neg(cnt[p]) /\ cnt[p].n = 1)]
    /\ Goto(t, "k7")
    /\ UNCHANGED <<cnt, de, ilock, rl, own, bad, hist>>
    /\ MemStep({})

\* dentry_unlist(): DCACHE_DENTRY_KILLED and d_del_child(), which drops the
\* reference of the parent with its last child; spin_unlock(); dentry_free()
\* unless a shrink list has the dentry
Kill7(t) ==
    LET x == reg[t].x
        p == de[x].sib
        drop == p # None /\ Kids(de, p) = {x} /\ FIX_CHILD_REF /\ FIX_CHILD_PUT
    IN
    /\ pc[t] = "k7"
    /\ de' = [de EXCEPT ![x].killed = TRUE, ![x].sib = None]
    /\ cnt' = IF drop THEN [cnt EXCEPT ![p].n = Dec(@)] ELSE cnt
    /\ dlock' = [dlock EXCEPT ![x] = NoTask]
    /\ Goto(t, "k8")
    /\ hist' = Hist(IF drop THEN {"last_child"} ELSE {})
    /\ UNCHANGED <<ilock, rl, reg, own, bad>>
    /\ MemStep(IF de[x].lru = "shrink" THEN {} ELSE {x})

\* the parent: busy, or it is the caller's to deal with
Kill8(t) ==
    LET p == reg[t].p
        idle == IF p = None THEN FALSE
                ELSE IF LOOK_PARENT = "before" THEN reg[t].pi
                ELSE IF Atom THEN Idle(cnt[p])
                ELSE ~cnt[p].dead /\ cnt[p].n = 0
    IN
    /\ pc[t] = "k8"
    /\ IF p # None /\ idle /\ FIX_KILL_UP
       THEN /\ reg' = [reg EXCEPT ![t].x = p, ![t].p = None, ![t].pi = FALSE]
            /\ Goto(t, IF reg[t].sh THEN "k1" ELSE "kr")
            /\ UNCHANGED <<dlock, own>>
       ELSE /\ dlock' = IF p = None THEN dlock ELSE [dlock EXCEPT ![p] = NoTask]
            /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
    /\ hist' = Hist(IF p # None /\ idle THEN {"parent_idle"} ELSE {})
    /\ UNCHANGED <<cnt, de, ilock, rl, bad>>
    /\ MemStep({})

\* finish_dput(): retain_dentry(parent, true), or the parent is killed too
KillUp(t) ==
    LET x == reg[t].x IN
    /\ pc[t] = "kr"
    /\ IF Keep(x)
       THEN /\ de' = [de EXCEPT ![x] = Retained(@)]
            /\ dlock' = [dlock EXCEPT ![x] = NoTask]
            /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
       ELSE /\ Goto(t, "k1")
            /\ UNCHANGED <<de, dlock, reg, own>>
    /\ hist' = Hist(IF Keep(x) THEN {"parent_kept"} ELSE {})
    /\ UNCHANGED <<cnt, ilock, rl, bad>>
    /\ MemStep({})

(* ---- __d_move() --------------------------------------------------------- *)
(* entered at "m1" with reg.ma, reg.mb, reg.mo (the old parent, ma itself    *)
(* for a root), reg.mn (the parent of mb), reg.mx and reg.mr, and with       *)
(* rename_lock held                                                          *)

\* d_move(), d_exchange(): write_seqlock(&rename_lock)
MoveLock(t) ==
    /\ pc[t] = "mv0"
    /\ rl = NoTask
    /\ rl' = t
    /\ reg' = [reg EXCEPT ![t].mo = de[reg[t].ma].par, ![t].mn = de[reg[t].mb].par, ![t].mr = "mv9"]
    /\ Goto(t, "m1")
    /\ UNCHANGED <<cnt, dlock, de, ilock, own, bad, hist>>
    /\ MemStep({})

\* spin_lock(&target->d_parent->d_lock)
Move1(t) ==
    LET r == reg[t] IN
    /\ pc[t] = "m1"
    /\ IF FIX_MOVE_LOCKS
       THEN /\ dlock[r.mn] = NoTask
            /\ dlock' = [dlock EXCEPT ![r.mn] = t]
            /\ Goto(t, IF r.mo \in {r.ma, r.mn} THEN "m3" ELSE "m2")
       ELSE /\ Goto(t, "m3")
            /\ UNCHANGED dlock
    /\ UNCHANGED <<cnt, de, ilock, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* spin_lock_nested(&old_parent->d_lock)
Move2(t) ==
    LET r == reg[t] IN
    /\ pc[t] = "m2"
    /\ dlock[r.mo] = NoTask
    /\ dlock' = [dlock EXCEPT ![r.mo] = t]
    /\ Goto(t, "m3")
    /\ UNCHANGED <<cnt, de, ilock, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* spin_lock_nested(&dentry->d_lock)
Move3(t) ==
    LET r == reg[t] IN
    /\ pc[t] = "m3"
    /\ dlock[r.ma] = NoTask
    /\ dlock' = [dlock EXCEPT ![r.ma] = t]
    /\ Goto(t, "m4")
    /\ UNCHANGED <<cnt, de, ilock, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* spin_lock_nested(&target->d_lock)
Move4(t) ==
    LET r == reg[t] IN
    /\ pc[t] = "m4"
    /\ dlock[r.mb] = NoTask
    /\ dlock' = [dlock EXCEPT ![r.mb] = t]
    /\ Goto(t, "m5")
    /\ UNCHANGED <<cnt, de, ilock, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* a target that is in the in-lookup hash leaves it (__d_lookup_unhash());
\* write_seqcount_begin() of both
Move5(t) ==
    LET r == reg[t]
        w == IF FIX_MOVE_SEQ THEN 1 ELSE 0
    IN
    /\ pc[t] = "m5"
    /\ de' = [de EXCEPT ![r.ma].seq = @ + w, ![r.mb].seq = @ + w, ![r.mb].inl = FALSE]
    /\ Goto(t, "m6")
    /\ UNCHANGED <<cnt, dlock, ilock, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* ___d_drop() of both, ->d_parent, the name; the target is unhashed for
\* good, or with the exchange it gets the parent and the name of the dentry
Move6(t) ==
    LET r == reg[t]
        off(h) == IF h = "yes" THEN "off" ELSE h
    IN
    /\ pc[t] = "m6"
    /\ de' = IF r.mx
             THEN [de EXCEPT ![r.ma].par = r.mn, ![r.ma].name = de[r.mb].name, ![r.ma].hash = off(@),
                             ![r.mb].par = r.mo, ![r.mb].name = de[r.ma].name, ![r.mb].hash = off(@)]
             ELSE [de EXCEPT ![r.ma].par = r.mn, ![r.ma].name = de[r.mb].name, ![r.ma].hash = off(@),
                             ![r.mb].hash = "no"]
    /\ Goto(t, IF r.mx THEN "m7" ELSE "m9")
    /\ UNCHANGED <<cnt, dlock, ilock, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* the exchange: d_del_child(dentry->d_parent, target)
Move7(t) ==
    LET r == reg[t]
        drop == Kids(de, r.mn) = {r.mb} /\ FIX_CHILD_REF /\ FIX_CHILD_PUT
    IN
    /\ pc[t] = "m7"
    /\ de' = [de EXCEPT ![r.mb].sib = None]
    /\ cnt' = IF drop THEN [cnt EXCEPT ![r.mn].n = Dec(@)] ELSE cnt
    /\ Goto(t, "m8")
    /\ hist' = Hist(IF drop THEN {"xchg_dip"} ELSE {})
    /\ UNCHANGED <<dlock, ilock, rl, reg, own, bad>>
    /\ MemStep({})

\* the exchange: d_add_child(old_parent, target), __d_rehash(target)
Move8(t) ==
    LET r == reg[t]
        take == Kids(de, r.mo) = {} /\ FIX_CHILD_REF
    IN
    /\ pc[t] = "m8"
    /\ de' = [de EXCEPT ![r.mb].sib = r.mo, ![r.mb].hash = "yes"]
    /\ cnt' = IF take THEN [cnt EXCEPT ![r.mo].n = @ + 1] ELSE cnt
    /\ Goto(t, "m9")
    /\ UNCHANGED <<dlock, ilock, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* d_del_child(old_parent, dentry), unless the dentry was a root
Move9(t) ==
    LET r == reg[t]
        drop == r.ma # r.mo /\ Kids(de, r.mo) = {r.ma} /\ FIX_CHILD_REF /\ FIX_CHILD_PUT
    IN
    /\ pc[t] = "m9"
    /\ de' = [de EXCEPT ![r.ma].sib = None]
    /\ cnt' = IF drop THEN [cnt EXCEPT ![r.mo].n = Dec(@)] ELSE cnt
    /\ Goto(t, "m10")
    /\ hist' = Hist(IF drop THEN {"moved_last"} ELSE {})
    /\ UNCHANGED <<dlock, ilock, rl, reg, own, bad>>
    /\ MemStep({})

\* d_add_child(dentry->d_parent, dentry)
Move10(t) ==
    LET r == reg[t]
        take == Kids(de, r.mn) = {} /\ FIX_CHILD_REF
    IN
    /\ pc[t] = "m10"
    /\ de' = [de EXCEPT ![r.ma].sib = r.mn]
    /\ cnt' = IF take THEN [cnt EXCEPT ![r.mn].n = @ + 1] ELSE cnt
    /\ Goto(t, "m11")
    /\ UNCHANGED <<dlock, ilock, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* WARN_ON(!d_count(old_parent)): whoever moves the last child out of a
\* directory has it pinned
Move11(t) ==
    LET r == reg[t] IN
    /\ pc[t] = "m11"
    /\ bad' = bad \cup (IF Cnt(cnt[r.mo]) = 0 THEN {"move_warn"} ELSE {})
    /\ Goto(t, "m12")
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, reg, own, hist>>
    /\ MemStep({})

\* __d_rehash(dentry), write_seqcount_end() of both
Move12(t) ==
    LET r == reg[t]
        w == IF FIX_MOVE_SEQ THEN 1 ELSE 0
    IN
    /\ pc[t] = "m12"
    /\ de' = [de EXCEPT ![r.ma].hash = "yes", ![r.ma].seq = @ + w, ![r.mb].seq = @ + w]
    /\ Goto(t, "m13")
    /\ UNCHANGED <<cnt, dlock, ilock, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* the four spin_unlock()
Move13(t) ==
    /\ pc[t] = "m13"
    /\ dlock' = [x \in Dentries |-> IF dlock[x] = t THEN NoTask ELSE dlock[x]]
    /\ Goto(t, reg[t].mr)
    /\ UNCHANGED <<cnt, de, ilock, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* write_sequnlock(&rename_lock)
MoveUnlock(t) ==
    /\ pc[t] = "mv9"
    /\ rl' = NoTask
    /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
    /\ hist' = Hist({"moved"})
    /\ UNCHANGED <<cnt, dlock, de, ilock, bad>>
    /\ MemStep({})

(* ---- d_splice_alias() --------------------------------------------------- *)
(* of the inode I for reg.mb, the dentry of a lookup                         *)

\* spin_lock(&inode->i_lock)
Splice0(t) ==
    /\ pc[t] = "sp0"
    /\ ilock = NoTask
    /\ ilock' = t
    /\ Goto(t, "sp1")
    /\ UNCHANGED <<cnt, dlock, de, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* __d_find_dir_alias(): the alias, and dget_alias_ilocked() of it
Splice1(t) ==
    LET al == {x \in Dentries : de[x].ino = "I"} IN
    /\ pc[t] = "sp1"
    /\ IF al = {}
       THEN /\ Goto(t, "sa1")
            /\ UNCHANGED reg
       ELSE \E x \in al :
            /\ reg' = [reg EXCEPT ![t].al = x, ![t].g = x, ![t].gt = "sp2", ![t].gf = "spf"]
            /\ Goto(t, IF FIX_SPLICE_REF THEN "g" ELSE "sp2")
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, own, bad, hist>>
    /\ MemStep({})

\* dget_alias_ilocked() failed: ->i_lock keeps an alias from being killed
SpliceFail(t) ==
    /\ pc[t] = "spf"
    /\ bad' = bad \cup {"alias_fail"}
    /\ Goto(t, "sa1")
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, reg, own, hist>>
    /\ MemStep({})

\* spin_unlock(&inode->i_lock)
Splice2(t) ==
    /\ pc[t] = "sp2"
    /\ ilock' = NoTask
    /\ Goto(t, "sp3")
    /\ UNCHANGED <<cnt, dlock, de, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* write_seqlock(&rename_lock)
Splice3(t) ==
    /\ pc[t] = "sp3"
    /\ rl = NoTask
    /\ rl' = t
    /\ Goto(t, "sp4")
    /\ UNCHANGED <<cnt, dlock, de, ilock, reg, own, bad, hist>>
    /\ MemStep({})

\* a root is moved as it is.  Otherwise old_parent = dget(new->d_parent);
\* lockref_get() waits for ->d_lock
Splice4(t) ==
    LET r == reg[t]
        a == r.al
        p == de[a].par
    IN
    /\ pc[t] = "sp4"
    /\ bad' = bad \cup Touch(t, a)
    /\ IF p = a
       THEN /\ reg' = [reg EXCEPT ![t].ma = a, ![t].mo = a, ![t].mn = de[r.mb].par, ![t].mx = FALSE,
                                  ![t].mr = "sp7", ![t].ok = TRUE]
            /\ Goto(t, "m1")
            /\ UNCHANGED <<cnt, own>>
       ELSE IF FIX_MOVE_PIN
       THEN /\ Atom \/ dlock[p] = NoTask
            /\ cnt' = [cnt EXCEPT ![p].n = @ + 1]
            /\ own' = [own EXCEPT ![t].refs[p] = @ + 1]
            /\ reg' = [reg EXCEPT ![t].op = p]
            /\ Goto(t, "sp5")
       ELSE /\ Goto(t, "sp5")
            /\ UNCHANGED <<cnt, own, reg>>
    /\ UNCHANGED <<dlock, de, ilock, rl, hist>>
    /\ MemStep({})

\* __d_unalias(): the same parent needs no locks, otherwise the two trylocks
\* go through or they don't
Splice5(t) ==
    LET r == reg[t]
        a == r.al
        go == [reg EXCEPT ![t].ma = a, ![t].mo = de[a].par, ![t].mn = de[r.mb].par, ![t].mx = FALSE,
                          ![t].mr = "sp7", ![t].ok = TRUE]
    IN
    /\ pc[t] = "sp5"
    /\ \/ /\ reg' = go
          /\ Goto(t, "m1")
       \/ /\ de[a].par # de[r.mb].par
          /\ Goto(t, "sp7")
          /\ UNCHANGED reg
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, own, bad, hist>>
    /\ MemStep({})

\* write_sequnlock(&rename_lock); then dput(new) if it wasn't moved, and
\* dput(old_parent); the caller ends its lookup (d_lookup_done()), drops the
\* dentry of its lookup and has the alias
Splice7(t) ==
    LET r == reg[t]
        td == own[t].todo
        alias == IF FIX_SPLICE_REF THEN Put(r.al) ELSE <<>>
        oldp == IF r.op = None THEN <<>> ELSE Put(r.op)
    IN
    /\ pc[t] = "sp7"
    /\ rl' = NoTask
    /\ Fin(t, IF r.ok THEN oldp \o <<Head(td)>> \o alias \o Tail(td)
              ELSE alias \o oldp \o <<O("ldone", r.mb, "")>> \o td,
           own[t].refs, own[t].rd)
    /\ hist' = Hist(IF r.ok THEN {"spliced"} ELSE {"splice_stale"})
    /\ UNCHANGED <<cnt, dlock, de, ilock, bad>>
    /\ MemStep({})

\* no alias: __d_add() with ->i_lock held: spin_lock(&dentry->d_lock)
Add1(t) ==
    LET x == reg[t].mb IN
    /\ pc[t] = "sa1"
    /\ dlock[x] = NoTask
    /\ dlock' = [dlock EXCEPT ![x] = t]
    /\ Goto(t, "sa2")
    /\ UNCHANGED <<cnt, de, ilock, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* __d_lookup_unhash(), __d_instantiate(), __d_rehash(), the two spin_unlock()
Add2(t) ==
    LET x == reg[t].mb IN
    /\ pc[t] = "sa2"
    /\ de' = [de EXCEPT ![x].ino = "I", ![x].seq = @ + 2, ![x].hash = "yes", ![x].inl = FALSE]
    /\ dlock' = [dlock EXCEPT ![x] = NoTask]
    /\ ilock' = NoTask
    /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
    /\ hist' = Hist({"added"})
    /\ UNCHANGED <<cnt, rl, bad>>
    /\ MemStep({})

(* ---- the RCU path walk -------------------------------------------------- *)
(* of the name reg.k in the directory reg.d, which the walk stands in        *)
(* without a reference                                                       *)

\* the walk got to the directory: its ->d_seq, as nd->seq
Walk0(t) ==
    LET X == reg[t].d IN
    /\ pc[t] = "w0"
    /\ IF de[X].hash # "yes" \/ cnt[X].dead
       THEN \* nothing leads there anymore
            Fin(t, own[t].todo, own[t].refs, own[t].rd)
       ELSE /\ reg' = [reg EXCEPT ![t].s = Even(de[X].seq)]
            /\ own' = [own EXCEPT ![t].rd = @ + 1]
            /\ Goto(t, "w1")
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, bad, hist>>
    /\ MemStep({})

\* __d_lookup_rcu(): a dentry on the chain
Walk1(t) ==
    LET X == reg[t].d
        C == {c \in Dentries : OnChain(c, X, reg[t].k)}
    IN
    /\ pc[t] = "w1"
    /\ IF C = {}
       THEN /\ reg' = [reg EXCEPT ![t].g = X, ![t].gt = "wn", ![t].gf = "wa"]
            /\ Goto(t, "g")
       ELSE \E c \in C :
            /\ reg' = [reg EXCEPT ![t].c = c]
            /\ Goto(t, "w2")
    /\ bad' = bad \cup Touch(t, X)
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, own, hist>>
    /\ MemStep({})

\* raw_seqcount_begin(&dentry->d_seq)
Walk2(t) ==
    LET c == reg[t].c IN
    /\ pc[t] = "w2"
    /\ reg' = [reg EXCEPT ![t].s2 = Even(de[c].seq)]
    /\ Goto(t, "w3")
    /\ bad' = bad \cup Touch(t, c)
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, own, hist>>
    /\ MemStep({})

\* dentry->d_parent != parent
Walk3(t) ==
    LET r == reg[t] IN
    /\ pc[t] = "w3"
    /\ IF de[r.c].par = r.d
       THEN /\ Goto(t, "w4")
            /\ UNCHANGED reg
       ELSE \* not this one, and no other: try_to_unlazy()
            /\ reg' = [reg EXCEPT ![t].g = r.d, ![t].gt = "wn", ![t].gf = "wa"]
            /\ Goto(t, "g")
    /\ bad' = bad \cup Touch(t, r.c)
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, own, hist>>
    /\ MemStep({})

\* the name and d_unhashed()
Walk4(t) ==
    LET r == reg[t] IN
    /\ pc[t] = "w4"
    /\ IF de[r.c].name = r.k /\ de[r.c].hash # "no"
       THEN /\ Goto(t, "w6")
            /\ UNCHANGED reg
       ELSE /\ reg' = [reg EXCEPT ![t].g = r.d, ![t].gt = "wn", ![t].gf = "wa"]
            /\ Goto(t, "g")
    /\ bad' = bad \cup Touch(t, r.c)
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, own, hist>>
    /\ MemStep({})

\* lookup_fast(): read_seqcount_retry(&parent->d_seq, nd->seq).  Then
\* try_to_unlazy_next() takes the parent first, and a walk that steps into
\* the child takes the child alone later
Walk6(t) ==
    LET r == reg[t] IN
    /\ pc[t] = "w6"
    /\ IF de[r.d].seq # r.s
       THEN Fin(t, own[t].todo, own[t].refs, own[t].rd - 1)
       ELSE /\ reg' = IF r.mode = "into"
                      THEN [reg EXCEPT ![t].g = r.c, ![t].gt = "w9", ![t].gf = "wa"]
                      ELSE [reg EXCEPT ![t].g = r.d, ![t].gt = "w8", ![t].gf = "wa"]
            /\ Goto(t, "g")
            /\ UNCHANGED own
    /\ bad' = bad \cup Touch(t, r.d)
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, hist>>
    /\ MemStep({})

\* try_to_unlazy_next(): the parent is held, now the child
Walk8(t) ==
    /\ pc[t] = "w8"
    /\ reg' = [reg EXCEPT ![t].g = reg[t].c, ![t].gt = "w9", ![t].gf = "wb"]
    /\ Goto(t, "g")
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, own, bad, hist>>
    /\ MemStep({})

\* read_seqcount_retry(&dentry->d_seq, nd->next_seq): the walk has what it
\* looked for, or it drops what it took
Walk9(t) ==
    LET r == reg[t]
        same == de[r.c].seq = r.s2 \/ ~FIX_WALK_SEQ
        mine == Put(r.c) \o (IF r.mode = "into" THEN <<>> ELSE Put(r.d))
        there == de[r.c].par = r.d /\ de[r.c].name = r.k /\ de[r.c].hash = "yes"
    IN
    /\ pc[t] = "w9"
    /\ Fin(t, mine \o own[t].todo, own[t].refs, own[t].rd - 1)
    /\ bad' = bad \cup (IF same /\ ~there THEN {"walk_wrong"} ELSE {})
    /\ hist' = Hist(IF same THEN {"walk_ok"} ELSE {"walk_retry"})
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl>>
    /\ MemStep({})

\* a get failed: the dentry is dead.  Leave RCU mode with what is held
WalkOut(t) ==
    LET r == reg[t] IN
    /\ pc[t] \in {"wa", "wb"}
    /\ Fin(t, (IF pc[t] = "wb" THEN Put(r.d) ELSE <<>>) \o own[t].todo, own[t].refs, own[t].rd - 1)
    /\ hist' = Hist({"walk_dead"})
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, bad>>
    /\ MemStep({})

\* nothing found: try_to_unlazy() took the directory, and the walk goes on
\* in ref-walk mode, which is __d_lookup()
WalkNone(t) ==
    /\ pc[t] = "wn"
    /\ Fin(t, Put(reg[t].d) \o own[t].todo, own[t].refs, own[t].rd - 1)
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, bad, hist>>
    /\ MemStep({})

(* ---- dget_parent() ------------------------------------------------------ *)
(* of reg.c, which the task holds                                            *)

\* rcu_read_lock(), raw_seqcount_begin(&dentry->d_seq)
Parent0(t) ==
    /\ pc[t] = "g0"
    /\ reg' = [reg EXCEPT ![t].s = Even(de[reg[t].c].seq)]
    /\ own' = [own EXCEPT ![t].rd = @ + 1]
    /\ Goto(t, "g1")
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, bad, hist>>
    /\ MemStep({})

\* ret = READ_ONCE(dentry->d_parent); then dget_not_dead(ret), which is
\* lockref_get_not_zero() in the base
Parent1(t) ==
    LET p == de[reg[t].c].par IN
    /\ pc[t] = "g1"
    /\ reg' = [reg EXCEPT ![t].p = p, ![t].g = p, ![t].gt = "g3", ![t].gf = "g3f", ![t].gz = ~Atom]
    /\ Goto(t, "g")
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, own, bad, hist>>
    /\ MemStep({})

\* rcu_read_unlock(); read_seqcount_retry(&dentry->d_seq, seq): the parent,
\* or dput(ret) and the second half
Parent3(t) ==
    LET r == reg[t]
        same == de[r.c].seq = r.s \/ ~FIX_PARENT_SEQ
    IN
    /\ pc[t] = "g3"
    /\ Fin(t, Put(r.p) \o (IF same THEN <<>> ELSE <<O("dgps", r.c, "")>>) \o own[t].todo,
           own[t].refs, own[t].rd - 1)
    /\ bad' = bad \cup (IF same /\ de[r.c].par # r.p THEN {"parent_wrong"} ELSE {})
    /\ hist' = Hist(IF same THEN {"parent_fast"} ELSE {"parent_retry"})
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl>>
    /\ MemStep({})

\* no reference: rcu_read_unlock() and the second half
Parent3f(t) ==
    /\ pc[t] = "g3f"
    /\ own' = [own EXCEPT ![t].rd = @ - 1]
    /\ Goto(t, "g5")
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, reg, bad, hist>>
    /\ MemStep({})

\* rcu_read_lock(), ret = dentry->d_parent
Parent5(t) ==
    /\ pc[t] = "g5"
    /\ reg' = [reg EXCEPT ![t].p = de[reg[t].c].par]
    /\ own' = [own EXCEPT ![t].rd = @ + 1]
    /\ Goto(t, "g6")
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, bad, hist>>
    /\ MemStep({})

\* spin_lock(&ret->d_lock)
Parent6(t) ==
    LET p == reg[t].p IN
    /\ pc[t] = "g6"
    /\ dlock[p] = NoTask
    /\ dlock' = [dlock EXCEPT ![p] = t]
    /\ Goto(t, "g7")
    /\ bad' = bad \cup Touch(t, p)
    /\ UNCHANGED <<cnt, de, ilock, rl, reg, own, hist>>
    /\ MemStep({})

\* ret != dentry->d_parent: spin_unlock() and again
Parent7(t) ==
    LET r == reg[t]
        p == r.p
    IN
    /\ pc[t] = "g7"
    /\ IF FIX_PARENT_RECHECK /\ de[r.c].par # p
       THEN /\ dlock' = [dlock EXCEPT ![p] = NoTask]
            /\ own' = [own EXCEPT ![t].rd = @ - 1]
            /\ Goto(t, "g5")
       ELSE /\ Goto(t, "g8")
            /\ UNCHANGED <<dlock, own>>
    /\ hist' = Hist(IF de[r.c].par # p THEN {"parent_stale"} ELSE {})
    /\ UNCHANGED <<cnt, de, ilock, rl, reg, bad>>
    /\ MemStep({})

\* rcu_read_unlock(), BUG_ON(!d_count(ret)), dget_dlock(ret), spin_unlock()
Parent8(t) ==
    LET r == reg[t]
        p == r.p
    IN
    /\ pc[t] = "g8"
    /\ dlock' = [dlock EXCEPT ![p] = NoTask]
    /\ cnt' = [cnt EXCEPT ![p].n = @ + 1]
    /\ Fin(t, Put(p) \o own[t].todo, [own[t].refs EXCEPT ![p] = @ + 1], own[t].rd - 1)
    /\ bad' = bad \cup (IF Cnt(cnt[p]) = 0 THEN {"parent_bug"} ELSE {})
                  \cup (IF cnt[p].dead THEN {"ref_dead"} ELSE {})
                  \cup (IF de[r.c].par # p THEN {"parent_wrong"} ELSE {})
    /\ hist' = Hist({"parent_slow"})
    /\ UNCHANGED <<de, ilock, rl>>
    /\ MemStep({})

(* ---- __d_lookup() ------------------------------------------------------- *)
(* of the name reg.k in the directory reg.d, which the task holds            *)

\* rcu_read_lock(), a dentry on the chain
Look1(t) ==
    LET C == {c \in Dentries : OnChain(c, reg[t].d, reg[t].k)} IN
    /\ pc[t] = "l1"
    /\ IF C = {}
       THEN Fin(t, own[t].todo, own[t].refs, own[t].rd)
       ELSE \E c \in C :
            /\ reg' = [reg EXCEPT ![t].c = c]
            /\ own' = [own EXCEPT ![t].rd = @ + 1]
            /\ Goto(t, "l2")
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, bad, hist>>
    /\ MemStep({})

\* spin_lock(&dentry->d_lock)
Look2(t) ==
    LET c == reg[t].c IN
    /\ pc[t] = "l2"
    /\ dlock[c] = NoTask
    /\ dlock' = [dlock EXCEPT ![c] = t]
    /\ Goto(t, "l3")
    /\ bad' = bad \cup Touch(t, c)
    /\ UNCHANGED <<cnt, de, ilock, rl, reg, own, hist>>
    /\ MemStep({})

\* ->d_parent, d_unhashed() and the name with the lock held; dget_dlock()
Look3(t) ==
    LET r == reg[t]
        c == r.c
        there == de[c].par = r.d /\ de[c].hash # "no" /\ de[c].name = r.k
    IN
    /\ pc[t] = "l3"
    /\ dlock' = [dlock EXCEPT ![c] = NoTask]
    /\ IF there
       THEN /\ cnt' = [cnt EXCEPT ![c].n = @ + 1]
            /\ Fin(t, Put(c) \o own[t].todo, [own[t].refs EXCEPT ![c] = @ + 1], own[t].rd - 1)
       ELSE /\ Fin(t, own[t].todo, own[t].refs, own[t].rd - 1)
            /\ UNCHANGED cnt
    /\ bad' = bad \cup (IF there /\ cnt[c].dead THEN {"ref_dead"} ELSE {})
    /\ hist' = Hist(IF there THEN {"look_found"} ELSE {})
    /\ UNCHANGED <<de, ilock, rl>>
    /\ MemStep({})

(* ---- __d_alloc_parallel() ----------------------------------------------- *)
(* of the name reg.k in the directory reg.d, which the task holds, while     *)
(* another lookup of that name may be going on                               *)

\* rcu_read_lock(), __d_lookup_rcu(): a dentry on the chain
Par1(t) ==
    LET C == {c \in Dentries : OnChain(c, reg[t].d, reg[t].k)} IN
    /\ pc[t] = "p1"
    /\ IF C = {}
       THEN /\ Goto(t, "p5")
            /\ UNCHANGED <<reg, own>>
       ELSE \E c \in C :
            /\ reg' = [reg EXCEPT ![t].c = c]
            /\ own' = [own EXCEPT ![t].rd = @ + 1]
            /\ Goto(t, "p2")
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, bad, hist>>
    /\ MemStep({})

\* raw_seqcount_begin(&dentry->d_seq)
Par2(t) ==
    LET c == reg[t].c IN
    /\ pc[t] = "p2"
    /\ reg' = [reg EXCEPT ![t].s2 = Even(de[c].seq)]
    /\ Goto(t, "p3")
    /\ bad' = bad \cup Touch(t, c)
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, own, hist>>
    /\ MemStep({})

\* ->d_parent, the name, d_unhashed(); then dget_not_dead()
Par3(t) ==
    LET r == reg[t] IN
    /\ pc[t] = "p3"
    /\ IF de[r.c].par = r.d /\ de[r.c].name = r.k /\ de[r.c].hash # "no"
       THEN /\ reg' = [reg EXCEPT ![t].g = r.c, ![t].gt = "p4", ![t].gf = "pr"]
            /\ Goto(t, "g")
            /\ UNCHANGED own
       ELSE /\ own' = [own EXCEPT ![t].rd = @ - 1]
            /\ Goto(t, "p5")
            /\ UNCHANGED reg
    /\ bad' = bad \cup Touch(t, r.c)
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, hist>>
    /\ MemStep({})

\* the dentry is dead: rcu_read_unlock() and again
ParRetry(t) ==
    /\ pc[t] = "pr"
    /\ own' = [own EXCEPT ![t].rd = @ - 1]
    /\ Goto(t, "p1")
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, reg, bad, hist>>
    /\ MemStep({})

\* rcu_read_unlock(), read_seqcount_retry(&dentry->d_seq, d_seq): the dentry,
\* or dput() and again
Par4(t) ==
    LET r == reg[t]
        same == de[r.c].seq = r.s2 \/ ~FIX_WALK_SEQ
        there == de[r.c].par = r.d /\ de[r.c].name = r.k /\ de[r.c].hash = "yes"
    IN
    /\ pc[t] = "p4"
    /\ Fin(t, Put(r.c) \o (IF same THEN <<>> ELSE <<O("par", r.d, r.k)>>) \o own[t].todo,
           own[t].refs, own[t].rd - 1)
    /\ bad' = bad \cup (IF same /\ ~there THEN {"walk_wrong"} ELSE {})
    /\ hist' = Hist(IF same THEN {"par_found"} ELSE {"par_retry"})
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl>>
    /\ MemStep({})

\* nothing in the hash: the in-lookup hash.  Without a dentry there this
\* lookup would be the first one, which the model doesn't follow
Par5(t) ==
    LET N == {x \in Dentries : de[x].inl /\ de[x].par = reg[t].d /\ de[x].name = reg[t].k} IN
    /\ pc[t] = "p5"
    /\ IF N = {}
       THEN /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
            /\ hist' = Hist({"par_none"})
       ELSE \E x \in N :
            /\ reg' = [reg EXCEPT ![t].c = x]
            /\ own' = [own EXCEPT ![t].rd = @ + 1]
            /\ Goto(t, "p6")
            /\ UNCHANGED hist
    /\ UNCHANGED <<cnt, dlock, de, ilock, rl, bad>>
    /\ MemStep({})

\* spin_lock(&dentry->d_lock), rcu_read_unlock()
Par6(t) ==
    LET x == reg[t].c IN
    /\ pc[t] = "p6"
    /\ dlock[x] = NoTask
    /\ dlock' = [dlock EXCEPT ![x] = t]
    /\ own' = [own EXCEPT ![t].rd = @ - 1]
    /\ Goto(t, "p7")
    /\ bad' = bad \cup Touch(t, x)
    /\ UNCHANGED <<cnt, de, ilock, rl, reg, hist>>
    /\ MemStep({})

\* d_dead(): again.  Otherwise dget_dlock() and d_wait_lookup(), which drops
\* the lock while the dentry is in the in-lookup hash
Par7(t) ==
    LET x == reg[t].c IN
    /\ pc[t] = "p7"
    /\ IF cnt[x].dead /\ FIX_PAR_DEAD
       THEN /\ dlock' = [dlock EXCEPT ![x] = NoTask]
            /\ Goto(t, "p1")
            /\ UNCHANGED <<cnt, own>>
       ELSE /\ cnt' = [cnt EXCEPT ![x].n = @ + 1]
            /\ own' = [own EXCEPT ![t].refs[x] = @ + 1]
            /\ dlock' = IF de[x].inl THEN [dlock EXCEPT ![x] = NoTask] ELSE dlock
            /\ Goto(t, IF de[x].inl THEN "p8" ELSE "p9")
    /\ bad' = bad \cup (IF cnt[x].dead /\ ~FIX_PAR_DEAD THEN {"ref_dead"} ELSE {})
    /\ UNCHANGED <<de, ilock, rl, reg, hist>>
    /\ MemStep({})

\* woken: the dentry left the in-lookup hash, and the lock is taken again
Par8(t) ==
    LET x == reg[t].c IN
    /\ pc[t] = "p8"
    /\ ~de[x].inl
    /\ dlock[x] = NoTask
    /\ dlock' = [dlock EXCEPT ![x] = t]
    /\ Goto(t, "p9")
    /\ UNCHANGED <<cnt, de, ilock, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* is it what d_lookup() would have found: the dentry, or dput() and again
Par9(t) ==
    LET r == reg[t]
        x == r.c
        there == de[x].par = r.d /\ de[x].name = r.k /\ de[x].hash # "no"
        take == there \/ ~FIX_PAR_RECHECK
    IN
    /\ pc[t] = "p9"
    /\ dlock' = [dlock EXCEPT ![x] = NoTask]
    /\ Fin(t, Put(x) \o (IF take THEN <<>> ELSE <<O("par", r.d, r.k)>>) \o own[t].todo,
           own[t].refs, own[t].rd)
    /\ bad' = bad \cup (IF take /\ ~there THEN {"walk_wrong"} ELSE {})
    /\ hist' = Hist(IF there THEN {"par_waited"} ELSE {"par_mismatch"})
    /\ UNCHANGED <<cnt, de, ilock, rl>>
    /\ MemStep({})

\* d_lookup_done() of a lookup that d_splice_alias() didn't end
LookupDone(t) ==
    LET x == reg[t].x IN
    /\ pc[t] = "ld"
    /\ ~de[x].inl \/ dlock[x] = NoTask
    /\ de' = [de EXCEPT ![x].inl = FALSE]
    /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
    /\ UNCHANGED <<cnt, dlock, ilock, rl, bad, hist>>
    /\ MemStep({})

(* ---- d_invalidate() ----------------------------------------------------- *)
(* of reg.x, which the task holds and which has no children                  *)

\* spin_lock(&dentry->d_lock)
Inval1(t) ==
    LET x == reg[t].x IN
    /\ pc[t] = "v1"
    /\ dlock[x] = NoTask
    /\ dlock' = [dlock EXCEPT ![x] = t]
    /\ Goto(t, "v2")
    /\ UNCHANGED <<cnt, de, ilock, rl, reg, own, bad, hist>>
    /\ MemStep({})

\* __d_drop() unless it is unhashed already, spin_unlock()
Inval2(t) ==
    LET x == reg[t].x IN
    /\ pc[t] = "v2"
    /\ de' = IF de[x].hash = "no" THEN de ELSE [de EXCEPT ![x].hash = "no", ![x].seq = @ + 2]
    /\ dlock' = [dlock EXCEPT ![x] = NoTask]
    /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
    /\ hist' = Hist(IF de[x].hash = "no" THEN {} ELSE {"invalidated"})
    /\ UNCHANGED <<cnt, ilock, rl, bad>>
    /\ MemStep({})

(* ---- the LRU walk ------------------------------------------------------- *)

(* dentry_lru_isolate() of reg.x and shrink_dentry_list()                    *)

\* the dentry is on the LRU: spin_trylock(&dentry->d_lock)
Lru1(t) ==
    LET x == reg[t].x IN
    /\ pc[t] = "s1"
    /\ IF de[x].lru # "lru" \/ dlock[x] # NoTask
       THEN /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
            /\ UNCHANGED dlock
       ELSE /\ dlock' = [dlock EXCEPT ![x] = t]
            /\ Goto(t, "s2")
            /\ UNCHANGED <<reg, own>>
    /\ UNCHANGED <<cnt, de, ilock, rl, bad, hist>>
    /\ MemStep({})

\* atomic: d_count(), and d_set_need_lock() if it isn't zero.  lockref: a
\* dentry that is in use is taken off the LRU
Lru2(t) ==
    LET x == reg[t].x
        c == cnt[x]
    IN
    /\ pc[t] = "s2"
    /\ IF c.n = 0
       THEN /\ Goto(t, "s4")
            /\ UNCHANGED <<cnt, dlock, de, reg, own>>
       ELSE IF Atom
       THEN /\ cnt' = [cnt EXCEPT ![x].fz = TRUE]
            /\ Goto(t, "s3")
            /\ UNCHANGED <<dlock, de, reg, own>>
       ELSE /\ de' = [de EXCEPT ![x].lru = "none"]
            /\ dlock' = [dlock EXCEPT ![x] = NoTask]
            /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
            /\ UNCHANGED cnt
    /\ UNCHANGED <<ilock, rl, bad, hist>>
    /\ MemStep({})

\* the frozen count: d_lru_isolate() if it isn't zero, d_clear_need_lock()
Lru3(t) ==
    LET x == reg[t].x
        c == cnt[x]
    IN
    /\ pc[t] = "s3"
    /\ cnt' = [cnt EXCEPT ![x].fz = FALSE]
    /\ IF c.n > 0
       THEN /\ de' = [de EXCEPT ![x].lru = "none"]
            /\ dlock' = [dlock EXCEPT ![x] = NoTask]
            /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
       ELSE /\ Goto(t, "s4")
            /\ UNCHANGED <<de, dlock, reg, own>>
    /\ hist' = Hist({"lru_isolated"})
    /\ UNCHANGED <<ilock, rl, bad>>
    /\ MemStep({})

\* nobody holds it: DCACHE_REFERENCED is cleared, or the dentry goes to the
\* shrink list
Lru4(t) ==
    LET x == reg[t].x IN
    /\ pc[t] = "s4"
    /\ dlock' = [dlock EXCEPT ![x] = NoTask]
    /\ IF de[x].refd
       THEN /\ de' = [de EXCEPT ![x].refd = FALSE]
            /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
       ELSE /\ de' = [de EXCEPT ![x].lru = "shrink", ![x].shr = t]
            /\ Goto(t, "s5")
            /\ UNCHANGED <<reg, own>>
    /\ UNCHANGED <<cnt, ilock, rl, bad, hist>>
    /\ MemStep({})

\* shrink_dentry_list(): spin_lock(), d_shrink_del(); a dentry that was killed
\* in the meantime is freed, any other goes to shrink_kill()
Lru5(t) ==
    LET x == reg[t].x IN
    /\ pc[t] = "s5"
    /\ dlock[x] = NoTask
    /\ de' = [de EXCEPT ![x].lru = "none", ![x].shr = NoTask]
    /\ IF de[x].killed
       THEN /\ Fin(t, own[t].todo, own[t].refs, own[t].rd)
            /\ UNCHANGED dlock
       ELSE /\ dlock' = [dlock EXCEPT ![x] = t]
            /\ reg' = [reg EXCEPT ![t].sh = TRUE]
            /\ Goto(t, "k1")
            /\ UNCHANGED own
    /\ bad' = bad \cup Touch(t, x)
    /\ UNCHANGED <<cnt, ilock, rl, hist>>
    /\ MemStep(IF de[x].killed THEN {x} ELSE {})

(* ---- the specification -------------------------------------------------- *)

Step(t) ==
    \/ Get(t) \/ GetSlow(t) \/ GetLock(t) \/ GetLocked(t)
    \/ PutDec(t) \/ PutLook(t) \/ PutLock(t) \/ PutLocked(t)
    \/ Kill1(t) \/ Kill1u(t) \/ Kill2(t) \/ Kill2a(t) \/ Kill2b(t) \/ Kill3(t) \/ Kill4(t)
    \/ Kill5(t) \/ Kill6(t) \/ Kill7(t) \/ Kill8(t) \/ KillUp(t)
    \/ MoveLock(t) \/ Move1(t) \/ Move2(t) \/ Move3(t) \/ Move4(t) \/ Move5(t) \/ Move6(t)
    \/ Move7(t) \/ Move8(t) \/ Move9(t) \/ Move10(t) \/ Move11(t) \/ Move12(t) \/ Move13(t)
    \/ MoveUnlock(t)
    \/ Splice0(t) \/ Splice1(t) \/ SpliceFail(t) \/ Splice2(t) \/ Splice3(t) \/ Splice4(t)
    \/ Splice5(t) \/ Splice7(t) \/ Add1(t) \/ Add2(t)
    \/ Walk0(t) \/ Walk1(t) \/ Walk2(t) \/ Walk3(t) \/ Walk4(t) \/ Walk6(t) \/ Walk8(t)
    \/ Walk9(t) \/ WalkOut(t) \/ WalkNone(t)
    \/ Parent0(t) \/ Parent1(t) \/ Parent3(t) \/ Parent3f(t) \/ Parent5(t) \/ Parent6(t)
    \/ Parent7(t) \/ Parent8(t)
    \/ Look1(t) \/ Look2(t) \/ Look3(t)
    \/ Par1(t) \/ Par2(t) \/ Par3(t) \/ ParRetry(t) \/ Par4(t) \/ Par5(t) \/ Par6(t) \/ Par7(t)
    \/ Par8(t) \/ Par9(t) \/ LookupDone(t) \/ Inval1(t) \/ Inval2(t)
    \/ Lru1(t) \/ Lru2(t) \/ Lru3(t) \/ Lru4(t) \/ Lru5(t)

AllDone == \A t \in Tasks : pc[t] = "done"
Next == (\E t \in Tasks : Step(t)) \/ (AllDone /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars
FairSpec == Spec /\ \A t \in Tasks : WF_vars(Step(t))

(* ---- the properties ----------------------------------------------------- *)

Refs(x) == own["T1"].refs[x] + own["T2"].refs[x] + own["T3"].refs[x] + own["T4"].refs[x]
           + own["T5"].refs[x] + own["T6"].refs[x]
Pend(x) == Cardinality({t \in Tasks : reg[t].pd = x})
KidRef(x) == IF FIX_CHILD_REF /\ Kids(de, x) # {} THEN 1 ELSE 0

\* nobody touches the memory of a dentry after it was freed, unless it was
\* freed by call_rcu() while they were inside a read-side section
NoUAF == "uaf" \notin bad
\* nobody holds a reference to a dead dentry, and none is given out
NoRefOnDead == /\ \A x \in Dentries : cnt[x].dead => Refs(x) + Pinned(x) = 0
               /\ "ref_dead" \notin bad
\* a dentry is killed once
KillOnce == "kill_twice" \notin bad
\* the count is the number of references, plus one for a parent that has
\* children, plus the increments that wait on a frozen count
Ledger == \A x \in Dentries : ~cnt[x].dead => cnt[x].n = Refs(x) + Pinned(x) + KidRef(x) + Pend(x)
\* the parent of a dentry that is on its list of children is neither dead
\* nor freed
ParentAlive == \A x \in Dentries :
    de[x].sib # None => ~cnt[de[x].sib].dead /\ mem[de[x].sib].st = "live"
\* a dentry is on the list of its parent, but in the middle of __d_move()
Attached == \A x \in Dentries :
    (de[x].sib # None /\ de[x].sib # de[x].par)
        => \E t \in Tasks : pc[t] \in {"m7", "m8", "m9", "m10"} /\ x \in {reg[t].ma, reg[t].mb}
\* whoever moves a dentry holds it, its target and both directories: a
\* dentry whose ->d_lock __d_move() holds is held by somebody, so no last
\* dput() of it lands in the middle of the move
MoveHeld == \A x \in Dentries : InMove(x) => Refs(x) + Pinned(x) > 0
\* the model: when everything is quiet no task is inside a read-side section
\* or holds a reference
Balanced == AllDone => \A t \in Tasks : own[t].rd = 0 /\ \A x \in Dentries : own[t].refs[x] = 0
\* a count is only frozen by whoever holds ->d_lock and unfrozen before the
\* lock is dropped
FreezeHeld == \A x \in Dentries :
    cnt[x].fz => dlock[x] # NoTask /\ pc[dlock[x]] \in {"k1u", "k2", "k3", "s3"}
\* a walk that leaves RCU mode with a dentry, and a lookup that returns one,
\* hold the dentry they looked for: it is in the hash under the directory
\* and the name
WalkRight == "walk_wrong" \notin bad
\* dget_parent() returns the parent, and its BUG_ON() doesn't fire
ParentRight == "parent_wrong" \notin bad /\ "parent_bug" \notin bad
\* ->i_lock keeps an alias alive
AliasGet == "alias_fail" \notin bad
\* none of the warnings fires: the one of __d_move() for an old parent that
\* nobody holds, the one of dput() for a reference that nobody held, the one
\* of dget_not_dead_slowpath() for a count that is frozen without the lock
NoWarn == "move_warn" \notin bad /\ "warn" \notin bad
\* no two dentries are in the hash under one parent and one name
Unique == \A x, y \in Dentries :
    (x # y /\ de[x].hash = "yes" /\ de[y].hash = "yes") => (de[x].par # de[y].par \/ de[x].name # de[y].name)
\* when everything is quiet an idle dentry is on the LRU, hashed and worth
\* keeping: one that isn't was killed
NotLost == AllDone => \A x \in Dentries : Idle(cnt[x]) => de[x].lru = "lru"
Reaped == AllDone => \A x \in Dentries : Idle(cnt[x]) => Keep(x)
\* no shrink list keeps a dentry, and nothing is left locked
ListsEmpty == AllDone => /\ \A x \in Dentries : de[x].lru # "shrink" /\ dlock[x] = NoTask
                         /\ ilock = NoTask /\ rl = NoTask
\* a dead dentry gets freed, and only a dead one that is off every list
DeadFreed == AllDone => \A x \in Dentries : cnt[x].dead => mem[x].st # "live"
FreedDead == \A x \in Dentries :
    mem[x].st # "live" => /\ cnt[x].dead /\ de[x].killed /\ de[x].hash = "no"
                          /\ de[x].sib = None /\ de[x].lru = "none"
\* every task gets through
Terminates == <>AllDone

\* witnesses (TRACK_HIST): violated when the case is reached
NoGetFrozen == "get_frozen" \notin hist
NoGetDead == "get_dead" \notin hist
NoGetWaited == "get_waited" \notin hist
\* a get or a put that went through while __d_move() held ->d_lock of the
\* dentry: of the directory by try_to_unlazy_next() (w8) and by
\* try_to_unlazy() (wn), of the child by the walk (w9), of the parent by
\* dget_parent() (g3), of the dentry by __d_alloc_parallel() (p4)
NoGetMidDir == "get_mid_w8" \notin hist
NoGetMidNone == "get_mid_wn" \notin hist
NoGetMidChild == "get_mid_w9" \notin hist
NoGetMidParent == "get_mid_g3" \notin hist
NoGetMidPar == "get_mid_p4" \notin hist
NoPutMid == "put_mid" \notin hist
NoParentStale == "parent_stale" \notin hist
NoGetUnfrozen == "get_unfrozen" \notin hist
NoXchgDip == "xchg_dip" \notin hist
NoPutFrozen == "put_frozen" \notin hist
\* a put that left a frozen count above zero and is done: with a reference
\* left in it, or with nothing but an increment that waits, by who froze
\* the count; that increment as the only reference once the count is
\* unfrozen; and its dput() putting the dentry back on the LRU
NoPutLeftKill == "put_left_kill" \notin hist
NoPutLeftLru == "put_left_lru" \notin hist
NoPutPendKill == "put_pend_kill" \notin hist
NoPutPendLru == "put_pend_lru" \notin hist
NoPendRef == "pend_ref" \notin hist
NoPendAdd == "pend_add" \notin hist
NoPutBusy == "put_busy" \notin hist
NoRetainLockless == "retain_lockless" \notin hist
NoKillRefused == "kill_refused" \notin hist
NoKilledA == "killed_A" \notin hist
NoKilledB == "killed_B" \notin hist
NoKilledP == "killed_P" \notin hist
NoKilledQ == "killed_Q" \notin hist
NoKilledC == "killed_C" \notin hist
NoLastChild == "last_child" \notin hist
NoParentIdle == "parent_idle" \notin hist
NoParentKept == "parent_kept" \notin hist
NoMovedLast == "moved_last" \notin hist
NoMoved == "moved" \notin hist
NoSpliced == "spliced" \notin hist
NoSpliceStale == "splice_stale" \notin hist
NoAdded == "added" \notin hist
NoWalkOk == "walk_ok" \notin hist
NoWalkRetry == "walk_retry" \notin hist
NoWalkDead == "walk_dead" \notin hist
NoParentFast == "parent_fast" \notin hist
NoParentRetry == "parent_retry" \notin hist
NoParentSlow == "parent_slow" \notin hist
NoLookFound == "look_found" \notin hist
NoLruIsolated == "lru_isolated" \notin hist
NoParFound == "par_found" \notin hist
NoParRetry == "par_retry" \notin hist
NoParNone == "par_none" \notin hist
NoParWaited == "par_waited" \notin hist
NoParMismatch == "par_mismatch" \notin hist
NoInvalidated == "invalidated" \notin hist
=============================================================================
