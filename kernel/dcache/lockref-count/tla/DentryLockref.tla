---------------------------- MODULE DentryLockref ----------------------------
(***************************************************************************)
(* The reference count of a dentry in a lockref: fs/dcache.c,              *)
(* include/linux/dcache.h, include/linux/lockref.h, lib/lockref.c,         *)
(* fs/namei.c, fs/libfs.c, fs/afs/dir.c and fs/ceph/mds_client.c at        *)
(* 64d0b2eb8742.                                                           *)
(*                                                                         *)
(* The count (->d_lockref.count) is an int that shares a 64-bit word with  *)
(* ->d_lock, scaled from 32 bits to BITS bits:                             *)
(*                                                                         *)
(*   0 ... MAX            that many references; 0 is idle                  *)
(*   DEADVAL              dead (__LOCKREF_DEAD_VAL, -128)                  *)
(*   any other number     only a count that wrapped gets there             *)
(*                                                                         *)
(* The count changes with ->d_lock held, or with a cmpxchg on the whole    *)
(* word that only goes through while ->d_lock is free: lockref_get(),      *)
(* lockref_get_not_dead(), lockref_get_not_zero() fall back to taking the  *)
(* lock, lockref_put_return() gives up.  So whoever holds ->d_lock has a   *)
(* count that holds still, and everything in the dcache that looks at the  *)
(* count and then acts on it relies on that: lock_for_kill(),              *)
(* dentry_lru_isolate(), d_delete(), afs_unlink().                         *)
(*                                                                         *)
(* An int wraps.  With BITS = 3 eight references bring the count back to   *)
(* zero and the dentry is killed with all of them held.                    *)
(*                                                                         *)
(* One dentry.  Its memory is freed by call_rcu() and stays readable for   *)
(* the tasks that were inside a read-side section then (mem.gpw), or at    *)
(* once for DCACHE_NORCU.  A task is inside a read-side section while it   *)
(* is under rcu_read_lock() or holds a spinlock.                           *)
(*                                                                         *)
(* Up to six tasks, each running the program of its kind (Program).        *)
(* K1..K4 name the kinds; "any" lets one run go through every mix of the   *)
(* kinds in Kinds.  Every protection is a switch.  With one off TLC finds  *)
(* the trace it prevents.                                                  *)
(*                                                                         *)
(* The series that takes the count out of the lockref, over the same       *)
(* world, is ../../atomic-count/tla/DentryAtomic.tla.  Everything between  *)
(* the "shared" markers is the same text in both.                          *)
(***************************************************************************)
EXTENDS Integers, Sequences, FiniteSets, TLC

CONSTANTS
    K1, K2, K3, K4, K5, K6, \* the kind of each task: a kind of Program, "none", or "any"
    Kinds,              \* what "any" stands for
    START,              \* the initial states to start from (names of Inits)
    BITS,               \* width of the count
    BaseRefs,           \* references that nobody drops
    NEG_POLICY,         \* d_delete_drop(): d_delete() unhashes what it turns negative
    NORCU_ALIAS,        \* dget_alias_ilocked() for DCACHE_NORCU: "locked": ->d_lock and only a
                        \* count above zero; "plain": lockref_get()
    FIX_LOCKREF,        \* the count doesn't change under whoever holds ->d_lock; off: the
                        \* lockless gets and puts don't look at the lock
    GET_ORDER,          \* a get and the check of ->d_seq after it: "rmb": the relaxed cmpxchg
                        \* of lib/lockref.c and the smp_rmb() of read_seqcount_retry(); "full":
                        \* a fully ordered one; "none": relaxed and no smp_rmb()
    PUT_ORDER,          \* fast_dput(): "rmb": the relaxed cmpxchg of lockref_put_return() and
                        \* the smp_rmb() of retain_dentry(); "full": a fully ordered one;
                        \* "none": relaxed and no smp_rmb()
    FIX_KILL_RECHECK,   \* lock_for_kill() looks at the count again after it dropped ->d_lock
                        \* for ->i_lock
    FIX_FREE_LIST,      \* dentry_kill() leaves a dentry on a shrink list to the list's owner
    FIX_LOOKUP_HASHED,  \* __d_lookup() checks d_unhashed() under ->d_lock
    FIX_RETAIN_LRU,     \* the lockless retain_dentry() looks at DCACHE_LRU_LIST
    FIX_WALK_SEQ,       \* the RCU walk checks ->d_seq after it took the reference
    FIX_KILL_BRIDGE,    \* lock_for_kill() is under rcu_read_lock() while it changes locks
    FIX_VICTIM_RCU,     \* select_collect2() hands its victim over under rcu_read_lock()
    FIX_PUT_GUARD,      \* fast_dput() is under rcu_read_lock() from the decrement on
    FIX_NORCU_CALLERS,  \* nobody calls d_delete() or afs_unlink() for a DCACHE_NORCU dentry; the
                        \* base doesn't need that, the atomic count does
    FIX_ILOCK_CALLERS,  \* afs_unlink() never meets a plain dget() under ->i_lock; the same
    XPUT_AT,            \* the count that a dput() for a reference nobody holds finds: "idle"
                        \* (zero), "dead", or "any" of the two
    THEFT,              \* such a dput() also comes while another task holds a reference
    PRIO,               \* "none", or the task that has priority: it sleeps until Wake and from
                        \* then on nobody else runs while it can
    SB,                 \* stores to ->d_flags go through a store buffer (see MemStep)
    TRACK_HIST          \* record the witnesses

\* the labels at which the holder of ->d_lock does a fully ordered
\* read-modify-write: none, the count is a plain int under the lock
Flushing == {}

\* what the cmpxchg of lib/lockref.c is atomic against: another write of
\* the word that holds the count and ->d_lock (c0, c1, l0, l1: the count
\* and the lock before and after a step; lab: the label of the step, for
\* d_drop() and the DCACHE_NORCU alias get, which take and drop ->d_lock
\* within one step)
WordWritten(c0, c1, l0, l1, lab) == c0 # c1 \/ l0 # l1 \/ lab \in {"r1", "gn"}

\* the kinds, labels and initial states that only ../../atomic-count has:
\* none here
XProgram == [k \in {} |-> <<>>]
XOrd == [k \in {} |-> 0]
XHolders == {}
XLabels == {}
XDLocked == {}
XInitOK(f) == TRUE

(* ---- shared: the world -------------------------------------------------- *)

NoTask == "none"
Tasks == {"T1", "T2", "T3", "T4", "T5", "T6"}
Slot == [T1 |-> K1, T2 |-> K2, T3 |-> K3, T4 |-> K4, T5 |-> K5, T6 |-> K6]
Idx == [T1 |-> 1, T2 |-> 2, T3 |-> 3, T4 |-> 4, T5 |-> 5, T6 |-> 6]

\* what a task of each kind does, one operation after the other
Program == [
    none    |-> <<>>,
    walk    |-> <<"walk">>,                 \* RCU path walk: find, legitimize, use, dput()
    lookup  |-> <<"lookup">>,               \* ref-walk: __d_lookup(), use, dput()
    hold    |-> <<"dget", "dput", "dput">>, \* a holder that clones its reference
    put     |-> <<"dput">>,                 \* a holder that drops it
    del     |-> <<"delete", "dput">>,       \* d_delete() by a holder
    afs     |-> <<"afs", "dput">>,          \* afs_unlink() by a holder
    drop    |-> <<"drop", "dput">>,         \* d_drop() by a holder
    shrink  |-> <<"shrink", "shrink">>,     \* the LRU walk, twice, with shrink_dentry_list()
    collect |-> <<"collect">>,              \* select_collect(), select_collect2(), shrink_dentry_list()
    alias   |-> <<"alias">>,                \* d_find_any_alias(), use, dput()
    aliash  |-> <<"aliash">>,               \* d_find_alias() of a non-directory, use, dput()
    prune   |-> <<"prune">>,                \* d_prune_aliases()
    stash   |-> <<"stash">>,                \* stashed_dentry_get(), use, dput()
    parent  |-> <<"parent">>,               \* dget_parent() with the dentry as the parent, dput()
    parent2 |-> <<"parent", "parent">>,     \* twice: two that come too late, one after the other
    lput    |-> <<"lput">>,                 \* the last child goes: the put under the parent's ->d_lock
    discard |-> <<"discard">>,              \* d_make_discardable()
    parallel |-> <<"parallel", "parallel">>, \* __d_alloc_parallel(): the lookup in the hash and its retry
    ploop   |-> <<"ploop">>,                \* the same, looking until it has the dentry or finds none
    ialias  |-> <<"ialias">>,               \* a plain dget() under ->i_lock of an alias that may be idle
    hold7   |-> <<"dget", "dget", "dget", "dget", "dget", "dget", "dget">>,
    xput    |-> <<"xput">>,                 \* a dput() by a task that holds no reference
    put2    |-> <<"dput", "xput">> ]        \* a holder that calls dput() twice
\* the kinds that only one of the two models has: XProgram, XOrd and
\* XHolders, which each module defines for itself
AllKinds == DOMAIN Program \cup DOMAIN XProgram
\* the kinds that start with a reference
Holders == {"hold", "put", "del", "afs", "drop", "lput", "discard", "hold7", "put2"} \cup XHolders
\* "any" runs every multiset once
Ord == [none |-> 0, walk |-> 1, lookup |-> 2, hold |-> 3, put |-> 4, del |-> 5, afs |-> 6,
        drop |-> 7, shrink |-> 8, collect |-> 9, alias |-> 10, aliash |-> 11, prune |-> 12,
        stash |-> 13, parent |-> 14, lput |-> 15, discard |-> 16, hold7 |-> 17,
        parallel |-> 18, ialias |-> 19, parent2 |-> 20, ploop |-> 21, xput |-> 22, put2 |-> 23]
OrdOf(k) == IF k \in DOMAIN Ord THEN Ord[k] ELSE XOrd[k]
\* what may be done to a dentry that is freed without an RCU delay: nothing
\* finds it without a reference but the alias list of its inode, and nobody
\* unlinks it (FIX_NORCU_CALLERS off: d_delete() and afs_unlink() are called
\* for one)
NorcuKinds == {"none", "hold", "put", "alias", "aliash", "prune"}
                \cup (IF FIX_NORCU_CALLERS THEN {} ELSE {"del", "afs"})

\* what a task can be, and every way to give each task a kind
Pool(t) == IF Slot[t] = "any" THEN Kinds ELSE {Slot[t]}
Mixes == {f \in {[T1 |-> k1, T2 |-> k2, T3 |-> k3, T4 |-> k4, T5 |-> k5, T6 |-> k6] :
                    k1 \in Pool("T1"), k2 \in Pool("T2"), k3 \in Pool("T3"),
                    k4 \in Pool("T4"), k5 \in Pool("T5"), k6 \in Pool("T6")} :
            \A t, u \in Tasks : Slot[t] = "any" /\ Slot[u] = "any" /\ Idx[t] < Idx[u]
                                => OrdOf(f[t]) <= OrdOf(f[u])}

\* the dentry at the start
Inits == [
    cached   |-> [hashed |-> TRUE,  pos |-> TRUE,  lru |-> "lru",  refd |-> TRUE,  stash |-> FALSE, norcu |-> FALSE, nocache |-> FALSE],
    cold     |-> [hashed |-> TRUE,  pos |-> TRUE,  lru |-> "lru",  refd |-> FALSE, stash |-> FALSE, norcu |-> FALSE, nocache |-> FALSE],
    nolru    |-> [hashed |-> TRUE,  pos |-> TRUE,  lru |-> "none", refd |-> TRUE,  stash |-> FALSE, norcu |-> FALSE, nocache |-> FALSE],
    negative |-> [hashed |-> TRUE,  pos |-> FALSE, lru |-> "lru",  refd |-> TRUE,  stash |-> FALSE, norcu |-> FALSE, nocache |-> FALSE],
    nocache  |-> [hashed |-> TRUE,  pos |-> TRUE,  lru |-> "none", refd |-> FALSE, stash |-> FALSE, norcu |-> FALSE, nocache |-> TRUE],
    anon     |-> [hashed |-> FALSE, pos |-> TRUE,  lru |-> "none", refd |-> FALSE, stash |-> TRUE,  norcu |-> FALSE, nocache |-> TRUE],
    norcu    |-> [hashed |-> FALSE, pos |-> TRUE,  lru |-> "none", refd |-> FALSE, stash |-> FALSE, norcu |-> TRUE,  nocache |-> FALSE],
    \* a fuse dentry whose node is in the tree of fuse_dentry_tree_work()
    fuse     |-> [hashed |-> TRUE,  pos |-> TRUE,  lru |-> "lru",  refd |-> TRUE,  stash |-> FALSE, norcu |-> FALSE, nocache |-> FALSE],
    fusecold |-> [hashed |-> TRUE,  pos |-> TRUE,  lru |-> "lru",  refd |-> FALSE, stash |-> FALSE, norcu |-> FALSE, nocache |-> FALSE] ]
FuseInits == {"fuse", "fusecold"}

Refs0(f) == BaseRefs + Cardinality({t \in Tasks : f[t] \in Holders})
\* an idle dentry is on the LRU and worth keeping, or it would be gone;
\* and the dget() under ->i_lock is ceph's, which afs_unlink() never meets
\* (FIX_ILOCK_CALLERS off: it does)
InitOK(i, f) == /\ Refs0(f) > 0 \/ (i.hashed /\ i.lru = "lru" /\ ~i.nocache)
                /\ i.norcu => \A t \in Tasks : f[t] \in NorcuKinds
                /\ FIX_ILOCK_CALLERS => ~(\E t, u \in Tasks : f[t] = "ialias" /\ f[u] = "afs")
                /\ XInitOK(f)

ASSUME /\ {K1, K2, K3, K4, K5, K6} \subseteq AllKinds \cup {"any"}
       /\ Kinds \subseteq AllKinds \ {"none"}
       /\ START \subseteq DOMAIN Inits
       /\ BaseRefs \in Nat
       /\ PRIO \in Tasks \cup {NoTask}

VARIABLES
    cnt,    \* the count
    dlock,  \* ->d_lock: its holder
    ilock,  \* ->i_lock of the inode: its holder
    d,      \* the dentry: hashed, pos (->d_inode, on the alias list), lru ("none", "lru":
            \* DCACHE_LRU_LIST, "shrink": DCACHE_LRU_LIST | DCACHE_SHRINK_LIST), shr (whose
            \* shrink list), refd (DCACHE_REFERENCED), seq (->d_seq), killed
            \* (DCACHE_DENTRY_KILLED), stash (the stashed pointer points here), norcu
            \* (DCACHE_NORCU), nocache (DCACHE_OP_DELETE and ->d_delete() says no), dead
            \* (it was marked dead), sseq (->d_seq after the last d_delete() or
            \* afs_unlink() that acted as the only user), priv (DCACHE_PRIVATE, which
            \* NFS calls DCACHE_NFSFS_BLOCKED), ulk (an unlink or a rename acts as the
            \* only user behind that flag), fuse (a fuse dentry), tree (its node is in
            \* the tree of fuse_dentry_tree_work()), blk (the lock of that tree: its
            \* holder)
    fm,     \* DCACHE_LRU_LIST, DCACHE_REFERENCED and DCACHE_OP_DELETE as memory has them: with SB the
            \* stores of whoever holds ->d_lock sit in its store buffer for a while
    pk,     \* the tasks whose dput() has read ->d_flags ahead of its decrement, or
            \* whose get has read ->d_seq ahead of its increment, with nothing
            \* written to the count since (see MemStep)
    mem,    \* the memory: st "live", "rcu" (call_rcu() done) or "freed"; gpw: the tasks
            \* the grace period waits for
    pc,     \* [Tasks -> label]
    reg,    \* [Tasks -> registers]
    own,    \* [Tasks -> [kind, refs: the references the task holds, pend: an increment of
            \* its on a frozen count, val: it holds a reference it validated as positive,
            \* rd: read-side nesting, owe: a decrement of its that no reference stood
            \* for and that it hasn't taken back]]
    bad,    \* what went wrong (see the properties)
    hist    \* witnesses

vars == <<cnt, dlock, ilock, d, fm, pk, mem, pc, reg, own, bad, hist>>

Reg0 == [ip |-> 1, gt |-> "next", x |-> 0, s |-> 0, p |-> FALSE, il |-> FALSE,
         fl |-> FALSE, fr |-> FALSE, fn |-> FALSE, xi |-> FALSE, rv |-> FALSE]

Prog(t) == IF own[t].kind \in DOMAIN Program THEN Program[own[t].kind] ELSE XProgram[own[t].kind]

\* t touches the memory of the dentry; reg.xi: for a dput() of a reference
\* it doesn't hold, which nothing can make safe
Touch(t) == IF mem.st = "live" \/ (mem.st = "rcu" /\ t \in mem.gpw) THEN {}
            ELSE IF reg[t].xi THEN {"uaf_imb"} ELSE {"uaf"}
InRcu(o, dl, il, u) == o[u].rd > 0 \/ dl = u \/ il = u
\* the last conjunct of every step but dentry_free(): the grace period stops
\* waiting for whoever left its read-side section; the store buffer: what t
\* stored to ->d_flags with ->d_lock held reaches memory with its unlock or
\* with its next read-modify-write that orders it, a fully ordered or a
\* release one (the labels of Flushing), if Flush wasn't faster; and the
\* early look of a dput() at ->d_flags (PutPeek) or of a get at ->d_seq
\* (GetPeek) stands until something is written to the word its decrement
\* or increment is atomic on
View(dd) == [lru |-> dd.lru # "none", refd |-> dd.refd, del |-> dd.nocache]
MemStep(t) ==
    /\ mem' = [mem EXCEPT !.gpw = {u \in @ : InRcu(own', dlock', ilock', u)}]
    /\ fm' = IF ~SB \/ dlock' = NoTask \/ (dlock = t /\ pc[t] \in Flushing) THEN View(d') ELSE fm
    /\ pk' = IF WordWritten(cnt, cnt', dlock, dlock', pc[t]) THEN {}
             ELSE {u \in pk \cup {t} : pc'[u] = "pq" \/ (pc'[u] = "g" /\ reg'[u].fl)}

Hist(S) == IF TRACK_HIST THEN hist \cup S ELSE hist
Others(t) == BaseRefs > 0 \/ \E u \in Tasks \ {t} : own[u].refs > 0
Held == BaseRefs > 0 \/ \E u \in Tasks : own[u].refs > 0
G == IF FIX_PUT_GUARD THEN 1 ELSE 0
\* the rcu_read_lock() of lock_for_kill() while it changes locks, and of
\* select_collect2() for its victim
KB == IF FIX_KILL_BRIDGE THEN 1 ELSE 0
VB == IF FIX_VICTIM_RCU THEN 1 ELSE 0
\* t is taking a reference to a dentry it found in the hash
HashGet(t) == reg[t].gt \in {"w2", "ap2"}
\* the second read of ->d_seq of t: the early one if it stands (GetPeek)
Seq2(t) == IF reg[t].fl THEN reg[t].x ELSE d.seq
\* the check of ->d_seq of t passes although d_delete() or afs_unlink()
\* acted as the only user since t found the dentry
Blind(t, same) == IF same /\ reg[t].s < d.sseq THEN {"walk_blind"} ELSE {}

Init ==
    \E f \in Mixes : \E n \in START :
        LET i == Inits[n] IN
        /\ InitOK(i, f)
        /\ cnt = Refs0(f)
        /\ dlock = NoTask
        /\ ilock = NoTask
        /\ d = [hashed |-> i.hashed, pos |-> i.pos, lru |-> i.lru, shr |-> NoTask, refd |-> i.refd,
                seq |-> 0, killed |-> FALSE, stash |-> i.stash, norcu |-> i.norcu, nocache |-> i.nocache,
                dead |-> FALSE, sseq |-> 0, priv |-> FALSE, ulk |-> FALSE, fuse |-> n \in FuseInits,
                tree |-> n \in FuseInits, blk |-> NoTask]
        /\ fm = [lru |-> i.lru # "none", refd |-> i.refd, del |-> i.nocache]
        /\ pk = {}
        /\ mem = [st |-> "live", gpw |-> {}]
        /\ pc = [t \in Tasks |-> IF f[t] = "none" THEN "done" ELSE IF t = PRIO THEN "sleep" ELSE "next"]
        /\ reg = [t \in Tasks |-> Reg0]
        /\ own = [t \in Tasks |-> [kind |-> f[t], refs |-> IF f[t] \in Holders THEN 1 ELSE 0,
                                   pend |-> 0, val |-> f[t] \in Holders /\ i.pos, rd |-> 0, owe |-> 0]]
        /\ bad = {}
        /\ hist = {}

(* ---- end of shared ------------------------------------------------------ *)

(* ---- the count ---------------------------------------------------------- *)

ASSUME BITS >= 3

M == 2^BITS
Half == 2^(BITS - 1)
MIN == -Half                            \* INT_MIN
MAX == Half - 1                         \* INT_MAX
DEADVAL == -(2^(BITS - 2))              \* __LOCKREF_DEAD_VAL
Wrap(c) == ((c + Half + M) % M) - Half
IsDead(c) == c = DEADVAL                \* lockref_is_dead()
Refs(c) == c                            \* d_count()
\* the cmpxchg of lib/lockref.c only goes through while ->d_lock is free
Unlocked == ~FIX_LOCKREF \/ dlock = NoTask

(* ---- lockref_get_not_dead(), lockref_get_not_zero(), lockref_get() ------ *)
(* entered at "g" with reg.gt where to go with the reference; without one    *)
(* the alias walk goes to "i4" and everybody else to "gx"                    *)

GetFail(t) == IF reg[t].gt = "i3" THEN "i4" ELSE "gx"

\* lockref_get_not_dead() of the walk and the stash, lockref_get_not_zero()
\* of dget_parent(), lockref_get() of the alias list: the cmpxchg loop, or
\* spin_lock(), the same under the lock, spin_unlock()
Get(t) ==
    LET ok == IF own[t].kind \in {"parent", "parent2"} THEN cnt > 0
              ELSE IF own[t].kind = "alias" THEN TRUE
              ELSE cnt >= 0
        \* an early look at ->d_seq stands for a get that took no lock
        early == reg[t].fl /\ ok /\ (t \in pk \/ GET_ORDER = "none")
    IN
    /\ pc[t] = "g"
    /\ Unlocked
    /\ cnt' = IF ok THEN Wrap(cnt + 1) ELSE cnt
    /\ own' = [own EXCEPT ![t].refs = IF ok THEN @ + 1 ELSE @]
    /\ reg' = [reg EXCEPT ![t].fl = early]
    /\ pc' = [pc EXCEPT ![t] = IF ok THEN reg[t].gt ELSE GetFail(t)]
    /\ bad' = bad \cup Touch(t)
                  \cup (IF ~ok /\ HashGet(t) /\ d.hashed THEN {"dead_hashed"} ELSE {})
    /\ hist' = Hist((IF ok THEN {} ELSE {"get_dead"} \cup (IF HashGet(t) THEN {"hash_fail"} ELSE {}))
                    \cup (IF early THEN {"get_early"} ELSE {}))
    /\ UNCHANGED <<dlock, ilock, d>>
    /\ MemStep(t)

\* GET_ORDER = "rmb", a relaxed get in front of the smp_rmb() of
\* read_seqcount_retry(): the second read of ->d_seq is ordered after the
\* read half of the get and not after its write half.  So it can come
\* first, as long as nothing else writes the word in between (pk) and the
\* get needs no slowpath.  "none", no smp_rmb(): it can come first whatever
\* happens in between
GetPeek(t) ==
    /\ pc[t] = "g"
    /\ HashGet(t)
    /\ GET_ORDER # "full"
    /\ GET_ORDER = "none" \/ cnt >= 0
    /\ ~reg[t].fl
    /\ reg' = [reg EXCEPT ![t].fl = TRUE, ![t].x = d.seq]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, pc, own, hist>>
    /\ MemStep(t)

\* rcu_read_unlock() of a walk, a stashed_dentry_get() or a dget_parent()
\* that got no reference
GetOut(t) ==
    /\ pc[t] = "gx"
    /\ own' = [own EXCEPT ![t].rd = @ - 1]
    /\ reg' = [reg EXCEPT ![t].ip = IF own[t].kind = "ploop" THEN @ - 1 ELSE @]
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ UNCHANGED <<cnt, dlock, ilock, d, bad, hist>>
    /\ MemStep(t)

\* dget_alias_ilocked() for DCACHE_NORCU: spin_lock(&dentry->d_lock), only a
\* count above zero, dget_dlock(), spin_unlock()
GetNorcu(t) ==
    LET ok == cnt > 0 IN
    /\ pc[t] = "gn"
    /\ dlock = NoTask
    /\ cnt' = IF ok THEN Wrap(cnt + 1) ELSE cnt
    /\ own' = [own EXCEPT ![t].refs = IF ok THEN @ + 1 ELSE @]
    /\ pc' = [pc EXCEPT ![t] = IF ok THEN "i3" ELSE "i4"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF ok THEN {} ELSE {"norcu_refused"})
    /\ UNCHANGED <<dlock, ilock, d, reg>>
    /\ MemStep(t)

(* ---- dput() ------------------------------------------------------------- *)
(* entered at "p" by a task that holds a reference                           *)

\* PUT_ORDER = "rmb", the relaxed cmpxchg of lockref_put_return() in front
\* of the smp_rmb() of retain_dentry(): the read of ->d_flags is ordered
\* after the read half of the cmpxchg and not after its write half.  So it
\* can come first, as
\* long as nothing else writes the word in between (pk).  "none", no
\* smp_rmb(): it can come first whatever happens in between.  A look only
\* matters for a decrement that returns zero, so with "rmb" only a count
\* of one is looked at early
PutPeek(t) ==
    /\ pc[t] = "p"
    /\ own[t].refs > 0 \/ THEFT
    /\ PUT_ORDER # "full"
    /\ PUT_ORDER = "none" \/ cnt = 1
    /\ reg' = [reg EXCEPT ![t].fl = fm.lru, ![t].fr = fm.refd]
    /\ own' = [own EXCEPT ![t].rd = @ + G]
    /\ pc' = [pc EXCEPT ![t] = "pq"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, hist>>
    /\ MemStep(t)

\* lockref_put_return() after an early look: the look stands in for the read
\* of retain_dentry() if nothing was written to the word since
PutDecQ(t) ==
    LET fail == ~Unlocked \/ cnt <= 0
        imb == own[t].refs = 0
        c == Wrap(cnt - 1)
        stands == t \in pk \/ PUT_ORDER = "none"
        nxt == IF fail THEN "pn" ELSE IF c > 0 THEN "next" ELSE IF stands THEN "ph" ELSE "pf"
    IN
    /\ pc[t] = "pq"
    /\ cnt' = IF fail THEN cnt ELSE c
    /\ own' = [own EXCEPT ![t].refs = IF fail \/ imb THEN @ ELSE @ - 1,
                          ![t].val = @ /\ (fail \/ own[t].refs > 1),
                          ![t].rd = IF nxt = "next" THEN @ - G ELSE @]
    /\ reg' = [reg EXCEPT ![t].fl = @ /\ nxt = "ph", ![t].fr = @ /\ nxt = "ph"]
    /\ pc' = [pc EXCEPT ![t] = nxt]
    /\ bad' = bad \cup Touch(t) \cup (IF imb /\ ~fail THEN {"theft"} ELSE {})
    /\ hist' = Hist((IF ~Unlocked THEN {"put_locked"} ELSE {})
                    \cup (IF nxt = "ph" THEN {"put_early"} ELSE {}))
    /\ UNCHANGED <<dlock, ilock, d>>
    /\ MemStep(t)

\* a dput() for a reference that nobody holds (xput, put2) comes when the
\* count has none in it: XPUT_AT says which count that is.  THEFT: it comes
\* whenever it likes, also for a count that has another task's reference
ImbAt == THEFT \/ (IF XPUT_AT = "idle" THEN cnt = 0
                   ELSE IF XPUT_AT = "dead" THEN IsDead(cnt)
                   ELSE cnt <= 0)

\* ... and if the count is never like that it doesn't come at all
XputSkip(t) ==
    /\ pc[t] = "p"
    /\ own[t].refs = 0
    /\ ~ImbAt
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ UNCHANGED <<cnt, dlock, ilock, d, reg, own, bad, hist>>
    /\ MemStep(t)

\* fast_dput(): rcu_read_lock(), lockref_put_return(): -1 while ->d_lock is
\* held or for a count that isn't above zero; else more references left, or
\* the last one.  A task that holds no reference takes another task's if
\* the cmpxchg goes through
PutDec(t) ==
    LET fail == ~Unlocked \/ cnt <= 0
        imb == own[t].refs = 0
        c == Wrap(cnt - 1)
        nxt == IF fail THEN "pn" ELSE IF c > 0 THEN "next" ELSE "pf"
    IN
    /\ pc[t] = "p"
    /\ ~imb \/ ImbAt
    /\ cnt' = IF fail THEN cnt ELSE c
    /\ own' = [own EXCEPT ![t].refs = IF fail \/ imb THEN @ ELSE @ - 1,
                          ![t].val = @ /\ (fail \/ own[t].refs > 1),
                          ![t].rd = IF nxt = "next" THEN @ ELSE @ + G]
    /\ pc' = [pc EXCEPT ![t] = nxt]
    /\ bad' = bad \cup Touch(t) \cup (IF imb /\ ~fail THEN {"theft"} ELSE {})
    /\ hist' = Hist(IF ~Unlocked THEN {"put_locked"} ELSE {})
    /\ UNCHANGED <<dlock, ilock, d, reg>>
    /\ MemStep(t)

\* the lock was held: spin_lock(&dentry->d_lock), rcu_read_unlock()
PutWait(t) ==
    /\ pc[t] = "pn"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ own' = [own EXCEPT ![t].rd = @ - G]
    /\ pc' = [pc EXCEPT ![t] = "pm"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, hist>>
    /\ MemStep(t)

\* WARN_ON_ONCE(lockref_is_dead_or_zero()) and spin_unlock(); else the count
\* is dropped with the lock held.  For a task that holds no reference the
\* warning is the dput() that is found out ("imb"); if another task took a
\* reference since the cmpxchg was refused there is no warning and that
\* reference is dropped ("theft").  A task that holds one and is warned is
\* the one whose reference was taken ("warn_balanced")
PutUnder(t) ==
    LET warn == cnt = DEADVAL \/ cnt = 0
        imb == own[t].refs = 0
    IN
    /\ pc[t] = "pm"
    /\ cnt' = IF warn THEN cnt ELSE Wrap(cnt - 1)
    /\ own' = [own EXCEPT ![t].refs = IF imb THEN @ ELSE @ - 1, ![t].val = @ /\ own[t].refs > 1]
    /\ dlock' = IF warn THEN NoTask ELSE dlock
    /\ pc' = [pc EXCEPT ![t] = IF warn THEN "next" ELSE "pi"]
    /\ bad' = bad \cup Touch(t) \cup (IF warn THEN {"warn_put"} ELSE {})
                  \cup (IF warn /\ imb THEN {"imb"} ELSE {})
                  \cup (IF warn /\ ~imb THEN {"warn_balanced"} ELSE {})
                  \cup (IF ~warn /\ imb THEN {"theft"} ELSE {})
    /\ UNCHANGED <<ilock, d, reg, hist>>
    /\ MemStep(t)

\* retain_dentry(dentry, false): READ_ONCE(dentry->d_flags)
PutFlags(t) ==
    /\ pc[t] = "pf"
    /\ reg' = [reg EXCEPT ![t].fl = fm.lru, ![t].fr = fm.refd]
    /\ pc' = [pc EXCEPT ![t] = "ph"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, own, hist>>
    /\ MemStep(t)

\* retain_dentry(dentry, false): d_unhashed(), and what the flags said: on a
\* list and referenced means nothing to do, rcu_read_unlock()
PutHashed(t) ==
    LET keep == d.hashed /\ ~d.nocache /\ (reg[t].fl \/ ~FIX_RETAIN_LRU) /\ reg[t].fr IN
    /\ pc[t] = "ph"
    /\ own' = [own EXCEPT ![t].rd = IF keep THEN @ - G ELSE @]
    /\ reg' = [reg EXCEPT ![t].fl = FALSE, ![t].fr = FALSE]
    /\ pc' = [pc EXCEPT ![t] = IF keep THEN "next" ELSE "pl"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF keep THEN {"retain_lockless"} ELSE {})
    /\ UNCHANGED <<cnt, dlock, ilock, d>>
    /\ MemStep(t)

\* spin_lock(&dentry->d_lock), rcu_read_unlock()
PutLocked(t) ==
    /\ pc[t] = "pl"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ own' = [own EXCEPT ![t].rd = @ - G]
    /\ pc' = [pc EXCEPT ![t] = "pi"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, hist>>
    /\ MemStep(t)

\* a count that isn't zero: somebody else has it or it is dead, spin_unlock()
PutIdle(t) ==
    /\ pc[t] = "pi"
    /\ dlock' = IF cnt = 0 THEN dlock ELSE NoTask
    /\ pc' = [pc EXCEPT ![t] = IF cnt = 0 THEN "pr" ELSE "next"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* retain_dentry(dentry, true): keep it (d_lru_add() or DCACHE_REFERENCED)
\* and spin_unlock(), or finish_dput() kills it
Retain(t) ==
    LET keep == d.hashed /\ ~d.nocache IN
    /\ pc[t] = "pr"
    /\ d' = IF ~keep THEN d
            ELSE IF d.lru = "none" THEN [d EXCEPT !.lru = "lru"]
            ELSE [d EXCEPT !.refd = TRUE]
    /\ dlock' = IF keep THEN NoTask ELSE dlock
    /\ pc' = [pc EXCEPT ![t] = IF keep THEN "next" ELSE "k1"]
    /\ bad' = bad \cup Touch(t) \cup (IF d.dead THEN {"retain_dead"} ELSE {})
    /\ hist' = Hist(IF keep /\ d.lru = "none" THEN {"retain_add"} ELSE {})
    /\ UNCHANGED <<cnt, ilock, reg, own>>
    /\ MemStep(t)

(* ---- dentry_kill() ------------------------------------------------------ *)
(* entered at "k1" with ->d_lock held                                        *)

\* lock_for_kill(): a count that isn't zero: spin_unlock(); for an idle
\* dentry spin_trylock(&inode->i_lock)
Kill1(t) ==
    LET idle == cnt = 0
        try == idle /\ d.pos /\ ilock = NoTask
        nxt == IF ~idle THEN "next" ELSE IF ~d.pos \/ try THEN "kd" ELSE "k3"
    IN
    /\ pc[t] = "k1"
    /\ ilock' = IF try THEN t ELSE ilock
    /\ dlock' = IF nxt = "next" THEN NoTask ELSE dlock
    /\ reg' = [reg EXCEPT ![t].il = try]
    /\ pc' = [pc EXCEPT ![t] = nxt]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist((IF nxt = "k3" THEN {"dance"} ELSE {})
                    \cup (IF idle THEN {} ELSE {"kill_refused"}))
    /\ UNCHANGED <<cnt, d, own>>
    /\ MemStep(t)

\* the trylock failed: rcu_read_lock(), spin_unlock()
Kill3(t) ==
    /\ pc[t] = "k3"
    /\ dlock' = NoTask
    /\ own' = [own EXCEPT ![t].rd = @ + KB]
    /\ pc' = [pc EXCEPT ![t] = "k4"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, hist>>
    /\ MemStep(t)

\* spin_lock(&inode->i_lock)
Kill4(t) ==
    /\ pc[t] = "k4"
    /\ ilock = NoTask
    /\ ilock' = t
    /\ pc' = [pc EXCEPT ![t] = "k5"]
    /\ UNCHANGED <<cnt, dlock, d, reg, own, bad, hist>>
    /\ MemStep(t)

\* spin_lock(&dentry->d_lock)
Kill5(t) ==
    /\ pc[t] = "k5"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "k6"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* inode == dentry->d_inode or the dentry went negative, rcu_read_unlock(),
\* and the count again
Kill6(t) ==
    LET idle == cnt = 0 \/ ~FIX_KILL_RECHECK
        keepi == d.pos /\ idle
    IN
    /\ pc[t] = "k6"
    /\ ilock' = IF keepi THEN ilock ELSE NoTask
    /\ dlock' = IF idle THEN dlock ELSE NoTask
    /\ own' = [own EXCEPT ![t].rd = @ - KB]
    /\ reg' = [reg EXCEPT ![t].il = keepi]
    /\ pc' = [pc EXCEPT ![t] = IF idle THEN "kd" ELSE "next"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF idle THEN {} ELSE {"recheck_busy"})
    /\ UNCHANGED <<cnt, d>>
    /\ MemStep(t)

\* lockref_mark_dead()
KillDead(t) ==
    /\ pc[t] = "kd"
    /\ cnt' = DEADVAL
    /\ pc' = [pc EXCEPT ![t] = "kx"]
    /\ bad' = bad \cup Touch(t)
                  \cup (IF Held THEN {"kill_busy"} ELSE {})
                  \cup (IF IsDead(cnt) THEN {"kill_twice"} ELSE {})
    /\ hist' = Hist({"kill"})
    /\ d' = [d EXCEPT !.dead = TRUE]
    /\ UNCHANGED <<dlock, ilock, reg, own>>
    /\ MemStep(t)

\* ->d_prune(), d_lru_del(), __d_drop(), dentry_unlink_inode() and the
\* unlocks
KillDetach(t) ==
    /\ pc[t] = "kx"
    /\ d' = [d EXCEPT !.stash = FALSE, !.lru = IF @ = "lru" THEN "none" ELSE @,
                      !.hashed = FALSE, !.pos = FALSE,
                      !.seq = IF d.hashed \/ d.pos THEN @ + 1 ELSE @]
    /\ dlock' = NoTask
    /\ ilock' = IF reg[t].il THEN NoTask ELSE ilock
    /\ reg' = [reg EXCEPT ![t].il = FALSE]
    /\ pc' = [pc EXCEPT ![t] = "ky"]
    /\ bad' = bad \cup Touch(t) \cup (IF d.pos /\ ~reg[t].il THEN {"kill_no_ilock"} ELSE {})
    /\ UNCHANGED <<cnt, own, hist>>
    /\ MemStep(t)

\* spin_lock_nested(&dentry->d_lock)
KillRelock(t) ==
    /\ pc[t] = "ky"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "kz"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* dentry_unlist(): DCACHE_DENTRY_KILLED; on a shrink list the owner of the
\* list frees it; spin_unlock()
KillUnlist(t) ==
    LET canfree == d.lru # "shrink" \/ ~FIX_FREE_LIST IN
    /\ pc[t] = "kz"
    /\ d' = [d EXCEPT !.killed = TRUE]
    /\ dlock' = NoTask
    /\ pc' = [pc EXCEPT ![t] = IF canfree THEN "free" ELSE "next"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF canfree THEN {} ELSE {"kill_listed"})
    /\ UNCHANGED <<cnt, ilock, reg, own>>
    /\ MemStep(t)

\* dentry_free(): its three warnings, then call_rcu(), or the free at once
\* for DCACHE_NORCU
Free(t) ==
    /\ pc[t] = "free"
    /\ mem' = IF mem.st # "live" THEN mem
              ELSE IF d.norcu THEN [st |-> "freed", gpw |-> {}]
              ELSE [st |-> "rcu", gpw |-> {u \in Tasks : InRcu(own, dlock, ilock, u)}]
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup Touch(t)
                  \cup (IF mem.st # "live" THEN {"free_twice"} ELSE {})
                  \cup (IF IsDead(cnt) THEN {} ELSE {"warn_free_alive"})
                  \cup (IF d.pos THEN {"warn_free_positive"} ELSE {})
                  \cup (IF d.lru # "none" THEN {"warn_free_listed"} ELSE {})
    /\ UNCHANGED <<cnt, dlock, ilock, d, fm, pk, reg, own, hist>>

\* the grace period ends
Gone ==
    /\ mem.st = "rcu"
    /\ mem.gpw = {}
    /\ mem' = [st |-> "freed", gpw |-> {}]
    /\ UNCHANGED <<cnt, dlock, ilock, d, fm, pk, pc, reg, own, bad, hist>>

\* SB: the store buffer of whoever holds ->d_lock drains
Flush ==
    /\ SB
    /\ fm # View(d)
    /\ fm' = View(d)
    /\ UNCHANGED <<cnt, dlock, ilock, d, pk, mem, pc, reg, own, bad, hist>>

\* PRIO: the task with priority becomes runnable
Wake ==
    /\ PRIO # NoTask
    /\ pc[PRIO] = "sleep"
    /\ pc' = [pc EXCEPT ![PRIO] = "next"]
    /\ UNCHANGED <<cnt, dlock, ilock, d, fm, pk, mem, reg, own, bad, hist>>

(* ---- shrink_dentry_list() ----------------------------------------------- *)
(* entered at "sl" by the owner of the shrink list the dentry is on          *)

\* spin_lock(&dentry->d_lock)
ListLock(t) ==
    /\ pc[t] = "sl"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "sm"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* d_shrink_del(); killed already: spin_unlock(), dentry_free(); else
\* shrink_kill()
ListDel(t) ==
    /\ pc[t] = "sm"
    /\ d' = [d EXCEPT !.lru = "none", !.shr = NoTask]
    /\ dlock' = IF d.killed THEN NoTask ELSE dlock
    /\ pc' = [pc EXCEPT ![t] = IF d.killed THEN "free" ELSE "k1"]
    /\ bad' = bad \cup Touch(t) \cup (IF d.lru = "shrink" /\ d.shr = t THEN {} ELSE {"warn_flags"})
    /\ hist' = Hist(IF d.killed THEN {"free_by_owner"} ELSE {})
    /\ UNCHANGED <<cnt, ilock, reg, own>>
    /\ MemStep(t)

(* ---- the operations ----------------------------------------------------- *)

\* the next operation of the program
Dispatch(t) ==
    LET ip == reg[t].ip
        fin == ip > Len(Prog(t))
        op == IF fin THEN "end" ELSE Prog(t)[ip]
        has == own[t].refs > 0
        first == CASE op = "walk" -> "w1"
                   [] op = "lookup" -> "l1"
                   [] op = "dget" -> (IF has THEN "dg" ELSE "next")
                   [] op = "dput" -> (IF has THEN "p" ELSE "next")
                   [] op = "delete" -> (IF has /\ d.pos THEN "x1" ELSE "next")
                   [] op = "drop" -> (IF has THEN "r1" ELSE "next")
                   [] op = "afs" -> (IF has THEN "a1" ELSE "next")
                   [] op = "shrink" -> "s1"
                   [] op = "collect" -> "c1"
                   [] op = "alias" -> "i1"
                   [] op = "aliash" -> "j1"
                   [] op = "prune" -> "q1"
                   [] op = "stash" -> "t1"
                   [] op = "parent" -> "y1"
                   [] op = "lput" -> (IF has THEN "u1" ELSE "next")
                   [] op = "discard" -> (IF has THEN "v1" ELSE "next")
                   [] op = "parallel" -> "ap1"
                   [] op = "ploop" -> "ap1"
                   [] op = "ialias" -> "e1"
                   [] op = "xput" -> "p"
                   [] OTHER -> "done"
    IN
    /\ pc[t] = "next"
    /\ pc' = [pc EXCEPT ![t] = first]
    /\ reg' = [reg EXCEPT ![t] = [Reg0 EXCEPT !.ip = IF fin THEN ip ELSE ip + 1, !.xi = (op = "xput")]]
    /\ UNCHANGED <<cnt, dlock, ilock, d, own, bad, hist>>
    /\ MemStep(t)

\* ---- the RCU path walk ----

\* __d_lookup_rcu(): in the hash; ->d_seq and whether it is positive
Walk1(t) ==
    /\ pc[t] = "w1"
    /\ own' = [own EXCEPT ![t].rd = IF d.hashed THEN @ + 1 ELSE @]
    /\ reg' = [reg EXCEPT ![t].s = IF d.hashed THEN d.seq ELSE @, ![t].p = d.hashed /\ d.pos,
                          ![t].gt = IF d.hashed THEN "w2" ELSE @]
    /\ pc' = [pc EXCEPT ![t] = IF d.hashed THEN "g" ELSE "next"]
    /\ bad' = bad \cup (IF d.hashed THEN Touch(t) ELSE {})
    /\ UNCHANGED <<cnt, dlock, ilock, d, hist>>
    /\ MemStep(t)

\* __legitimize_path(), try_to_unlazy_next(): read_seqcount_retry() after
\* the reference was taken, leave_rcu(); the reference is dropped later
\* either way
Walk2(t) ==
    LET same == Seq2(t) = reg[t].s \/ ~FIX_WALK_SEQ IN
    /\ pc[t] = "w2"
    /\ own' = [own EXCEPT ![t].rd = @ - 1, ![t].val = same /\ reg[t].p]
    /\ reg' = [reg EXCEPT ![t].s = 0, ![t].p = FALSE, ![t].gt = "next", ![t].fl = FALSE, ![t].x = 0]
    /\ pc' = [pc EXCEPT ![t] = "p"]
    /\ bad' = bad \cup Touch(t) \cup Blind(t, same)
    /\ hist' = Hist(IF same THEN {"walk_ok"} ELSE {"walk_retry"})
    /\ UNCHANGED <<cnt, dlock, ilock, d>>
    /\ MemStep(t)

\* ---- __d_lookup() ----

\* rcu_read_lock(), the hash chain
Lookup1(t) ==
    /\ pc[t] = "l1"
    /\ own' = [own EXCEPT ![t].rd = IF d.hashed THEN @ + 1 ELSE @]
    /\ pc' = [pc EXCEPT ![t] = IF d.hashed THEN "l2" ELSE "next"]
    /\ bad' = bad \cup (IF d.hashed THEN Touch(t) ELSE {})
    /\ UNCHANGED <<cnt, dlock, ilock, d, reg, hist>>
    /\ MemStep(t)

\* spin_lock(&dentry->d_lock)
Lookup2(t) ==
    /\ pc[t] = "l2"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "l3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* d_unhashed()? ->d_lockref.count++, spin_unlock(), rcu_read_unlock()
Lookup3(t) ==
    LET ok == d.hashed \/ ~FIX_LOOKUP_HASHED IN
    /\ pc[t] = "l3"
    /\ cnt' = IF ok THEN Wrap(cnt + 1) ELSE cnt
    /\ own' = [own EXCEPT ![t].refs = IF ok THEN @ + 1 ELSE @, ![t].val = ok /\ d.pos,
                          ![t].rd = @ - 1]
    /\ dlock' = NoTask
    /\ pc' = [pc EXCEPT ![t] = IF ok THEN "p" ELSE "next"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<ilock, d, reg, hist>>
    /\ MemStep(t)

\* ---- a holder ----

\* dget(): lockref_get(): the cmpxchg loop, or under the lock
Dget(t) ==
    /\ pc[t] = "dg"
    /\ Unlocked
    /\ cnt' = Wrap(cnt + 1)
    /\ own' = [own EXCEPT ![t].refs = @ + 1]
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<dlock, ilock, d, reg, hist>>
    /\ MemStep(t)

\* ---- d_delete() ----

\* spin_lock(&inode->i_lock)
Del1(t) ==
    /\ pc[t] = "x1"
    /\ ilock = NoTask
    /\ ilock' = t
    /\ pc' = [pc EXCEPT ![t] = "x2"]
    /\ UNCHANGED <<cnt, dlock, d, reg, own, bad, hist>>
    /\ MemStep(t)

\* spin_lock(&dentry->d_lock)
Del2(t) ==
    /\ pc[t] = "x2"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "x3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* ->d_lockref.count == 1?
Del3(t) ==
    /\ pc[t] = "x3"
    /\ reg' = [reg EXCEPT ![t].x = cnt]
    /\ pc' = [pc EXCEPT ![t] = "x4"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, own, hist>>
    /\ MemStep(t)

\* the only user: dentry_unlink_inode() turns it negative; else __d_drop()
Del4(t) ==
    LET sole == reg[t].x = 1 /\ d.pos IN
    /\ pc[t] = "x4"
    /\ d' = IF sole THEN [d EXCEPT !.pos = FALSE, !.hashed = @ /\ ~NEG_POLICY, !.seq = @ + 1,
                                   !.sseq = d.seq + 1]
            ELSE [d EXCEPT !.hashed = FALSE, !.seq = IF d.hashed THEN @ + 1 ELSE @]
    /\ own' = [own EXCEPT ![t].val = @ /\ ~sole]
    /\ pc' = [pc EXCEPT ![t] = "x5"]
    /\ bad' = bad \cup Touch(t) \cup (IF sole /\ Others(t) THEN {"sole"} ELSE {})
    /\ hist' = Hist(IF sole THEN {"delete_sole"} ELSE {"delete_busy"})
    /\ UNCHANGED <<cnt, dlock, ilock, reg>>
    /\ MemStep(t)

\* the unlocks
Del5(t) ==
    /\ pc[t] = "x5"
    /\ dlock' = NoTask
    /\ ilock' = NoTask
    /\ reg' = [reg EXCEPT ![t].x = 0]
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, d, own, hist>>
    /\ MemStep(t)

\* ---- d_drop() ----

\* spin_lock(), __d_drop(), spin_unlock()
Drop(t) ==
    /\ pc[t] = "r1"
    /\ dlock = NoTask
    /\ d' = [d EXCEPT !.hashed = FALSE, !.seq = IF d.hashed THEN @ + 1 ELSE @]
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, reg, own, hist>>
    /\ MemStep(t)

\* ---- afs_unlink() ----

\* spin_lock(&dentry->d_lock)
Afs1(t) ==
    /\ pc[t] = "a1"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "a2"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* d_count(dentry) > 1?
Afs2(t) ==
    /\ pc[t] = "a2"
    /\ reg' = [reg EXCEPT ![t].x = cnt]
    /\ pc' = [pc EXCEPT ![t] = "a3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, own, hist>>
    /\ MemStep(t)

\* more than one: the silly rename; else the only user: __d_drop()
Afs3(t) ==
    LET sole == reg[t].x \in {0, 1} IN
    /\ pc[t] = "a3"
    /\ d' = IF sole THEN [d EXCEPT !.hashed = FALSE, !.seq = IF d.hashed THEN @ + 1 ELSE @,
                                   !.sseq = IF d.hashed THEN d.seq + 1 ELSE @]
            ELSE d
    /\ pc' = [pc EXCEPT ![t] = "a4"]
    /\ bad' = bad \cup Touch(t) \cup (IF sole /\ Others(t) THEN {"sole"} ELSE {})
    /\ hist' = Hist(IF sole THEN {"afs_sole"} ELSE {"afs_busy"})
    /\ UNCHANGED <<cnt, dlock, ilock, reg, own>>
    /\ MemStep(t)

\* spin_unlock()
Afs4(t) ==
    /\ pc[t] = "a4"
    /\ dlock' = NoTask
    /\ reg' = [reg EXCEPT ![t].x = 0]
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, own, hist>>
    /\ MemStep(t)

\* ---- the LRU walk: dentry_lru_isolate() ----

\* on the LRU, spin_trylock(&dentry->d_lock)
Lru1(t) ==
    LET got == d.lru = "lru" /\ dlock = NoTask IN
    /\ pc[t] = "s1"
    /\ dlock' = IF got THEN t ELSE dlock
    /\ pc' = [pc EXCEPT ![t] = IF got THEN "s2" ELSE "next"]
    /\ bad' = bad \cup (IF got THEN Touch(t) ELSE {})
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* if (dentry->d_lockref.count)
Lru2(t) ==
    /\ pc[t] = "s2"
    /\ pc' = [pc EXCEPT ![t] = IF cnt # 0 THEN "s4" ELSE "s6"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* busy: d_lru_isolate(), spin_unlock(), LRU_REMOVED
Lru4(t) ==
    /\ pc[t] = "s4"
    /\ d' = [d EXCEPT !.lru = "none"]
    /\ dlock' = NoTask
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist({"lru_isolate"})
    /\ UNCHANGED <<cnt, ilock, reg, own>>
    /\ MemStep(t)

\* DCACHE_REFERENCED: clear it, LRU_ROTATE; else d_lru_shrink_move();
\* spin_unlock()
Lru6(t) ==
    /\ pc[t] = "s6"
    /\ d' = IF d.refd THEN [d EXCEPT !.refd = FALSE] ELSE [d EXCEPT !.lru = "shrink", !.shr = t]
    /\ dlock' = NoTask
    /\ pc' = [pc EXCEPT ![t] = IF d.refd THEN "next" ELSE "sl"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF d.refd THEN {"lru_rotate"} ELSE {"lru_move"})
    /\ UNCHANGED <<cnt, ilock, reg, own>>
    /\ MemStep(t)

\* ---- shrink_dcache_tree(): select_collect(), select_collect2() ----

\* d_walk() comes to the dentry unless dentry_unlist() took it off the tree:
\* spin_lock_nested(&dentry->d_lock)
Col1(t) ==
    /\ pc[t] = "c1"
    /\ d.killed \/ dlock = NoTask
    /\ dlock' = IF d.killed THEN dlock ELSE t
    /\ pc' = [pc EXCEPT ![t] = IF d.killed THEN "next" ELSE "c2"]
    /\ bad' = bad \cup (IF d.killed THEN {} ELSE Touch(t))
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* select_collect(): lockref_is_dead_or_zero(), __move_to_shrink_list(),
\* spin_unlock()
Col2(t) ==
    LET found == cnt = 0 \/ cnt = DEADVAL
        move == cnt = 0 /\ d.lru # "shrink"
    IN
    /\ pc[t] = "c2"
    /\ d' = IF move THEN [d EXCEPT !.lru = "shrink", !.shr = t] ELSE d
    /\ dlock' = NoTask
    /\ pc' = [pc EXCEPT ![t] = IF move THEN "sl" ELSE IF found THEN "c3" ELSE "next"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF move THEN {"collect_move"} ELSE {})
    /\ UNCHANGED <<cnt, ilock, reg, own>>
    /\ MemStep(t)

\* the second d_walk()
Col3(t) ==
    /\ pc[t] = "c3"
    /\ d.killed \/ dlock = NoTask
    /\ dlock' = IF d.killed THEN dlock ELSE t
    /\ pc' = [pc EXCEPT ![t] = IF d.killed THEN "next" ELSE "c4"]
    /\ bad' = bad \cup (IF d.killed THEN {} ELSE Touch(t))
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* select_collect2(): what can't be moved is the victim: rcu_read_lock();
\* spin_unlock()
Col4(t) ==
    LET found == cnt = 0 \/ cnt = DEADVAL
        move == cnt = 0 /\ d.lru # "shrink"
        victim == found /\ ~move
    IN
    /\ pc[t] = "c4"
    /\ d' = IF move THEN [d EXCEPT !.lru = "shrink", !.shr = t] ELSE d
    /\ dlock' = NoTask
    /\ own' = [own EXCEPT ![t].rd = IF victim THEN @ + VB ELSE @]
    /\ pc' = [pc EXCEPT ![t] = IF move THEN "sl" ELSE IF victim THEN "c5" ELSE "next"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF victim THEN {"collect_victim"} ELSE {})
    /\ UNCHANGED <<cnt, ilock, reg>>
    /\ MemStep(t)

\* shrink_dcache_tree(): spin_lock(&v->d_lock), rcu_read_unlock()
Col5(t) ==
    /\ pc[t] = "c5"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ own' = [own EXCEPT ![t].rd = @ - VB]
    /\ pc' = [pc EXCEPT ![t] = "c6"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, hist>>
    /\ MemStep(t)

\* lockref_is_dead(): d_add_waiter(), spin_unlock(); else shrink_kill(v)
Col6(t) ==
    LET dead == IsDead(cnt) IN
    /\ pc[t] = "c6"
    /\ dlock' = IF dead THEN NoTask ELSE dlock
    /\ pc' = [pc EXCEPT ![t] = IF ~dead THEN "k1" ELSE IF d.killed THEN "next" ELSE "c7"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF dead /\ ~d.killed THEN {"wait_dying"} ELSE {})
    /\ UNCHANGED <<cnt, ilock, d, reg, own>>
    /\ MemStep(t)

\* wait_for_completion(): dentry_unlist() completes it
Col7(t) ==
    /\ pc[t] = "c7"
    /\ d.killed
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ UNCHANGED <<cnt, dlock, ilock, d, reg, own, bad, hist>>
    /\ MemStep(t)

\* ---- the alias list: d_find_any_alias() ----

\* spin_lock(&inode->i_lock); the dentry is on ->i_dentry while it is
\* positive: dget_alias_ilocked()
Alias1(t) ==
    LET first == IF d.norcu /\ NORCU_ALIAS = "locked" THEN "gn" ELSE "g" IN
    /\ pc[t] = "i1"
    /\ ilock = NoTask
    /\ ilock' = IF d.pos THEN t ELSE ilock
    /\ reg' = [reg EXCEPT ![t].gt = IF d.pos THEN "i3" ELSE @]
    /\ pc' = [pc EXCEPT ![t] = IF d.pos THEN first ELSE "next"]
    /\ bad' = bad \cup (IF d.pos THEN Touch(t) ELSE {})
    /\ UNCHANGED <<cnt, dlock, d, own, hist>>
    /\ MemStep(t)

\* with the reference: spin_unlock(&inode->i_lock)
Alias3(t) ==
    /\ pc[t] = "i3"
    /\ ilock' = NoTask
    /\ own' = [own EXCEPT ![t].val = d.pos]
    /\ pc' = [pc EXCEPT ![t] = "p"]
    /\ UNCHANGED <<cnt, dlock, d, reg, bad, hist>>
    /\ MemStep(t)

\* without one, which only a DCACHE_NORCU dentry may do to it:
\* spin_unlock(&inode->i_lock)
Alias4(t) ==
    /\ pc[t] = "i4"
    /\ ilock' = NoTask
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup (IF d.norcu /\ NORCU_ALIAS # "plain" THEN {} ELSE {"alias_fail"})
    /\ UNCHANGED <<cnt, dlock, d, reg, own, hist>>
    /\ MemStep(t)

\* ---- the alias list: d_find_alias() of a non-directory ----

\* spin_lock(&inode->i_lock)
AliasH1(t) ==
    /\ pc[t] = "j1"
    /\ ilock = NoTask
    /\ ilock' = IF d.pos THEN t ELSE ilock
    /\ pc' = [pc EXCEPT ![t] = IF d.pos THEN "j2" ELSE "next"]
    /\ UNCHANGED <<cnt, dlock, d, reg, own, bad, hist>>
    /\ MemStep(t)

\* __d_find_alias(): spin_lock(&alias->d_lock)
AliasH2(t) ==
    /\ pc[t] = "j2"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "j3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* !d_unhashed(): dget_dlock(); the unlocks
AliasH3(t) ==
    /\ pc[t] = "j3"
    /\ cnt' = IF d.hashed THEN Wrap(cnt + 1) ELSE cnt
    /\ own' = [own EXCEPT ![t].refs = IF d.hashed THEN @ + 1 ELSE @, ![t].val = d.hashed]
    /\ dlock' = NoTask
    /\ ilock' = NoTask
    /\ pc' = [pc EXCEPT ![t] = IF d.hashed THEN "p" ELSE "next"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<d, reg, hist>>
    /\ MemStep(t)

\* ---- d_prune_aliases() ----

\* spin_lock(&inode->i_lock)
Prune1(t) ==
    /\ pc[t] = "q1"
    /\ ilock = NoTask
    /\ ilock' = IF d.pos THEN t ELSE ilock
    /\ pc' = [pc EXCEPT ![t] = IF d.pos THEN "q2" ELSE "next"]
    /\ UNCHANGED <<cnt, dlock, d, reg, own, bad, hist>>
    /\ MemStep(t)

\* spin_lock(&dentry->d_lock)
Prune2(t) ==
    /\ pc[t] = "q2"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "q3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* not DCACHE_NORCU: __move_to_shrink_list(); the unlocks
Prune3(t) ==
    LET move == ~d.norcu /\ cnt = 0 /\ d.lru # "shrink" IN
    /\ pc[t] = "q3"
    /\ d' = IF move THEN [d EXCEPT !.lru = "shrink", !.shr = t] ELSE d
    /\ dlock' = NoTask
    /\ ilock' = NoTask
    /\ pc' = [pc EXCEPT ![t] = IF move THEN "sl" ELSE "next"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF move THEN {"prune_move"} ELSE {})
    /\ UNCHANGED <<cnt, reg, own>>
    /\ MemStep(t)

\* ---- stashed_dentry_get() ----

\* guard(rcu)(), rcu_dereference() of the stashed pointer
Stash1(t) ==
    /\ pc[t] = "t1"
    /\ own' = [own EXCEPT ![t].rd = IF d.stash THEN @ + 1 ELSE @]
    /\ reg' = [reg EXCEPT ![t].gt = IF d.stash THEN "t2" ELSE @]
    /\ pc' = [pc EXCEPT ![t] = IF d.stash THEN "g" ELSE "next"]
    /\ UNCHANGED <<cnt, dlock, ilock, d, bad, hist>>
    /\ MemStep(t)

\* with the reference: the guard ends; also dget_parent()'s
\* rcu_read_unlock()
Stash2(t) ==
    /\ pc[t] = "t2"
    /\ own' = [own EXCEPT ![t].rd = @ - 1]
    /\ pc' = [pc EXCEPT ![t] = "p"]
    /\ UNCHANGED <<cnt, dlock, ilock, d, reg, bad, hist>>
    /\ MemStep(t)

\* ---- dget_parent() ----

\* rcu_read_lock(), READ_ONCE(dentry->d_parent): the dentry is somebody's
\* parent, or was until a moment ago
Parent1(t) ==
    LET there == mem.st = "live" /\ ~d.killed IN
    /\ pc[t] = "y1"
    /\ own' = [own EXCEPT ![t].rd = IF there THEN @ + 1 ELSE @]
    /\ reg' = [reg EXCEPT ![t].gt = IF there THEN "t2" ELSE @]
    /\ pc' = [pc EXCEPT ![t] = IF there THEN "g" ELSE "next"]
    /\ UNCHANGED <<cnt, dlock, ilock, d, bad, hist>>
    /\ MemStep(t)

\* ---- a put under ->d_lock ----

\* dentry_kill() of the last child: spin_lock(&parent->d_lock),
\* dentry_unlist(), d_del_child(): ->d_lockref.count--
Lput1(t) ==
    /\ pc[t] = "u1"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ cnt' = Wrap(cnt - 1)
    /\ own' = [own EXCEPT ![t].refs = @ - 1, ![t].val = @ /\ own[t].refs > 1]
    /\ pc' = [pc EXCEPT ![t] = "u3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<ilock, d, reg, hist>>
    /\ MemStep(t)

\* a count that isn't zero: spin_unlock(); else finish_dput():
\* retain_dentry()
Lput3(t) ==
    /\ pc[t] = "u3"
    /\ dlock' = IF cnt = 0 THEN dlock ELSE NoTask
    /\ pc' = [pc EXCEPT ![t] = IF cnt = 0 THEN "pr" ELSE "next"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* d_make_discardable(): spin_lock(), ->d_lockref.count--, finish_dput()
Discard1(t) ==
    /\ pc[t] = "v1"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ cnt' = Wrap(cnt - 1)
    /\ own' = [own EXCEPT ![t].refs = @ - 1, ![t].val = @ /\ own[t].refs > 1]
    /\ pc' = [pc EXCEPT ![t] = "k1"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<ilock, d, reg, hist>>
    /\ MemStep(t)

\* ---- __d_alloc_parallel(): the lookup in the hash ----

\* rcu_read_lock(), __d_lookup_rcu(): in the hash; ->d_seq
Par1(t) ==
    /\ pc[t] = "ap1"
    /\ own' = [own EXCEPT ![t].rd = IF d.hashed THEN @ + 1 ELSE @]
    /\ reg' = [reg EXCEPT ![t].s = IF d.hashed THEN d.seq ELSE @, ![t].p = d.hashed /\ d.pos,
                          ![t].gt = IF d.hashed THEN "ap2" ELSE @]
    /\ pc' = [pc EXCEPT ![t] = IF d.hashed THEN "g" ELSE "next"]
    /\ bad' = bad \cup (IF d.hashed THEN Touch(t) ELSE {})
    /\ hist' = Hist(IF d.hashed /\ reg[t].ip > 2 THEN {"parallel_again"} ELSE {})
    /\ UNCHANGED <<cnt, dlock, ilock, d>>
    /\ MemStep(t)

\* with the reference: rcu_read_unlock(), read_seqcount_retry(): the dentry
\* is returned, or dput() and the retry; without one the retry comes at
\* once ("gx").  "ploop" goes back to its lookup by running its operation
\* again
Par2(t) ==
    LET same == Seq2(t) = reg[t].s IN
    /\ pc[t] = "ap2"
    /\ own' = [own EXCEPT ![t].rd = @ - 1, ![t].val = same /\ reg[t].p]
    /\ reg' = [reg EXCEPT ![t].s = 0, ![t].p = FALSE, ![t].gt = "next", ![t].fl = FALSE, ![t].x = 0,
                          ![t].ip = IF own[t].kind = "ploop" /\ ~same THEN @ - 1 ELSE @]
    /\ pc' = [pc EXCEPT ![t] = "p"]
    /\ bad' = bad \cup Touch(t) \cup Blind(t, same)
    /\ UNCHANGED <<cnt, dlock, ilock, d, hist>>
    /\ MemStep(t)

\* ---- a plain dget() under ->i_lock: ceph's d_find_primary() ----

\* spin_lock(&inode->i_lock); the alias of a directory
IAlias1(t) ==
    /\ pc[t] = "e1"
    /\ ilock = NoTask
    /\ ilock' = IF d.pos THEN t ELSE ilock
    /\ pc' = [pc EXCEPT ![t] = IF d.pos THEN "e2" ELSE "next"]
    /\ bad' = bad \cup (IF d.pos THEN Touch(t) ELSE {})
    /\ UNCHANGED <<cnt, dlock, d, reg, own, hist>>
    /\ MemStep(t)

\* dget(): lockref_get(), of a count that may be zero; the unlock is Alias3
IAlias2(t) ==
    /\ pc[t] = "e2"
    /\ Unlocked
    /\ cnt' = Wrap(cnt + 1)
    /\ own' = [own EXCEPT ![t].refs = @ + 1]
    /\ pc' = [pc EXCEPT ![t] = "i3"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF cnt = 0 THEN {"ialias_idle"} ELSE {})
    /\ UNCHANGED <<dlock, ilock, d, reg>>
    /\ MemStep(t)

(* ---- the specification -------------------------------------------------- *)

Step(t) ==
    \/ Dispatch(t)
    \/ Get(t) \/ GetOut(t) \/ GetNorcu(t)
    \/ GetPeek(t) \/ PutPeek(t) \/ PutDecQ(t)
    \/ XputSkip(t)
    \/ PutDec(t) \/ PutWait(t) \/ PutUnder(t) \/ PutFlags(t) \/ PutHashed(t) \/ PutLocked(t)
    \/ PutIdle(t) \/ Retain(t)
    \/ Kill1(t) \/ Kill3(t) \/ Kill4(t) \/ Kill5(t) \/ Kill6(t) \/ KillDead(t)
    \/ KillDetach(t) \/ KillRelock(t) \/ KillUnlist(t)
    \/ ListLock(t) \/ ListDel(t)
    \/ Walk1(t) \/ Walk2(t) \/ Lookup1(t) \/ Lookup2(t) \/ Lookup3(t) \/ Dget(t)
    \/ Del1(t) \/ Del2(t) \/ Del3(t) \/ Del4(t) \/ Del5(t) \/ Drop(t)
    \/ Afs1(t) \/ Afs2(t) \/ Afs3(t) \/ Afs4(t)
    \/ Lru1(t) \/ Lru2(t) \/ Lru4(t) \/ Lru6(t)
    \/ Col1(t) \/ Col2(t) \/ Col3(t) \/ Col4(t) \/ Col5(t) \/ Col6(t) \/ Col7(t)
    \/ Alias1(t) \/ Alias3(t) \/ Alias4(t) \/ AliasH1(t) \/ AliasH2(t) \/ AliasH3(t)
    \/ Prune1(t) \/ Prune2(t) \/ Prune3(t) \/ Stash1(t) \/ Stash2(t) \/ Parent1(t)
    \/ Lput1(t) \/ Lput3(t) \/ Discard1(t)
    \/ Par1(t) \/ Par2(t) \/ IAlias1(t) \/ IAlias2(t)
    \/ Free(t)

AllDone == \A t \in Tasks : pc[t] = "done"
Finished == AllDone /\ UNCHANGED vars

Next == (\E t \in Tasks : Step(t)) \/ Gone \/ Flush \/ Finished

Spec == Init /\ [][Next]_vars
FairSpec == Spec /\ (\A t \in Tasks : WF_vars(Step(t))) /\ WF_vars(Gone)

\* PRIO: a task of lower priority only runs while the one with priority
\* sleeps or can't take a step, which is when it waits for a lock
Runs(t) == IF PRIO = NoTask \/ t = PRIO THEN TRUE
           ELSE pc[PRIO] = "sleep" \/ ~ENABLED Step(PRIO)

PrioNext == (\E t \in Tasks : Runs(t) /\ Step(t)) \/ Gone \/ Flush \/ Wake \/ Finished

PrioSpec == /\ Init /\ [][PrioNext]_vars
            /\ (\A t \in Tasks : WF_vars(Runs(t) /\ Step(t))) /\ WF_vars(Gone) /\ WF_vars(Wake)

(* ---- shared: the properties --------------------------------------------- *)

Labels == {"next", "done", "sleep", "g", "gs", "gl", "gk", "gx", "gn", "n1", "n2", "n3",
           "p", "pq", "pw", "pf", "ph", "pb", "pl", "pi", "pr", "pn", "pm",
           "k1", "ku", "k3", "k4", "k5", "k6", "kd", "kx", "ky", "kz", "free", "sl", "sm",
           "w1", "w2", "l1", "l2", "l3", "dg", "x1", "x2", "x3", "x4", "x5", "r1",
           "a1", "a2", "a3", "a4", "s1", "s2", "s3", "s4", "s5", "s6",
           "c1", "c2", "cm", "c3", "c4", "cn", "c5", "c6", "c7", "i1", "i3", "i4", "j1", "j2", "j3",
           "q1", "q2", "q3", "t1", "t2", "y1", "u1", "u3", "v1", "v2", "v3", "ap1", "ap2", "e1",
           "e2"} \cup XLabels
\* where a task holds ->d_lock
DLocked == {"gk", "n2", "n3", "pm", "pi", "pr", "k1", "ku", "k3", "k6", "kd", "kx", "kz", "sm",
            "l3", "x3", "x4", "x5", "a2", "a3", "a4", "s2", "s3", "s4", "s5", "s6",
            "c2", "cm", "c4", "cn", "c6", "j3", "q3", "u3", "v2", "v3"} \cup XDLocked

TotalRefs == BaseRefs + own["T1"].refs + own["T2"].refs + own["T3"].refs + own["T4"].refs
                      + own["T5"].refs + own["T6"].refs
TotalPend == own["T1"].pend + own["T2"].pend + own["T3"].pend + own["T4"].pend
             + own["T5"].pend + own["T6"].pend

TypeOK ==
    /\ cnt \in MIN..MAX
    /\ dlock \in Tasks \cup {NoTask}
    /\ ilock \in Tasks \cup {NoTask}
    /\ d.lru \in {"none", "lru", "shrink"} /\ d.shr \in Tasks \cup {NoTask} /\ d.seq \in 0..6
    /\ d.blk \in Tasks \cup {NoTask}
    /\ mem.st \in {"live", "rcu", "freed"} /\ mem.gpw \subseteq Tasks /\ pk \subseteq Tasks
    /\ \A t \in Tasks : /\ pc[t] \in Labels
                        /\ own[t].refs \in 0..8 /\ own[t].pend \in 0..1 /\ own[t].rd \in 0..2
                        /\ own[t].owe \in 0..1

\* the model itself: locks are held where the steps say, a shrink list has
\* an owner, and at the end nobody holds or waits for anything
ModelOK ==
    /\ \A t \in Tasks : (pc[t] \in DLocked) <=> (dlock = t)
    /\ (d.lru = "shrink") <=> (d.shr # NoTask)
    /\ dlock = NoTask \/ ~SB => fm = View(d)
    /\ AllDone => /\ dlock = NoTask /\ ilock = NoTask /\ d.blk = NoTask /\ ~d.priv /\ ~d.ulk
                  /\ \A t \in Tasks : own[t].rd = 0 /\ own[t].pend = 0

\* nobody touches the memory of the dentry after it was freed, unless it was
\* freed by RCU while they were inside a read-side section
NoUAF == "uaf" \notin bad

\* nobody holds a reference to a dentry that was marked dead, or whose count
\* says that it is
NoRefOnDead == d.dead \/ IsDead(cnt) => TotalRefs = 0

\* whoever found the dentry in the hash and gets no reference finds it off
\* the hash: a lookup that tries again can't find the same dentry again
FailUnhashed == "dead_hashed" \notin bad

\* retain_dentry() isn't asked about a dead dentry: ->d_delete() doesn't see
\* one that ->d_release() was called for
RetainAlive == "retain_dead" \notin bad

\* a dentry is killed only while nobody holds a reference, only once, a
\* positive one with ->i_lock held, and it is freed once
KillOnce == bad \cap {"kill_busy", "kill_twice", "kill_no_ilock", "free_twice"} = {}

\* the count is the number of references, with the increments that wait on a
\* frozen count
Ledger == IsDead(cnt) \/ Refs(cnt) = TotalRefs + TotalPend

\* d_delete() and afs_unlink() act as the only user only while nobody else
\* holds a reference
SoleUser == "sole" \notin bad

\* a reference that was validated on a positive dentry keeps it positive
PositiveStays == \A t \in Tasks : own[t].val => d.pos

\* a lookup whose check of ->d_seq passes has seen every d_delete() and
\* afs_unlink() that acted as the only user since it found the dentry
WalkSees == "walk_blind" \notin bad

\* ->i_lock keeps an alias alive: dget_alias_ilocked() only fails for
\* DCACHE_NORCU
AliasGet == "alias_fail" \notin bad

\* at the end an idle dentry is on the LRU, hashed and worth keeping, and no
\* shrink list has it
NotLost == AllDone /\ cnt = 0 => d.lru = "lru"
Reaped == AllDone /\ cnt = 0 => d.hashed /\ ~d.nocache
ListsEmpty == AllDone => d.lru # "shrink"

\* a dead dentry gets freed, and only a dead one that is off every list and
\* out of the tree
DeadFreed == AllDone /\ IsDead(cnt) => mem.st # "live"
FreedDead == mem.st # "live" => IsDead(cnt) /\ d.lru = "none" /\ d.killed /\ ~d.hashed /\ ~d.pos

\* none of the warnings fires: the one of the locked part of fast_dput(), the
\* one for a frozen count seen with ->d_lock held, D_FLAG_VERIFY() in
\* d_shrink_del(), the three of dentry_free() and the one of
\* d_clear_need_lock() for a count that isn't frozen
NoWarn == bad \cap {"warn_put", "warn_frozen", "warn_flags", "warn_free_alive",
                    "warn_free_positive", "warn_free_listed", "warn_unfreeze"} = {}

\* every task gets through
Terminates == <>AllDone

\* a dput() for a reference that nobody holds (xput, put2), with no
\* reference in the count either: it is warned about, and when everything
\* is quiet the count is the number of references again
ImbWarned == AllDone /\ "imb" \in bad => "warn_put" \in bad
ImbRestored == AllDone => IsDead(cnt) \/ cnt = TotalRefs
\* and until then: a task that holds a reference is in the count, and no dput()
\* of a reference that is held is warned about and taken back
HeldCounted == TotalRefs > 0 => IsDead(cnt) \/ Refs(cnt) > 0
NoBalancedWarn == "warn_balanced" \notin bad

\* nobody who waits for DCACHE_PRIVATE before it uses the dentry uses it
\* while an unlink or a rename acts as the only user
BlockHolds == d.ulk => \A t \in Tasks : ~reg[t].rv

(* ---- end of shared ------------------------------------------------------ *)

\* witnesses (TRACK_HIST): violated when the case is reached
NoGetDead == "get_dead" \notin hist
NoNorcuRefused == "norcu_refused" \notin hist
NoPutLocked == "put_locked" \notin hist
NoRetainLockless == "retain_lockless" \notin hist
NoRetainAdd == "retain_add" \notin hist
NoDance == "dance" \notin hist
NoKillRefused == "kill_refused" \notin hist
NoRecheckBusy == "recheck_busy" \notin hist
NoKill == "kill" \notin hist
NoKillListed == "kill_listed" \notin hist
NoFreeByOwner == "free_by_owner" \notin hist
NoWalkOk == "walk_ok" \notin hist
NoWalkRetry == "walk_retry" \notin hist
NoDeleteSole == "delete_sole" \notin hist
NoDeleteBusy == "delete_busy" \notin hist
NoAfsSole == "afs_sole" \notin hist
NoAfsBusy == "afs_busy" \notin hist
NoLruIsolate == "lru_isolate" \notin hist
NoLruRotate == "lru_rotate" \notin hist
NoLruMove == "lru_move" \notin hist
NoCollectMove == "collect_move" \notin hist
NoCollectVictim == "collect_victim" \notin hist
NoWaitDying == "wait_dying" \notin hist
NoPruneMove == "prune_move" \notin hist
NoParallelAgain == "parallel_again" \notin hist
NoHashFail == "hash_fail" \notin hist
NoPutEarly == "put_early" \notin hist
NoGetEarly == "get_early" \notin hist
NoIAliasIdle == "ialias_idle" \notin hist
NoFreed == mem.st # "freed"
=============================================================================
