---------------------------- MODULE DentryAtomic ----------------------------
(***************************************************************************)
(* The reference count of a dentry as an atomic_long_t next to ->d_lock,   *)
(* with a bit that freezes it: fs/dcache.c, include/linux/dcache.h,        *)
(* fs/namei.c, fs/libfs.c, fs/afs/dir.c and fs/ceph/mds_client.c at        *)
(* 8892f3dccc93, the series "dcache: scale the reference count".           *)
(*                                                                         *)
(* The count (->__d_count), scaled from 64 bits to BITS bits:              *)
(*                                                                         *)
(*   0 ... MAX            that many references; 0 is idle                  *)
(*   FROZEN | n           n references, frozen by a holder of ->d_lock     *)
(*   DeadLo ... DeadHi-1  dead, DEAD in the middle                         *)
(*   DeadHi ... -1        a reference was dropped that nobody held         *)
(*                                                                         *)
(* A reference is taken and dropped with one atomic operation, also while  *)
(* somebody else holds ->d_lock.  What ->d_lock still does: a dentry only  *)
(* dies with it held, and a count is only frozen and unfrozen with it      *)
(* held.  While the count is frozen dget_not_dead() waits for ->d_lock     *)
(* and whoever drops the last reference takes ->d_lock before it looks at  *)
(* the dentry.  A put that leaves a reference in the frozen count has      *)
(* nothing to look at and is done (PUT_WAIT).  lock_for_kill(),            *)
(* dentry_lru_isolate(), d_delete() and afs_unlink() freeze here.  Who     *)
(* else freezes is in ../README.md.                                        *)
(*                                                                         *)
(* GET is how dget_not_dead() takes its reference: "xadd" is the increment *)
(* of c91f0b5b7b9f, "cas" the cmpxchg loop that an earlier version of that *)
(* patch had.  8892f3dccc93 replaces rcu_read_lock() in fast_dput() by a   *)
(* region with preemption disabled.  The model has one kind of read-side   *)
(* section, so that commit is the same model; what it adds is the          *)
(* hand-over in fast_dput_slowpath(), FIX_PUT_BRIDGE.                      *)
(*                                                                         *)
(* The gets are relaxed atomics, the puts release ones, and the freeze and *)
(* the unfreeze are fully ordered.  Every step on the count is one step    *)
(* here, and what a get or a put leaves open is modelled where it is read: *)
(* a get checks ->d_seq after it (FIX_WALK_SEQ), and a put may look at     *)
(* ->d_flags ahead of its decrement as long as nothing writes the count in *)
(* between (PUT_ORDER, PutPeek): the release orders nothing behind the     *)
(* decrement.  SB adds a store buffer for the stores to ->d_flags, which a *)
(* release decrement under ->d_lock empties (Flushing).  Everything else   *)
(* about ordering is in ../litmus/.                                        *)
(*                                                                         *)
(* One dentry.  Its memory is freed by call_rcu() and stays readable for   *)
(* the tasks that were inside a read-side section then (mem.gpw), or at    *)
(* once for DCACHE_NORCU.  A task is inside a read-side section while it   *)
(* is under rcu_read_lock(), has preemption disabled or holds a spinlock.  *)
(*                                                                         *)
(* Up to six tasks, each running the program of its kind (Program).        *)
(* K1..K4 name the kinds; "any" lets one run go through every mix of the   *)
(* kinds in Kinds.  Every protection is a switch.  With one off TLC finds  *)
(* the trace it prevents.                                                  *)
(*                                                                         *)
(* The base, the same world with the count in a lockref, is                *)
(* ../../lockref-count/tla/DentryLockref.tla.  Everything between the      *)
(* "shared" markers is the same text in both.                              *)
(***************************************************************************)
EXTENDS Integers, Sequences, FiniteSets, TLC

CONSTANTS
    K1, K2, K3, K4, K5, K6, \* the kind of each task: a kind of Program, "none", or "any"
    Kinds,              \* what "any" stands for
    START,              \* the initial states to start from (names of Inits)
    BITS,               \* width of the count
    BaseRefs,           \* references that nobody drops
    NEG_POLICY,         \* d_delete_drop(): d_delete() unhashes what it turns negative
    GET,                \* dget_not_dead(): "xadd" (the series) or "cas" (an earlier version of it)
    KILL,               \* lock_for_kill(): "freeze"; "look": reads the count, d_mark_dead() stores;
                        \* "cas": reads the count, the kill is cmpxchg(0, D_COUNT_DEAD)
    NORCU_ALIAS,        \* dget_alias_ilocked() for DCACHE_NORCU: "nonzero"; "dlock": ->d_lock,
                        \* count > 0, count++; "plain": dget_not_dead()
    NO_UNFREEZE,        \* "none", or the d_clear_need_lock() that is missing: "kill_busy",
                        \* "kill_dance", "lru", "delete", "delete_busy", "afs", "afs_busy"
    FIX_KILL_RECHECK,   \* lock_for_kill() freezes again after it dropped ->d_lock for ->i_lock
    FIX_FREEZE_DEAD,    \* d_set_need_lock_if_idle() leaves a count alone that was negative already
    FIX_UNLINK_DEAD,    \* the kill has no unfreeze (d_delete() unfreezes by itself); off: it has one
    FIX_LRU_FREEZE,     \* dentry_lru_isolate() freezes before it takes a busy dentry off the LRU
    FIX_DELETE_FREEZE,  \* d_delete() freezes: d_lock_users(), not spin_lock()
    FIX_AFS_FREEZE,     \* afs_unlink() freezes: d_lock_users(), not spin_lock()
    FIX_GET_FROZEN,     \* dget_not_dead() waits for ->d_lock when the count is frozen
    FIX_SLOW_LOCK,      \* dget_not_dead_slowpath() takes ->d_lock before it says that a count is dead
    FIX_SLOW_DEAD,      \* dget_not_dead_slowpath() fails for a dead count
    FIX_DEAD_RESET,     \* dget_not_dead_slowpath() stores D_COUNT_DEAD again
    FIX_PUT_FROZEN,     \* fast_dput() goes by the frozen bit when its decrement returns a frozen count
    PUT_WAIT,           \* fast_dput_slowpath() and a count that the decrement left frozen: "last":
                        \* it takes ->d_lock if no reference is left in the count and is done if
                        \* one is; "always": it takes ->d_lock whatever is left, as the first
                        \* version of the series had it; "never": it is done whatever is left
    PUT_COND,           \* fast_dput(): "off": the decrement whatever the count is; else a
                        \* cmpxchg loop that leaves a count alone that shows no reference
                        \* (zero, frozen at zero, dead or below zero), and a dput() that finds
                        \* such a count "warn"s at once, or it does what the base does behind
                        \* lockref_put_return() ("lock"): it takes ->d_lock, warns if the count
                        \* is still zero or dead, and else takes the reference that is in the
                        \* count by then
    SLOW_ORDER,         \* fast_dput_slowpath(): "warn": the test for an imbalanced dput() comes
                        \* first; "left": the test for a frozen count with something left in
                        \* it does
    XPUT_AT,            \* the count that a dput() for a reference nobody holds finds: "idle"
                        \* (zero), "frozen" (frozen at zero), "dead", or "any" of those
    THEFT,              \* such a dput() also comes while another task holds a reference
    FIX_AFSMV_FREEZE,   \* afs_rename() freezes: d_lock_users(), not spin_lock()
    FIX_NFS_FREEZE,     \* nfs_unlink() and nfs_rename() freeze
    FIX_OVL_FREEZE,     \* ovl_lookup_positive_unlocked() freezes
    FIX_CIFS_FREEZE,    \* __cifs_unlink() freezes
    FIX_FUSE_FREEZE,    \* fuse_dentry_tree_work() freezes
    CIFS_ORDER,         \* __cifs_unlink(): "store": DCACHE_PRIVATE is set before the count is
                        \* looked at; "look": after
    FUSE_ORDER,         \* fuse_dentry_tree_work(): "store": DCACHE_OP_DELETE is set before the
                        \* count is looked at; "look": after
    GET_ORDER,          \* a get and the check of ->d_seq after it: "rmb": the relaxed get and
                        \* the smp_rmb() of read_seqcount_retry(); "full": a fully ordered get;
                        \* "none": relaxed and no smp_rmb(); "acquire": no smp_rmb() and an
                        \* _acquire get, with the second look of the slowpath a plain read
    PUT_ORDER,          \* fast_dput(): "rmb": atomic_long_dec_return_release() and the smp_rmb()
                        \* of retain_dentry(), which is also what a relaxed decrement with the
                        \* smp_rmb() is here; "full": atomic_long_dec_return(); "none": no smp_rmb()
    FIX_PUT_IDLE,       \* fast_dput_slowpath() tests d_idle(), not !d_count()
    FIX_UNFREEZE_ATOMIC, \* d_clear_need_lock() clears the bit; off: stores the count read at the freeze
    FIX_FREE_LIST,      \* dentry_kill() leaves a dentry on a shrink list to the list's owner
    FIX_LOOKUP_HASHED,  \* __d_lookup() checks d_unhashed() under ->d_lock
    FIX_RETAIN_LRU,     \* the lockless retain_dentry() looks at DCACHE_LRU_LIST
    FIX_WALK_SEQ,       \* the RCU walk checks ->d_seq after it took the reference
    FIX_KILL_BRIDGE,    \* lock_for_kill() is under rcu_read_lock() while it changes locks
    FIX_VICTIM_RCU,     \* select_collect2() hands its victim over under rcu_read_lock()
    FIX_PUT_GUARD,      \* fast_dput() is a read-side section from the decrement on
    FIX_PUT_BRIDGE,     \* fast_dput_slowpath(): rcu_read_lock() before preempt_enable()
    FIX_NORCU_CALLERS,  \* nobody freezes the count of a DCACHE_NORCU dentry that has references
    FIX_ILOCK_CALLERS,  \* nobody freezes without ->i_lock where a plain dget() under ->i_lock
                        \* finds an idle dentry
    DISCARD,            \* d_make_discardable(): "release": atomic_long_dec_return_release(), and
                        \* a result that isn't zero is somebody else's reference: spin_unlock();
                        \* "relaxed": the same with atomic_long_dec_return_relaxed(); "full": with
                        \* atomic_long_dec_return(); "always": atomic_long_dec() and finish_dput()
                        \* whatever is left, as it was before it went by the result; "look":
                        \* atomic_long_dec() and a look at the count in place of the result;
                        \* "before": the look comes first
    FIX_DISCARD_CLEAN,  \* d_make_discardable() stores nothing in front of its decrement that the
                        \* lockless retain_dentry() reads; off: it takes the dentry off the LRU
    PRIO,               \* "none", or the task that has priority: it sleeps until Wake and from
                        \* then on nobody else runs while it can
    SB,                 \* stores to ->d_flags go through a store buffer (see MemStep)
    TRACK_HIST          \* record the witnesses

\* the labels at which the holder of ->d_lock does a read-modify-write that
\* orders its stores before it: the fully ordered d_set_need_lock_if_idle(),
\* d_set_need_lock(), d_clear_need_lock(), with KILL = "cas" the cmpxchg (if
\* it fails the unlock follows), and with DISCARD = "release" or "full" the
\* decrement of d_make_discardable().  The unfreeze of d_unlock_users()
\* isn't here: the unlock is in the same step
Flushing == (IF KILL = "freeze" THEN {"k1", "k6"} ELSE IF KILL = "cas" THEN {"kd"} ELSE {})
            \cup (IF FIX_DELETE_FREEZE THEN {"x3"} ELSE {})
            \cup (IF FIX_AFS_FREEZE THEN {"a2"} ELSE {})
            \cup (IF FIX_LRU_FREEZE THEN {"s3", "s5"} ELSE {})
            \cup (IF DISCARD \in {"release", "full"} THEN {"v2"} ELSE {})
            \cup (IF FIX_AFSMV_FREEZE THEN {"am2"} ELSE {})
            \cup (IF FIX_NFS_FREEZE THEN {"nf2"} ELSE {})
            \cup (IF FIX_OVL_FREEZE THEN {"ov3"} ELSE {})
            \cup (IF FIX_CIFS_FREEZE THEN {"cf3"} ELSE {})
            \cup (IF FIX_FUSE_FREEZE THEN {"f4"} ELSE {})

\* what the read-modify-write of a get or a put is atomic against: another
\* write of the count (c0, c1: the count before and after a step)
WordWritten(c0, c1, l0, l1, lab) == c0 # c1

\* the kinds, labels and initial states that only this model has: the other
\* callers of d_lock_users(), and the lookups that wait for the flag that
\* three of them set.  The directory's ->i_rwsem lets one unlink or rename
\* at a time set that flag
XProgram == [
    afsmv  |-> <<"dget", "afsmv", "dput", "dput">>,  \* afs_rename() by a holder, for its target
    nfsul  |-> <<"nfsul", "dput">>,                   \* nfs_unlink() by a holder
    nfsmv  |-> <<"dget", "nfsmv", "dput", "dput">>,  \* nfs_rename() by a holder, for its target
    ovl    |-> <<"ovl">>,                             \* ovl_lookup_positive_unlocked() and its dput()
    cifs   |-> <<"cifs", "dput">>,                    \* __cifs_unlink() by a holder
    fuse   |-> <<"fuse">>,                            \* fuse_dentry_tree_work()
    reval  |-> <<"reval">>,                           \* an RCU walk that leaves RCU mode and revalidates
    lreval |-> <<"lreval">> ]                         \* __d_lookup() and the revalidation
XOrd == [afsmv |-> 24, nfsul |-> 25, nfsmv |-> 26, ovl |-> 27, cifs |-> 28, fuse |-> 29,
         reval |-> 30, lreval |-> 31]
XHolders == {"afsmv", "nfsul", "nfsmv", "cifs"}
XLabels == {"pg", "po", "kr", "kb", "am1", "am2", "am3", "am4",
            "nf1", "nf2", "nf3", "nf4", "nf5", "ov1", "ov2", "ov3", "ov4", "ov5",
            "cf1", "cf2", "cf3", "cf4", "cf5", "cf6",
            "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "rv2", "rv3"}
XDLocked == {"po", "am2", "am3", "am4", "nf2", "nf3", "nf4", "ov3", "ov4", "ov5",
             "cf3", "cf4", "f4", "f5", "f6", "f7"}
\* ... and the plain dget() under ->i_lock (ialias) meets none of those that
\* act as the only user under a freeze, as it doesn't meet afs_unlink()
XInitOK(f) == /\ Cardinality({t \in DOMAIN f : f[t] \in {"nfsul", "nfsmv", "cifs"}}) <= 1
              /\ FIX_ILOCK_CALLERS =>
                    ~(\E t, u \in DOMAIN f : /\ f[t] = "ialias"
                                             /\ f[u] \in {"afsmv", "nfsul", "nfsmv", "ovl", "cifs"})

ASSUME CIFS_ORDER \in {"store", "look"} /\ FUSE_ORDER \in {"store", "look"}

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

ASSUME BITS >= 4

M == 2^BITS
Half == 2^(BITS - 1)
MIN == -Half                            \* LONG_MIN
MAX == Half - 1                         \* LONG_MAX
FROZEN == MIN                           \* D_COUNT_NEED_LOCK
DeadLo == -(2^(BITS - 2))               \* D_COUNT_DEAD_MIN, LONG_MIN / 2
DeadHi == -(2^(BITS - 3))               \* D_COUNT_DEAD_MAX + 1, LONG_MIN / 4
DEAD == DeadLo + 2^(BITS - 4)           \* D_COUNT_DEAD
Wrap(c) == ((c + Half + M) % M) - Half
IsFrozen(c) == c < DeadLo               \* __d_need_lock()
IsDead(c) == c >= DeadLo /\ c < DeadHi  \* __d_count_dead()
\* d_count()
Refs(c) == IF c >= 0 THEN c ELSE IF IsFrozen(c) THEN c - FROZEN ELSE 0
\* d_idle(): no references and not dead.  It masks D_COUNT_NEED_LOCK, so a
\* count that is frozen at zero is idle as well
Idle(c) == c = 0 \/ c = FROZEN
Or(c) == IF c >= 0 THEN c + FROZEN ELSE c       \* | D_COUNT_NEED_LOCK
AndNot(c) == IF c < 0 THEN c - FROZEN ELSE c    \* & ~D_COUNT_NEED_LOCK
ASSUME /\ SLOW_ORDER \in {"warn", "left"} /\ PUT_COND \in {"off", "lock", "warn"}
       /\ XPUT_AT \in {"idle", "frozen", "dead", "any"}

\* d_clear_need_lock() at a place: it clears the bit whatever the count is
Unfreeze(place, t) == IF NO_UNFREEZE = place THEN cnt
                      ELSE IF ~FIX_UNFREEZE_ATOMIC THEN reg[t].x
                      ELSE AndNot(cnt)
\* d_unlock_users() at a place: a dead count is left alone and
\* d_clear_need_lock() is called for every other one
UnlockFrozen(place, t) == IF IsDead(cnt) THEN cnt ELSE Unfreeze(place, t)
\* VFS_WARN_ON_ONCE() of d_clear_need_lock() for a count that isn't frozen
UnfWarn(place) == IF NO_UNFREEZE = place \/ ~FIX_UNFREEZE_ATOMIC THEN {}
                  ELSE IF ~IsFrozen(cnt) THEN {"warn_unfreeze"}
                  ELSE {}
UnlockWarn(place) == IF IsDead(cnt) THEN {} ELSE UnfWarn(place)

(* ---- dget_not_dead() ---------------------------------------------------- *)
(* entered at "g" with reg.gt where to go with the reference; without one    *)
(* the alias walk goes to "i4" and everybody else to "gx"                    *)

GetFail(t) == IF reg[t].gt = "i3" THEN "i4" ELSE "gx"

\* a put left nothing in a frozen count but increments that wait (see
\* PutLeft), and nobody holds a reference now
PendOnly == ~Held /\ hist \cap {"put_pend_kill", "put_pend_lru", "put_pend_delete", "put_pend_afs"} # {}

\* dget_not_dead(): atomic_long_add_negative(1); with "cas" the cmpxchg loop,
\* which is its last cmpxchg
Get(t) ==
    LET c == Wrap(cnt + 1)
        ok == IF GET = "cas"
              THEN cnt >= 0 \/ (~FIX_GET_FROZEN /\ IsFrozen(cnt))
              ELSE c >= 0 \/ (~FIX_GET_FROZEN /\ IsFrozen(cnt))
        add == GET = "xadd" \/ ok
        pend == GET = "xadd" /\ ~ok /\ IsFrozen(cnt)
        slow == IF GET = "cas" /\ FIX_SLOW_LOCK THEN "gl" ELSE "gs"
        \* an early look at ->d_seq stands for a get that needs no slowpath
        early == reg[t].fl /\ ok /\ (t \in pk \/ GET_ORDER = "none")
    IN
    /\ pc[t] = "g"
    /\ cnt' = IF add THEN c ELSE cnt
    /\ own' = [own EXCEPT ![t].refs = IF ok THEN @ + 1 ELSE @, ![t].pend = IF pend THEN 1 ELSE 0]
    /\ reg' = [reg EXCEPT ![t].fl = early]
    /\ pc' = [pc EXCEPT ![t] = IF ok THEN reg[t].gt ELSE slow]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist((IF pend THEN {"get_pending"} ELSE {})
                    \cup (IF ~ok /\ IsDead(cnt) THEN {"get_dead"} ELSE {})
                    \cup (IF early THEN {"get_early"} ELSE {}))
    /\ UNCHANGED <<dlock, ilock, d>>
    /\ MemStep(t)

\* dget_not_dead_slowpath() in front of spin_lock(): with "xadd" a count that
\* was unfrozen in the meantime is a reference.  FIX_SLOW_LOCK off, the
\* slowpath before it took ->d_lock for a dead count: d_dead() is answered
\* here, and with "xadd" so is a count below zero
GetSlow(t) ==
    LET c == cnt
        r == IF GET = "xadd" /\ c >= 0 THEN [n |-> "t", c |-> c]
             ELSE IF FIX_SLOW_LOCK THEN [n |-> "l", c |-> c]
             ELSE IF GET = "cas" THEN (IF IsDead(c) THEN [n |-> "f", c |-> c] ELSE [n |-> "l", c |-> c])
             ELSE IF IsDead(c) THEN (IF FIX_SLOW_DEAD
                                     THEN [n |-> "f", c |-> IF FIX_DEAD_RESET THEN DEAD ELSE c]
                                     ELSE [n |-> "t", c |-> c])
             ELSE IF ~IsFrozen(c) THEN [n |-> "f", c |-> Wrap(c - 1)]
             ELSE [n |-> "l", c |-> c]
    IN
    /\ pc[t] = "gs"
    /\ cnt' = r.c
    /\ own' = [own EXCEPT ![t].refs = IF r.n = "t" THEN @ + 1 ELSE @,
                          ![t].pend = IF r.n = "l" THEN @ ELSE 0]
    /\ reg' = [reg EXCEPT ![t].fl = @ /\ r.n = "t"]
    /\ pc' = [pc EXCEPT ![t] = IF r.n = "t" THEN reg[t].gt ELSE IF r.n = "f" THEN GetFail(t) ELSE "gl"]
    /\ bad' = bad \cup Touch(t)
                  \cup (IF r.n = "f" /\ HashGet(t) /\ d.hashed THEN {"dead_hashed"} ELSE {})
    /\ hist' = Hist((IF r.n = "t" THEN {"get_unfrozen"} ELSE {})
                    \cup (IF r.n = "t" /\ own[t].pend = 1 /\ PendOnly THEN {"pend_ref"} ELSE {}))
    /\ UNCHANGED <<dlock, ilock, d>>
    /\ MemStep(t)

\* GET_ORDER = "acquire" or "none": nothing orders the second read of
\* ->d_seq after the look of the slowpath, a plain read, so it can come
\* before the look that finds the count unfrozen
GetPeekS(t) ==
    /\ pc[t] = "gs"
    /\ HashGet(t)
    /\ GET_ORDER \in {"acquire", "none"}
    /\ ~reg[t].fl
    /\ reg' = [reg EXCEPT ![t].fl = TRUE, ![t].x = d.seq]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, pc, own, hist>>
    /\ MemStep(t)

\* spin_lock(&dentry->d_lock)
GetLock(t) ==
    /\ pc[t] = "gl"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "gk"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist({"get_waited"})
    /\ UNCHANGED <<cnt, ilock, d, reg, own>>
    /\ MemStep(t)

\* the count with the lock held, VFS_WARN_ON_ONCE() if it is frozen,
\* spin_unlock().  With "cas" the reference is taken here with dget_dlock().
\* With "xadd" a dead count is put back to D_COUNT_DEAD and a count below
\* zero gets the increment taken back (FIX_SLOW_LOCK off: both were done
\* without the lock, see GetSlow)
GetLocked(t) ==
    LET ok == cnt >= 0 \/ ~FIX_SLOW_DEAD
        undo == GET = "xadd" /\ FIX_SLOW_LOCK /\ ~ok
    IN
    /\ pc[t] = "gk"
    /\ cnt' = IF GET = "cas" /\ ok THEN Wrap(cnt + 1)
              ELSE IF ~undo THEN cnt
              ELSE IF IsDead(cnt) THEN (IF FIX_DEAD_RESET THEN DEAD ELSE cnt)
              ELSE Wrap(cnt - 1)
    /\ own' = [own EXCEPT ![t].refs = IF ok THEN @ + 1 ELSE @, ![t].pend = 0]
    /\ dlock' = NoTask
    /\ pc' = [pc EXCEPT ![t] = IF ok THEN reg[t].gt ELSE GetFail(t)]
    /\ bad' = bad \cup Touch(t) \cup (IF IsFrozen(cnt) THEN {"warn_frozen"} ELSE {})
                  \cup (IF ~ok /\ HashGet(t) /\ d.hashed THEN {"dead_hashed"} ELSE {})
    /\ hist' = Hist((IF ~ok /\ HashGet(t) THEN {"hash_fail"} ELSE {})
                    \cup (IF ok /\ own[t].pend = 1 /\ PendOnly THEN {"pend_ref"} ELSE {}))
    /\ UNCHANGED <<ilock, d, reg>>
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

\* dget_alias_ilocked() for DCACHE_NORCU: the cmpxchg loop that only takes a
\* count above zero
GetNorcu(t) ==
    LET ok == cnt > 0 IN
    /\ pc[t] = "gn"
    /\ cnt' = IF ok THEN Wrap(cnt + 1) ELSE cnt
    /\ own' = [own EXCEPT ![t].refs = IF ok THEN @ + 1 ELSE @]
    /\ pc' = [pc EXCEPT ![t] = IF ok THEN "i3" ELSE "i4"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF ok THEN {} ELSE {"norcu_refused"})
    /\ UNCHANGED <<dlock, ilock, d, reg>>
    /\ MemStep(t)

\* NORCU_ALIAS = "dlock", what the base does: spin_lock(&dentry->d_lock)
NorcuLock(t) ==
    /\ pc[t] = "n1"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "n2"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* count > 0?
NorcuLook(t) ==
    /\ pc[t] = "n2"
    /\ dlock' = IF cnt > 0 THEN dlock ELSE NoTask
    /\ pc' = [pc EXCEPT ![t] = IF cnt > 0 THEN "n3" ELSE "i4"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* dget_dlock(), spin_unlock()
NorcuInc(t) ==
    /\ pc[t] = "n3"
    /\ cnt' = Wrap(cnt + 1)
    /\ own' = [own EXCEPT ![t].refs = @ + 1]
    /\ dlock' = NoTask
    /\ pc' = [pc EXCEPT ![t] = "i3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<ilock, d, reg, hist>>
    /\ MemStep(t)

(* ---- dput() ------------------------------------------------------------- *)
(* entered at "p" by a task that holds a reference                           *)

\* where fast_dput_slowpath() goes for ->d_lock: with the hand-over broken
\* preempt_enable() comes first
PutLock == IF FIX_PUT_BRIDGE THEN "pl" ELSE "pb"

ASSUME PUT_WAIT \in {"last", "always", "never"}

\* fast_dput_slowpath() with the frozen count c that the decrement left: if
\* c has no reference in it the put was the last one and goes for ->d_lock,
\* because whoever froze the count may be taking the dentry off the LRU
\* right now.  Else it doesn't look at the dentry again and is done.  An
\* increment of dget_not_dead() that waits for ->d_lock counts as well: it
\* is a reference once the count is unfrozen, and a count that wasn't
\* frozen at zero isn't marked dead
PutFrozen(c) == IF PUT_WAIT = "always" \/ (PUT_WAIT = "last" /\ c = FROZEN) THEN PutLock ELSE "next"

\* witnesses of a put that left a frozen count above zero and is done: who
\* froze the count, and whether a reference is left in it ("put_left_") or
\* only increments that wait ("put_pend_")
Freezer == IF dlock = NoTask THEN "none"
           ELSE IF pc[dlock] \in {"ku", "k3", "kd"} THEN "kill"
           ELSE IF pc[dlock] \in {"s4", "s5"} THEN "lru"
           ELSE IF pc[dlock] \in {"x4", "x5"} THEN "delete"
           ELSE IF pc[dlock] \in {"a3", "a4"} THEN "afs"
           ELSE "none"
PutLeft(t) == {(IF Others(t) \/ own[t].refs > 1 THEN "put_left_" ELSE "put_pend_") \o Freezer}

\* a dput() for a reference that nobody holds (xput, put2) comes when the
\* count has none in it: XPUT_AT says which count that is.  THEFT: it comes
\* whenever it likes, also for a count that has another task's reference,
\* which nothing can tell from a balanced one
ImbAt == THEFT \/ (IF XPUT_AT = "idle" THEN cnt = 0
                   ELSE IF XPUT_AT = "frozen" THEN cnt = FROZEN
                   ELSE IF XPUT_AT = "dead" THEN IsDead(cnt)
                   ELSE Refs(cnt) = 0)

\* ... and if the count is never like that it doesn't come at all
XputSkip(t) ==
    /\ pc[t] = "p"
    /\ own[t].refs = 0
    /\ ~ImbAt
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ UNCHANGED <<cnt, dlock, ilock, d, reg, own, bad, hist>>
    /\ MemStep(t)

\* fast_dput_slowpath() for a result that isn't zero: one outside the frozen
\* zone is an imbalanced dput(), which is tested first.  SLOW_ORDER =
\* "left": the test for a frozen count with something left in it comes
\* first, and it is true for everything but a count that is frozen at zero
PutSlow(seen) == IF SLOW_ORDER = "left" /\ PUT_WAIT = "last"
                 THEN (IF seen # FROZEN THEN "next" ELSE PutLock)
                 ELSE IF IsFrozen(seen) THEN PutFrozen(seen) ELSE "pw"
\* fast_dput() with the result of its decrement: above zero, done; zero,
\* the last reference, which goes to the lockless retain_dentry() (z:
\* where); or fast_dput_slowpath().  A decrement of a count that was frozen
\* at zero leaves MAX, which is above zero
PutNext(seen, z) == IF seen > 0 THEN "next" ELSE IF seen = 0 THEN z ELSE PutSlow(seen)

\* PUT_COND: the decrement as a cmpxchg loop that only takes a reference
\* that the count shows, which is a count above zero or frozen above zero.
\* The loop is one step: a cmpxchg that fails changes nothing and reads
\* again.  A dput() that is refused is imbalanced, or it comes behind one
\* that was and that took its reference.  "lock": it goes on to ->d_lock
\* (pg) and has done nothing so far
PutShown(c) == c > 0 \/ (IsFrozen(c) /\ c # FROZEN)
PutRefused == PUT_COND # "off" /\ ~PutShown(cnt)
PutDefer == PutRefused /\ PUT_COND = "lock"
PutRefWarn(imb) == IF PutRefused /\ ~PutDefer
                   THEN {"warn_put"} \cup (IF imb THEN {} ELSE {"warn_balanced"}) ELSE {}

\* PUT_ORDER = "rmb", the release decrement in front of the smp_rmb() of
\* retain_dentry(): the read of ->d_flags is ordered after the read half of
\* the decrement and not after its write half, and the release orders
\* nothing behind the decrement.  So the read can come first, as long as
\* nothing else writes the word in between (pk).  "none", no smp_rmb(): it
\* can come first whatever happens in between.  A look only matters for a
\* decrement that returns zero, so with "rmb" only a count of one is looked
\* at early
PutPeek(t) ==
    /\ pc[t] = "p"
    /\ own[t].refs > 0 \/ THEFT
    /\ PUT_ORDER # "full"
    /\ PUT_ORDER = "none" \/ cnt = 1
    /\ reg' = [reg EXCEPT ![t].fl = fm.lru, ![t].fr = fm.refd, ![t].fn = fm.del]
    /\ own' = [own EXCEPT ![t].rd = @ + G]
    /\ pc' = [pc EXCEPT ![t] = "pq"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, hist>>
    /\ MemStep(t)

\* the decrement after an early look: the look stands in for the read of
\* retain_dentry() if nothing was written to the count since
PutDecQ(t) ==
    LET imb == own[t].refs = 0
        c == IF PutRefused THEN cnt ELSE Wrap(cnt - 1)
        seen == IF FIX_PUT_FROZEN \/ ~IsFrozen(c) THEN c ELSE c - FROZEN
        stands == t \in pk \/ PUT_ORDER = "none"
        nxt == IF PutDefer THEN "pg" ELSE IF PutRefused THEN "next"
               ELSE PutNext(seen, IF stands THEN "ph" ELSE "pf")
    IN
    /\ pc[t] = "pq"
    /\ cnt' = c
    /\ own' = [own EXCEPT ![t].refs = IF imb \/ PutDefer THEN @ ELSE @ - 1,
                          ![t].owe = IF imb /\ ~PutRefused THEN 1 ELSE @,
                          ![t].val = IF PutDefer THEN @ ELSE @ /\ own[t].refs > 1,
                          ![t].rd = IF nxt = "next" THEN @ - G ELSE @]
    /\ reg' = [reg EXCEPT ![t].fl = @ /\ nxt = "ph", ![t].fr = @ /\ nxt = "ph", ![t].fn = @ /\ nxt = "ph"]
    /\ pc' = [pc EXCEPT ![t] = nxt]
    /\ bad' = bad \cup Touch(t) \cup (IF imb THEN {IF Refs(cnt) > 0 THEN "theft" ELSE "imb"} ELSE {})
                  \cup PutRefWarn(imb)
    /\ hist' = IF PutRefused THEN hist
               ELSE Hist((IF IsFrozen(c) THEN {"put_frozen"} ELSE {})
                         \cup (IF IsFrozen(c) /\ nxt = "next" THEN PutLeft(t) ELSE {})
                         \cup (IF nxt = "ph" THEN {"put_early"} ELSE {}))
    /\ UNCHANGED <<dlock, ilock, d>>
    /\ MemStep(t)

\* fast_dput(): preempt_disable(), atomic_long_dec_return_release(): frozen
\* (or below zero), more references left, or the last one.  A frozen count
\* is fast_dput_slowpath()'s: see PutFrozen.  The store
\* buffer of the task is empty here, it was emptied when the task dropped
\* ->d_lock.  With the release that is what the memory model gives the last
\* dput() of somebody else (../litmus/DREF-R2, and DREF-R2x without it)
PutDec(t) ==
    LET imb == own[t].refs = 0
        c == IF PutRefused THEN cnt ELSE Wrap(cnt - 1)
        seen == IF FIX_PUT_FROZEN \/ ~IsFrozen(c) THEN c ELSE c - FROZEN
        nxt == IF PutDefer THEN "pg" ELSE IF PutRefused THEN "next" ELSE PutNext(seen, "pf")
    IN
    /\ pc[t] = "p"
    /\ ~imb \/ ImbAt
    /\ cnt' = c
    /\ own' = [own EXCEPT ![t].refs = IF imb \/ PutDefer THEN @ ELSE @ - 1,
                          ![t].owe = IF imb /\ ~PutRefused THEN 1 ELSE @,
                          ![t].val = IF PutDefer THEN @ ELSE @ /\ own[t].refs > 1,
                          ![t].rd = IF nxt = "next" THEN @ ELSE @ + G]
    /\ pc' = [pc EXCEPT ![t] = nxt]
    /\ bad' = bad \cup Touch(t) \cup (IF imb THEN {IF Refs(cnt) > 0 THEN "theft" ELSE "imb"} ELSE {})
                  \cup PutRefWarn(imb)
    /\ hist' = IF PutRefused THEN hist
               ELSE Hist((IF IsFrozen(c) THEN {"put_frozen"} ELSE {})
                         \cup (IF IsFrozen(c) /\ nxt = "next" THEN PutLeft(t) ELSE {}))
    /\ UNCHANGED <<dlock, ilock, d, reg>>
    /\ MemStep(t)

\* PUT_COND = "lock", a dput() that was refused: rcu_read_lock(),
\* preempt_enable(), spin_lock(), rcu_read_unlock()
PutCondLock(t) ==
    /\ pc[t] = "pg"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ own' = [own EXCEPT ![t].rd = @ - G]
    /\ pc' = [pc EXCEPT ![t] = "po"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, hist>>
    /\ MemStep(t)

\* the count with the lock held.  Still zero, or dead: WARN_ON_ONCE(),
\* spin_unlock().  Else another task took a reference in the meantime and this
\* dput() takes it: the decrement, and on to the locked part of the put
\* ("theft" if the dput() was the imbalanced one)
PutCondLocked(t) ==
    LET imb == own[t].refs = 0
        gone == cnt <= 0
    IN
    /\ pc[t] = "po"
    /\ cnt' = IF gone THEN cnt ELSE cnt - 1
    /\ own' = [own EXCEPT ![t].refs = IF imb THEN @ ELSE @ - 1, ![t].val = @ /\ own[t].refs > 1]
    /\ dlock' = IF gone THEN NoTask ELSE dlock
    /\ pc' = [pc EXCEPT ![t] = IF gone THEN "next" ELSE "pi"]
    /\ bad' = bad \cup Touch(t)
                  \cup (IF gone THEN {"warn_put"} \cup (IF imb THEN {} ELSE {"warn_balanced"})
                        ELSE IF imb THEN {"theft"} ELSE {})
    /\ UNCHANGED <<ilock, d, reg, hist>>
    /\ MemStep(t)

\* fast_dput_slowpath(): for a count below zero that isn't frozen,
\* atomic_long_inc(), preempt_enable(), WARN_ON_ONCE(1).  If the task held a
\* reference its dput() was balanced and came behind another task's that
\* wasn't ("warn_balanced")
PutWarn(t) ==
    /\ pc[t] = "pw"
    /\ cnt' = Wrap(cnt + 1)
    /\ own' = [own EXCEPT ![t].rd = @ - G, ![t].owe = 0]
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup Touch(t) \cup {"warn_put"}
                  \cup (IF own[t].owe = 0 THEN {"warn_balanced"} ELSE {})
    /\ UNCHANGED <<dlock, ilock, d, reg, hist>>
    /\ MemStep(t)

\* retain_dentry(dentry, false): READ_ONCE(dentry->d_flags)
PutFlags(t) ==
    /\ pc[t] = "pf"
    /\ reg' = [reg EXCEPT ![t].fl = fm.lru, ![t].fr = fm.refd, ![t].fn = fm.del]
    /\ pc' = [pc EXCEPT ![t] = "ph"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, own, hist>>
    /\ MemStep(t)

\* retain_dentry(dentry, false): d_unhashed(), and what the flags said: on a
\* list and referenced means nothing to do, preempt_enable()
PutHashed(t) ==
    LET keep == d.hashed /\ ~reg[t].fn /\ (reg[t].fl \/ ~FIX_RETAIN_LRU) /\ reg[t].fr IN
    /\ pc[t] = "ph"
    /\ own' = [own EXCEPT ![t].rd = IF keep THEN @ - G ELSE @]
    /\ reg' = [reg EXCEPT ![t].fl = FALSE, ![t].fr = FALSE, ![t].fn = FALSE]
    /\ pc' = [pc EXCEPT ![t] = IF keep THEN "next" ELSE PutLock]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF keep THEN {"retain_lockless"} ELSE {})
    /\ UNCHANGED <<cnt, dlock, ilock, d>>
    /\ MemStep(t)

\* FIX_PUT_BRIDGE off: preempt_enable() without rcu_read_lock()
PutBridge(t) ==
    /\ pc[t] = "pb"
    /\ own' = [own EXCEPT ![t].rd = @ - G]
    /\ pc' = [pc EXCEPT ![t] = "pl"]
    /\ UNCHANGED <<cnt, dlock, ilock, d, reg, bad, hist>>
    /\ MemStep(t)

\* fast_dput_slowpath(): rcu_read_lock(), preempt_enable(), spin_lock(),
\* rcu_read_unlock()
PutLocked(t) ==
    /\ pc[t] = "pl"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ own' = [own EXCEPT ![t].rd = IF FIX_PUT_BRIDGE THEN @ - G ELSE @]
    /\ pc' = [pc EXCEPT ![t] = "pi"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, hist>>
    /\ MemStep(t)

\* !d_idle(dentry): somebody else has it or it is dead, spin_unlock()
PutIdle(t) ==
    LET idle == IF FIX_PUT_IDLE THEN Idle(cnt) ELSE Refs(cnt) = 0 IN
    /\ pc[t] = "pi"
    /\ dlock' = IF idle THEN dlock ELSE NoTask
    /\ pc' = [pc EXCEPT ![t] = IF idle THEN "pr" ELSE "next"]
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
    /\ hist' = Hist((IF keep /\ d.lru = "none" THEN {"retain_add"} ELSE {})
                    \cup (IF keep /\ d.lru = "none" /\ "pend_ref" \in hist THEN {"pend_add"} ELSE {}))
    /\ UNCHANGED <<cnt, ilock, reg, own>>
    /\ MemStep(t)

(* ---- dentry_kill() ------------------------------------------------------ *)
(* entered at "k1" with ->d_lock held                                        *)

\* lock_for_kill(): d_set_need_lock_if_idle(), and for an idle dentry
\* spin_trylock(&inode->i_lock)
Kill1(t) ==
    LET frz == KILL = "freeze"
        idle == cnt = 0
        try == idle /\ d.pos /\ ilock = NoTask
        nxt == IF idle THEN (IF ~d.pos \/ try THEN "kd" ELSE "k3")
               ELSE IF ~frz \/ cnt > 0 \/ ~FIX_FREEZE_DEAD THEN "ku"
               ELSE "next"
    IN
    /\ pc[t] = "k1"
    /\ cnt' = IF frz THEN Or(cnt) ELSE cnt
    /\ ilock' = IF try THEN t ELSE ilock
    /\ dlock' = IF nxt = "next" THEN NoTask ELSE dlock
    /\ reg' = [reg EXCEPT ![t].il = try, ![t].x = cnt]
    /\ pc' = [pc EXCEPT ![t] = nxt]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist((IF nxt = "k3" THEN {"dance"} ELSE {})
                    \cup (IF idle THEN {} ELSE {"kill_refused"}))
    /\ UNCHANGED <<d, own>>
    /\ MemStep(t)

\* busy: d_clear_need_lock(), the unlocks
KillBusy(t) ==
    /\ pc[t] = "ku"
    /\ cnt' = IF KILL = "freeze" THEN Unfreeze("kill_busy", t) ELSE cnt
    /\ ilock' = IF reg[t].il THEN NoTask ELSE ilock
    /\ dlock' = NoTask
    /\ reg' = [reg EXCEPT ![t].il = FALSE, ![t].x = 0]
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup Touch(t) \cup (IF KILL = "freeze" THEN UnfWarn("kill_busy") ELSE {})
    /\ UNCHANGED <<d, own, hist>>
    /\ MemStep(t)

\* the trylock failed: d_clear_need_lock(), rcu_read_lock(), spin_unlock()
Kill3(t) ==
    /\ pc[t] = "k3"
    /\ cnt' = IF KILL = "freeze" THEN Unfreeze("kill_dance", t) ELSE cnt
    /\ dlock' = NoTask
    /\ own' = [own EXCEPT ![t].rd = @ + KB]
    /\ pc' = [pc EXCEPT ![t] = "k4"]
    /\ bad' = bad \cup Touch(t) \cup (IF KILL = "freeze" THEN UnfWarn("kill_dance") ELSE {})
    /\ UNCHANGED <<ilock, d, reg, hist>>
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
\* and d_set_need_lock_if_idle() again
Kill6(t) ==
    LET frz == KILL = "freeze" /\ FIX_KILL_RECHECK
        idle == IF FIX_KILL_RECHECK /\ KILL # "cas" THEN cnt = 0 ELSE TRUE
        nxt == IF idle THEN "kd"
               ELSE IF ~frz \/ cnt > 0 \/ ~FIX_FREEZE_DEAD THEN "ku"
               ELSE "next"
        keepi == d.pos /\ nxt # "next"
    IN
    /\ pc[t] = "k6"
    /\ cnt' = IF frz THEN Or(cnt) ELSE cnt
    /\ ilock' = IF keepi THEN ilock ELSE NoTask
    /\ dlock' = IF nxt = "next" THEN NoTask ELSE dlock
    /\ own' = [own EXCEPT ![t].rd = @ - KB]
    /\ reg' = [reg EXCEPT ![t].il = keepi, ![t].x = cnt]
    /\ pc' = [pc EXCEPT ![t] = nxt]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF idle THEN {} ELSE {"recheck_busy"})
    /\ UNCHANGED <<d>>
    /\ MemStep(t)

\* d_mark_dead(): the store of D_COUNT_DEAD; with KILL = "cas" the cmpxchg
\* that may fail
KillDead(t) ==
    LET ok == KILL # "cas" \/ cnt = 0 IN
    /\ pc[t] = "kd"
    /\ cnt' = IF ok THEN DEAD ELSE cnt
    /\ ilock' = IF ~ok /\ reg[t].il THEN NoTask ELSE ilock
    /\ dlock' = IF ok THEN dlock ELSE NoTask
    /\ reg' = [reg EXCEPT ![t].il = @ /\ ok, ![t].x = 0]
    /\ pc' = [pc EXCEPT ![t] = IF ok THEN "kx" ELSE "next"]
    /\ bad' = bad \cup Touch(t)
                  \cup (IF ok /\ Held THEN {"kill_busy"} ELSE {})
                  \cup (IF ok /\ IsDead(cnt) THEN {"kill_twice"} ELSE {})
    /\ hist' = Hist(IF ~ok THEN {}
                    ELSE {"kill"} \cup (IF IsFrozen(cnt) /\ cnt # FROZEN THEN {"kill_pending"} ELSE {})
                                  \cup (IF "pend_ref" \in hist THEN {"pend_kill"} ELSE {}))
    /\ d' = [d EXCEPT !.dead = @ \/ ok]
    /\ UNCHANGED <<own>>
    /\ MemStep(t)

\* ->d_prune(), d_lru_del(), __d_drop(), dentry_unlink_inode() and the
\* unlocks
KillDetach(t) ==
    /\ pc[t] = "kx"
    /\ d' = [d EXCEPT !.stash = FALSE, !.lru = IF @ = "lru" THEN "none" ELSE @,
                      !.hashed = FALSE, !.pos = FALSE,
                      !.seq = IF d.hashed \/ d.pos THEN @ + 1 ELSE @]
    /\ cnt' = IF d.pos /\ ~FIX_UNLINK_DEAD THEN AndNot(cnt) ELSE cnt
    /\ dlock' = NoTask
    /\ ilock' = IF reg[t].il THEN NoTask ELSE ilock
    /\ reg' = [reg EXCEPT ![t].il = FALSE]
    /\ pc' = [pc EXCEPT ![t] = IF d.fuse THEN "kr" ELSE "ky"]
    /\ bad' = bad \cup Touch(t) \cup (IF d.pos /\ ~reg[t].il THEN {"kill_no_ilock"} ELSE {})
    /\ UNCHANGED <<own, hist>>
    /\ MemStep(t)

\* ->d_release() of a fuse dentry: fuse_dentry_release() looks at its node
\* without the lock of the tree
KillRelease(t) ==
    /\ pc[t] = "kr"
    /\ pc' = [pc EXCEPT ![t] = IF d.tree THEN "kb" ELSE "ky"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* fuse_dentry_tree_del_node(): spin_lock(&bucket->lock), the node out of
\* the tree if it is still in it, spin_unlock()
KillBucket(t) ==
    /\ pc[t] = "kb"
    /\ d.blk = NoTask
    /\ d' = [d EXCEPT !.tree = FALSE]
    /\ pc' = [pc EXCEPT ![t] = "ky"]
    /\ UNCHANGED <<cnt, dlock, ilock, reg, own, bad, hist>>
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
                   [] op = "afsmv" -> (IF has /\ d.pos THEN "am1" ELSE "next")
                   [] op = "nfsul" -> (IF has /\ d.pos THEN "nf1" ELSE "next")
                   [] op = "nfsmv" -> (IF has /\ d.pos THEN "nf1" ELSE "next")
                   [] op = "ovl" -> "l1"
                   [] op = "cifs" -> (IF ~(has /\ d.pos) THEN "next"
                                      ELSE IF CIFS_ORDER = "store" THEN "cf1" ELSE "cf2")
                   [] op = "fuse" -> "f1"
                   [] op = "reval" -> "w1"
                   [] op = "lreval" -> "l1"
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
    /\ pc' = [pc EXCEPT ![t] = IF own[t].kind = "reval" /\ same THEN "rv2" ELSE "p"]
    /\ bad' = bad \cup Touch(t) \cup Blind(t, same)
    /\ hist' = Hist((IF same THEN {"walk_ok"} ELSE {"walk_retry"})
                    \cup (IF own[t].kind = "reval" /\ same /\ d.priv THEN {"reval_blocked"} ELSE {}))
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

\* d_unhashed()? dget_dlock(), spin_unlock(), rcu_read_unlock()
Lookup3(t) ==
    LET ok == d.hashed \/ ~FIX_LOOKUP_HASHED IN
    /\ pc[t] = "l3"
    /\ cnt' = IF ok THEN Wrap(cnt + 1) ELSE cnt
    /\ own' = [own EXCEPT ![t].refs = IF ok THEN @ + 1 ELSE @, ![t].val = ok /\ d.pos,
                          ![t].rd = @ - 1]
    /\ dlock' = NoTask
    /\ pc' = [pc EXCEPT ![t] = IF ~ok THEN "next"
                               ELSE IF own[t].kind = "ovl" THEN "ov1"
                               ELSE IF own[t].kind = "lreval" THEN "rv2"
                               ELSE "p"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF ok /\ own[t].kind = "lreval" /\ d.priv THEN {"reval_blocked"} ELSE {})
    /\ UNCHANGED <<ilock, d, reg>>
    /\ MemStep(t)

\* ---- a holder ----

\* dget(): atomic_long_inc()
Dget(t) ==
    /\ pc[t] = "dg"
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

\* d_lock_users(): spin_lock(&dentry->d_lock)
Del2(t) ==
    /\ pc[t] = "x2"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "x3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* d_lock_users(): d_set_need_lock()
Del3(t) ==
    /\ pc[t] = "x3"
    /\ cnt' = IF FIX_DELETE_FREEZE THEN Or(cnt) ELSE cnt
    /\ reg' = [reg EXCEPT ![t].x = cnt]
    /\ pc' = [pc EXCEPT ![t] = "x4"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<dlock, ilock, d, own, hist>>
    /\ MemStep(t)

\* the only user: __dentry_unlink_inode() turns it negative; else __d_drop(),
\* with the count frozen as well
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

\* d_unlock_users(): d_clear_need_lock() and spin_unlock(), one call for
\* the only user and one for a busy dentry; spin_unlock(&inode->i_lock).
\* The count isn't dead here: whoever calls d_delete() holds a reference
Del5(t) ==
    LET place == IF reg[t].x = 1 THEN "delete" ELSE "delete_busy" IN
    /\ pc[t] = "x5"
    /\ cnt' = IF FIX_DELETE_FREEZE THEN UnlockFrozen(place, t) ELSE cnt
    /\ dlock' = NoTask
    /\ ilock' = NoTask
    /\ reg' = [reg EXCEPT ![t].x = 0]
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup Touch(t) \cup (IF FIX_DELETE_FREEZE THEN UnlockWarn(place) ELSE {})
    /\ UNCHANGED <<d, own, hist>>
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

\* d_lock_users(): spin_lock(&dentry->d_lock)
Afs1(t) ==
    /\ pc[t] = "a1"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "a2"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* d_lock_users(): d_set_need_lock()
Afs2(t) ==
    /\ pc[t] = "a2"
    /\ cnt' = IF FIX_AFS_FREEZE THEN Or(cnt) ELSE cnt
    /\ reg' = [reg EXCEPT ![t].x = cnt]
    /\ pc' = [pc EXCEPT ![t] = "a3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<dlock, ilock, d, own, hist>>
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

\* d_unlock_users(): d_clear_need_lock() and spin_unlock(), one call for a
\* busy dentry and one for the only user
Afs4(t) ==
    LET place == IF reg[t].x \in {0, 1} THEN "afs" ELSE "afs_busy" IN
    /\ pc[t] = "a4"
    /\ cnt' = IF FIX_AFS_FREEZE THEN UnlockFrozen(place, t) ELSE cnt
    /\ dlock' = NoTask
    /\ reg' = [reg EXCEPT ![t].x = 0]
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup Touch(t) \cup (IF FIX_AFS_FREEZE THEN UnlockWarn(place) ELSE {})
    /\ UNCHANGED <<ilock, d, own, hist>>
    /\ MemStep(t)

\* ---- afs_rename(), for its target ----

\* how many references the caller of afs_rename() or nfs_rename() holds on
\* the target, or the caller of nfs_unlink(): what the count is compared to
Mine(t) == IF own[t].kind \in {"afsmv", "nfsmv"} THEN 2 ELSE 1

\* d_lock_users(): spin_lock(&new_dentry->d_lock)
Amv1(t) ==
    /\ pc[t] = "am1"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "am2"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* d_lock_users(): d_set_need_lock()
Amv2(t) ==
    /\ pc[t] = "am2"
    /\ cnt' = IF FIX_AFSMV_FREEZE THEN Or(cnt) ELSE cnt
    /\ reg' = [reg EXCEPT ![t].x = cnt]
    /\ pc' = [pc EXCEPT ![t] = "am3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<dlock, ilock, d, own, hist>>
    /\ MemStep(t)

\* __d_drop(), whatever the count was.  More than the two references of the
\* rename: the silly rename, later; else the rename goes on as the only user
Amv3(t) ==
    LET sole == reg[t].x <= Mine(t) IN
    /\ pc[t] = "am3"
    /\ d' = [d EXCEPT !.hashed = FALSE, !.seq = IF d.hashed THEN @ + 1 ELSE @,
                      !.sseq = IF sole /\ d.hashed THEN d.seq + 1 ELSE @]
    /\ pc' = [pc EXCEPT ![t] = "am4"]
    /\ bad' = bad \cup Touch(t) \cup (IF sole /\ Others(t) THEN {"sole"} ELSE {})
    /\ hist' = Hist(IF sole THEN {"afsmv_sole"} ELSE {"afsmv_busy"})
    /\ UNCHANGED <<cnt, dlock, ilock, reg, own>>
    /\ MemStep(t)

\* d_unlock_users()
Amv4(t) ==
    /\ pc[t] = "am4"
    /\ cnt' = IF FIX_AFSMV_FREEZE THEN UnlockFrozen("afsmv", t) ELSE cnt
    /\ dlock' = NoTask
    /\ reg' = [reg EXCEPT ![t].x = 0]
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup Touch(t) \cup (IF FIX_AFSMV_FREEZE THEN UnlockWarn("afsmv") ELSE {})
    /\ UNCHANGED <<ilock, d, own, hist>>
    /\ MemStep(t)

\* ---- nfs_unlink(), and nfs_rename() for its target ----

\* d_lock_users(): spin_lock(&dentry->d_lock)
Nfs1(t) ==
    /\ pc[t] = "nf1"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "nf2"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* d_lock_users(): d_set_need_lock()
Nfs2(t) ==
    /\ pc[t] = "nf2"
    /\ cnt' = IF FIX_NFS_FREEZE THEN Or(cnt) ELSE cnt
    /\ reg' = [reg EXCEPT ![t].x = cnt]
    /\ pc' = [pc EXCEPT ![t] = "nf3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<dlock, ilock, d, own, hist>>
    /\ MemStep(t)

\* more references than the caller's own: the silly rename; else
\* block_revalidate(): DCACHE_NFSFS_BLOCKED, and the remove or the rename
\* goes to the server as the only user
Nfs3(t) ==
    LET sole == reg[t].x <= Mine(t) IN
    /\ pc[t] = "nf3"
    /\ d' = IF sole THEN [d EXCEPT !.priv = TRUE, !.ulk = TRUE] ELSE d
    /\ pc' = [pc EXCEPT ![t] = "nf4"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF sole THEN {"nfs_sole"} ELSE {"nfs_busy"})
    /\ UNCHANGED <<cnt, dlock, ilock, reg, own>>
    /\ MemStep(t)

\* d_unlock_users(), one call for a busy dentry and one behind the block
Nfs4(t) ==
    LET sole == reg[t].x <= Mine(t)
        place == IF sole THEN "nfs" ELSE "nfs_busy"
    IN
    /\ pc[t] = "nf4"
    /\ cnt' = IF FIX_NFS_FREEZE THEN UnlockFrozen(place, t) ELSE cnt
    /\ dlock' = NoTask
    /\ reg' = [reg EXCEPT ![t].x = 0]
    /\ pc' = [pc EXCEPT ![t] = IF sole THEN "nf5" ELSE "next"]
    /\ bad' = bad \cup Touch(t) \cup (IF FIX_NFS_FREEZE THEN UnlockWarn(place) ELSE {})
    /\ UNCHANGED <<ilock, d, own, hist>>
    /\ MemStep(t)

\* the server is done: unblock_revalidate(): spin_lock(),
\* store_release_wake_up(), spin_unlock()
Nfs5(t) ==
    /\ pc[t] = "nf5"
    /\ dlock = NoTask
    /\ d' = [d EXCEPT !.priv = FALSE, !.ulk = FALSE]
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, reg, own, hist>>
    /\ MemStep(t)

\* ---- ovl_lookup_positive_unlocked() ----
\* entered at "ov1" with the reference of lookup_one_unlocked()

\* d_flags_negative() and d_count(ret) == 1: a look without the lock
Ovl1(t) ==
    LET go == ~d.pos /\ Refs(cnt) = 1 IN
    /\ pc[t] = "ov1"
    /\ pc' = [pc EXCEPT ![t] = IF go THEN "ov2" ELSE "p"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* d_lock_users(): spin_lock(&ret->d_lock)
Ovl2(t) ==
    /\ pc[t] = "ov2"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "ov3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* d_lock_users(): d_set_need_lock()
Ovl3(t) ==
    /\ pc[t] = "ov3"
    /\ cnt' = IF FIX_OVL_FREEZE THEN Or(cnt) ELSE cnt
    /\ reg' = [reg EXCEPT ![t].x = cnt]
    /\ pc' = [pc EXCEPT ![t] = "ov4"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<dlock, ilock, d, own, hist>>
    /\ MemStep(t)

\* the only user of a dentry that is still negative: __d_drop()
Ovl4(t) ==
    LET sole == reg[t].x = 1 /\ ~d.pos IN
    /\ pc[t] = "ov4"
    /\ d' = IF sole THEN [d EXCEPT !.hashed = FALSE, !.seq = IF d.hashed THEN @ + 1 ELSE @,
                                   !.sseq = IF d.hashed THEN d.seq + 1 ELSE @]
            ELSE d
    /\ pc' = [pc EXCEPT ![t] = "ov5"]
    /\ bad' = bad \cup Touch(t) \cup (IF sole /\ Others(t) THEN {"sole"} ELSE {})
    /\ hist' = Hist(IF sole THEN {"ovl_drop"} ELSE {"ovl_busy"})
    /\ UNCHANGED <<cnt, dlock, ilock, reg, own>>
    /\ MemStep(t)

\* d_unlock_users(); the dput() comes next
Ovl5(t) ==
    /\ pc[t] = "ov5"
    /\ cnt' = IF FIX_OVL_FREEZE THEN UnlockFrozen("ovl", t) ELSE cnt
    /\ dlock' = NoTask
    /\ reg' = [reg EXCEPT ![t].x = 0]
    /\ pc' = [pc EXCEPT ![t] = "p"]
    /\ bad' = bad \cup Touch(t) \cup (IF FIX_OVL_FREEZE THEN UnlockWarn("ovl") ELSE {})
    /\ UNCHANGED <<ilock, d, own, hist>>
    /\ MemStep(t)

\* ---- __cifs_unlink() ----

\* spin_lock(), DCACHE_PRIVATE, spin_unlock(): from here on no open gets
\* through cifs_d_revalidate()
Cifs1(t) ==
    /\ pc[t] = "cf1"
    /\ dlock = NoTask
    /\ d' = [d EXCEPT !.priv = TRUE]
    /\ pc' = [pc EXCEPT ![t] = "cf2"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, reg, own, hist>>
    /\ MemStep(t)

\* d_lock_users(): spin_lock(&dentry->d_lock)
Cifs2(t) ==
    /\ pc[t] = "cf2"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "cf3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* d_lock_users(): d_set_need_lock().  More than one reference: the silly
\* rename; else the unlink goes to the server as the only user
Cifs3(t) ==
    LET sole == cnt <= 1 IN
    /\ pc[t] = "cf3"
    /\ cnt' = IF FIX_CIFS_FREEZE THEN Or(cnt) ELSE cnt
    /\ d' = [d EXCEPT !.ulk = sole]
    /\ reg' = [reg EXCEPT ![t].x = cnt]
    /\ pc' = [pc EXCEPT ![t] = "cf4"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF sole THEN {"cifs_sole"} ELSE {"cifs_busy"})
    /\ UNCHANGED <<dlock, ilock, own>>
    /\ MemStep(t)

\* d_unlock_users()
Cifs4(t) ==
    /\ pc[t] = "cf4"
    /\ cnt' = IF FIX_CIFS_FREEZE THEN UnlockFrozen("cifs", t) ELSE cnt
    /\ dlock' = NoTask
    /\ reg' = [reg EXCEPT ![t].x = 0]
    /\ pc' = [pc EXCEPT ![t] = IF CIFS_ORDER = "store" THEN "cf6" ELSE "cf5"]
    /\ bad' = bad \cup Touch(t) \cup (IF FIX_CIFS_FREEZE THEN UnlockWarn("cifs") ELSE {})
    /\ UNCHANGED <<ilock, d, own, hist>>
    /\ MemStep(t)

\* CIFS_ORDER = "look": the flag is only set now
Cifs5(t) ==
    /\ pc[t] = "cf5"
    /\ dlock = NoTask
    /\ d' = [d EXCEPT !.priv = TRUE]
    /\ pc' = [pc EXCEPT ![t] = "cf6"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, reg, own, hist>>
    /\ MemStep(t)

\* the server is done: store_release_wake_up()
Cifs6(t) ==
    /\ pc[t] = "cf6"
    /\ d' = [d EXCEPT !.priv = FALSE, !.ulk = FALSE]
    /\ pc' = [pc EXCEPT ![t] = "next"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, reg, own, hist>>
    /\ MemStep(t)

\* ---- fuse_dentry_tree_work() ----
\* by a task that holds no reference.  reg.p: the dentry went to its list

\* spin_lock(&dentry_hash[i].lock)
Fuse1(t) ==
    /\ pc[t] = "f1"
    /\ d.blk = NoTask
    /\ d' = [d EXCEPT !.blk = t]
    /\ own' = [own EXCEPT ![t].rd = @ + 1]
    /\ pc' = [pc EXCEPT ![t] = "f2"]
    /\ UNCHANGED <<cnt, dlock, ilock, reg, bad, hist>>
    /\ MemStep(t)

\* rb_first(): the node of the dentry, unless ->d_release() has taken it
\* out; rb_erase(), RB_CLEAR_NODE().  No node: spin_unlock()
Fuse2(t) ==
    /\ pc[t] = "f2"
    /\ d' = IF d.tree THEN [d EXCEPT !.tree = FALSE] ELSE [d EXCEPT !.blk = NoTask]
    /\ own' = [own EXCEPT ![t].rd = IF d.tree THEN @ ELSE @ - 1]
    /\ pc' = [pc EXCEPT ![t] = IF d.tree THEN "f3" ELSE "next"]
    /\ UNCHANGED <<cnt, dlock, ilock, reg, bad, hist>>
    /\ MemStep(t)

\* d_lock_users(fd->dentry): spin_lock()
Fuse3(t) ==
    /\ pc[t] = "f3"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ pc' = [pc EXCEPT ![t] = "f4"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* d_lock_users(): d_set_need_lock(), which changes nothing if the dentry is
\* dead
Fuse4(t) ==
    /\ pc[t] = "f4"
    /\ cnt' = IF FIX_FUSE_FREEZE THEN Or(cnt) ELSE cnt
    /\ pc' = [pc EXCEPT ![t] = "f5"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF IsDead(cnt) THEN {"fuse_dead"} ELSE {})
    /\ UNCHANGED <<dlock, ilock, d, reg, own>>
    /\ MemStep(t)

\* DCACHE_OP_DELETE, then __move_to_shrink_list(): d_idle() and on no
\* shrink list.  FUSE_ORDER = "look": the other way around
FuseMove == Idle(cnt) /\ d.lru # "shrink"
Fuse5(t) ==
    LET flag == FUSE_ORDER = "store"
        move == ~flag /\ FuseMove
    IN
    /\ pc[t] = "f5"
    /\ d' = IF flag THEN [d EXCEPT !.nocache = TRUE]
            ELSE IF move THEN [d EXCEPT !.lru = "shrink", !.shr = t]
            ELSE d
    /\ reg' = [reg EXCEPT ![t].p = move]
    /\ pc' = [pc EXCEPT ![t] = "f6"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF flag THEN {} ELSE IF move THEN {"fuse_move"} ELSE {"fuse_busy"})
    /\ UNCHANGED <<cnt, dlock, ilock, own>>
    /\ MemStep(t)

Fuse6(t) ==
    LET flag == FUSE_ORDER # "store"
        move == ~flag /\ FuseMove
    IN
    /\ pc[t] = "f6"
    /\ d' = IF flag THEN [d EXCEPT !.nocache = TRUE]
            ELSE IF move THEN [d EXCEPT !.lru = "shrink", !.shr = t]
            ELSE d
    /\ reg' = [reg EXCEPT ![t].p = @ \/ move]
    /\ pc' = [pc EXCEPT ![t] = "f7"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF flag THEN {} ELSE IF move THEN {"fuse_move"} ELSE {"fuse_busy"})
    /\ UNCHANGED <<cnt, dlock, ilock, own>>
    /\ MemStep(t)

\* d_unlock_users()
Fuse7(t) ==
    /\ pc[t] = "f7"
    /\ cnt' = IF FIX_FUSE_FREEZE THEN UnlockFrozen("fuse", t) ELSE cnt
    /\ dlock' = NoTask
    /\ pc' = [pc EXCEPT ![t] = "f8"]
    /\ bad' = bad \cup Touch(t) \cup (IF FIX_FUSE_FREEZE THEN UnlockWarn("fuse") ELSE {})
    /\ UNCHANGED <<ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* spin_unlock(&dentry_hash[i].lock), and shrink_dentry_list() for what went
\* to the list
Fuse8(t) ==
    /\ pc[t] = "f8"
    /\ d' = [d EXCEPT !.blk = NoTask]
    /\ own' = [own EXCEPT ![t].rd = @ - 1]
    /\ reg' = [reg EXCEPT ![t].p = FALSE]
    /\ pc' = [pc EXCEPT ![t] = IF reg[t].p THEN "sl" ELSE "next"]
    /\ UNCHANGED <<cnt, dlock, ilock, bad, hist>>
    /\ MemStep(t)

\* ---- a lookup that revalidates: cifs_d_revalidate(), __nfs_lookup_revalidate() ----
\* entered at "rv2" with a reference, by the RCU walk that left RCU mode
\* (reval) and by __d_lookup() (lreval)

\* wait_var_event(): DCACHE_PRIVATE is clear, and the dentry is used
RevalWait(t) ==
    /\ pc[t] = "rv2"
    /\ ~d.priv
    /\ reg' = [reg EXCEPT ![t].rv = TRUE]
    /\ pc' = [pc EXCEPT ![t] = "rv3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, own, hist>>
    /\ MemStep(t)

\* ... until here; the dput() comes next
RevalUse(t) ==
    /\ pc[t] = "rv3"
    /\ reg' = [reg EXCEPT ![t].rv = FALSE]
    /\ pc' = [pc EXCEPT ![t] = "p"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, own, hist>>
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

\* if (d_count(dentry)); FIX_LRU_FREEZE off: what it saw is all it goes by
Lru2(t) ==
    LET busy == Refs(cnt) # 0
        nxt == IF ~busy THEN "s6" ELSE IF FIX_LRU_FREEZE THEN "s3" ELSE "s4"
    IN
    /\ pc[t] = "s2"
    /\ reg' = [reg EXCEPT ![t].x = IF nxt = "s4" THEN cnt ELSE @]
    /\ pc' = [pc EXCEPT ![t] = nxt]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, dlock, ilock, d, own, hist>>
    /\ MemStep(t)

\* if (d_set_need_lock(dentry))
Lru3(t) ==
    /\ pc[t] = "s3"
    /\ cnt' = Or(cnt)
    /\ reg' = [reg EXCEPT ![t].x = cnt]
    /\ pc' = [pc EXCEPT ![t] = "s4"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<dlock, ilock, d, own, hist>>
    /\ MemStep(t)

\* a count that isn't zero: d_lru_isolate()
Lru4(t) ==
    /\ pc[t] = "s4"
    /\ d' = IF reg[t].x # 0 THEN [d EXCEPT !.lru = "none"] ELSE d
    /\ pc' = [pc EXCEPT ![t] = "s5"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF reg[t].x # 0 THEN {"lru_isolate"} ELSE {"lru_went_idle"})
    /\ UNCHANGED <<cnt, dlock, ilock, reg, own>>
    /\ MemStep(t)

\* d_clear_need_lock(); for a count that isn't zero spin_unlock(), LRU_REMOVED
Lru5(t) ==
    LET busy == reg[t].x # 0 IN
    /\ pc[t] = "s5"
    /\ cnt' = IF FIX_LRU_FREEZE THEN Unfreeze("lru", t) ELSE cnt
    /\ dlock' = IF busy THEN NoTask ELSE dlock
    /\ reg' = [reg EXCEPT ![t].x = 0]
    /\ pc' = [pc EXCEPT ![t] = IF busy THEN "next" ELSE "s6"]
    /\ bad' = bad \cup Touch(t) \cup (IF FIX_LRU_FREEZE THEN UnfWarn("lru") ELSE {})
    /\ UNCHANGED <<ilock, d, own, hist>>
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

\* select_collect(): !d_count(); busy: spin_unlock()
Col2(t) ==
    LET found == Refs(cnt) = 0 IN
    /\ pc[t] = "c2"
    /\ dlock' = IF found THEN dlock ELSE NoTask
    /\ pc' = [pc EXCEPT ![t] = IF found THEN "cm" ELSE "next"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* __move_to_shrink_list(): d_idle(), a second look at a count that ->d_lock
\* doesn't keep still, and not on a shrink list yet; spin_unlock()
ColMove(t) ==
    LET move == Idle(cnt) /\ d.lru # "shrink" IN
    /\ pc[t] = "cm"
    /\ d' = IF move THEN [d EXCEPT !.lru = "shrink", !.shr = t] ELSE d
    /\ dlock' = NoTask
    /\ pc' = [pc EXCEPT ![t] = IF move THEN "sl" ELSE "c3"]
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

\* select_collect2(): !d_count(); busy: spin_unlock()
Col4(t) ==
    LET found == Refs(cnt) = 0 IN
    /\ pc[t] = "c4"
    /\ dlock' = IF found THEN dlock ELSE NoTask
    /\ pc' = [pc EXCEPT ![t] = IF found THEN "cn" ELSE "next"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* __move_to_shrink_list() with its own look; what it doesn't move is the
\* victim: rcu_read_lock(); spin_unlock()
ColVictim(t) ==
    LET move == Idle(cnt) /\ d.lru # "shrink" IN
    /\ pc[t] = "cn"
    /\ d' = IF move THEN [d EXCEPT !.lru = "shrink", !.shr = t] ELSE d
    /\ dlock' = NoTask
    /\ own' = [own EXCEPT ![t].rd = IF move THEN @ ELSE @ + VB]
    /\ pc' = [pc EXCEPT ![t] = IF move THEN "sl" ELSE "c5"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF move THEN {} ELSE {"collect_victim"})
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

\* d_dead(v): d_add_waiter(), spin_unlock(); else shrink_kill(v)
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
    LET first == IF ~d.norcu \/ NORCU_ALIAS = "plain" THEN "g"
                 ELSE IF NORCU_ALIAS = "dlock" THEN "n1" ELSE "gn"
    IN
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
    LET move == ~d.norcu /\ Idle(cnt) /\ d.lru # "shrink" IN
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
\* dentry_unlist(), d_del_child(): atomic_long_dec()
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

\* !d_idle(parent): spin_unlock(); else finish_dput(): retain_dentry()
Lput3(t) ==
    /\ pc[t] = "u3"
    /\ dlock' = IF Idle(cnt) THEN dlock ELSE NoTask
    /\ pc' = [pc EXCEPT ![t] = IF Idle(cnt) THEN "pr" ELSE "next"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, d, reg, own, hist>>
    /\ MemStep(t)

\* ---- d_make_discardable() ----

\* spin_lock().  The flag it clears, DCACHE_PERSISTENT, is none that the
\* lockless retain_dentry() looks at and isn't modelled.  FIX_DISCARD_CLEAN
\* off: it also takes the dentry off the LRU, a store to ->d_flags that the
\* lockless retain_dentry() does read.  DISCARD = "before": and it looks at
\* the count
Discard1(t) ==
    /\ pc[t] = "v1"
    /\ dlock = NoTask
    /\ dlock' = t
    /\ d' = IF FIX_DISCARD_CLEAN \/ d.lru # "lru" THEN d ELSE [d EXCEPT !.lru = "none"]
    /\ reg' = [reg EXCEPT ![t].x = IF DISCARD = "before" THEN cnt ELSE @]
    /\ pc' = [pc EXCEPT ![t] = "v2"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<cnt, ilock, own, hist>>
    /\ MemStep(t)

\* the decrement: atomic_long_dec_return_release(), or with "full"
\* atomic_long_dec_return(): both empty the store buffer (Flushing).
\* "relaxed": atomic_long_dec_return_relaxed(), which doesn't.  "look" and
\* "before": atomic_long_dec().  "always": atomic_long_dec(), and
\* finish_dput() comes next whatever is left: lock_for_kill() freezes and
\* finds out
Discard2(t) ==
    LET c == Wrap(cnt - 1) IN
    /\ pc[t] = "v2"
    /\ cnt' = c
    /\ own' = [own EXCEPT ![t].refs = @ - 1, ![t].val = @ /\ own[t].refs > 1]
    /\ reg' = [reg EXCEPT ![t].x = IF DISCARD \in {"release", "relaxed", "full"} THEN c
                                   ELSE IF DISCARD = "before" THEN @ ELSE 0]
    /\ pc' = [pc EXCEPT ![t] = IF DISCARD = "always" THEN "k1" ELSE "v3"]
    /\ bad' = bad \cup Touch(t)
    /\ UNCHANGED <<dlock, ilock, d, hist>>
    /\ MemStep(t)

\* what the decrement left isn't zero: somebody else holds a reference and
\* their last dput() takes care of the dentry, spin_unlock().  Else
\* finish_dput().  "look": what a look at the count says now.  "before":
\* the look in front of the decrement saw more than one reference
Discard3(t) ==
    LET busy == IF DISCARD = "look" THEN cnt # 0
                ELSE IF DISCARD = "before" THEN reg[t].x > 1
                ELSE reg[t].x # 0
    IN
    /\ pc[t] = "v3"
    /\ dlock' = IF busy THEN NoTask ELSE dlock
    /\ reg' = [reg EXCEPT ![t].x = 0]
    /\ pc' = [pc EXCEPT ![t] = IF busy THEN "next" ELSE "k1"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist(IF busy THEN {"discard_busy"} ELSE {"discard_last"})
    /\ UNCHANGED <<cnt, ilock, d, own>>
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

\* dget(): atomic_long_inc(), of a count that may be zero or frozen; the
\* unlock is Alias3
IAlias2(t) ==
    /\ pc[t] = "e2"
    /\ cnt' = Wrap(cnt + 1)
    /\ own' = [own EXCEPT ![t].refs = @ + 1]
    /\ pc' = [pc EXCEPT ![t] = "i3"]
    /\ bad' = bad \cup Touch(t)
    /\ hist' = Hist((IF Refs(cnt) = 0 THEN {"ialias_idle"} ELSE {})
                    \cup (IF IsFrozen(cnt) THEN {"ialias_frozen"} ELSE {}))
    /\ UNCHANGED <<dlock, ilock, d, reg>>
    /\ MemStep(t)

(* ---- the specification -------------------------------------------------- *)

Step(t) ==
    \/ Dispatch(t)
    \/ Get(t) \/ GetSlow(t) \/ GetLock(t) \/ GetLocked(t) \/ GetOut(t)
    \/ GetNorcu(t) \/ NorcuLock(t) \/ NorcuLook(t) \/ NorcuInc(t)
    \/ GetPeek(t) \/ GetPeekS(t) \/ PutPeek(t) \/ PutDecQ(t)
    \/ XputSkip(t) \/ PutCondLock(t) \/ PutCondLocked(t)
    \/ PutDec(t) \/ PutWarn(t) \/ PutFlags(t) \/ PutHashed(t) \/ PutBridge(t) \/ PutLocked(t)
    \/ PutIdle(t) \/ Retain(t)
    \/ Kill1(t) \/ KillBusy(t) \/ Kill3(t) \/ Kill4(t) \/ Kill5(t) \/ Kill6(t) \/ KillDead(t)
    \/ KillDetach(t) \/ KillRelock(t) \/ KillUnlist(t)
    \/ ListLock(t) \/ ListDel(t)
    \/ Walk1(t) \/ Walk2(t) \/ Lookup1(t) \/ Lookup2(t) \/ Lookup3(t) \/ Dget(t)
    \/ Del1(t) \/ Del2(t) \/ Del3(t) \/ Del4(t) \/ Del5(t) \/ Drop(t)
    \/ Afs1(t) \/ Afs2(t) \/ Afs3(t) \/ Afs4(t)
    \/ Lru1(t) \/ Lru2(t) \/ Lru3(t) \/ Lru4(t) \/ Lru5(t) \/ Lru6(t)
    \/ Col1(t) \/ Col2(t) \/ ColMove(t) \/ Col3(t) \/ Col4(t) \/ ColVictim(t) \/ Col5(t) \/ Col6(t)
    \/ Col7(t)
    \/ Alias1(t) \/ Alias3(t) \/ Alias4(t) \/ AliasH1(t) \/ AliasH2(t) \/ AliasH3(t)
    \/ Prune1(t) \/ Prune2(t) \/ Prune3(t) \/ Stash1(t) \/ Stash2(t) \/ Parent1(t)
    \/ Lput1(t) \/ Lput3(t) \/ Discard1(t) \/ Discard2(t) \/ Discard3(t)
    \/ Par1(t) \/ Par2(t) \/ IAlias1(t) \/ IAlias2(t)
    \/ KillRelease(t) \/ KillBucket(t)
    \/ Amv1(t) \/ Amv2(t) \/ Amv3(t) \/ Amv4(t)
    \/ Nfs1(t) \/ Nfs2(t) \/ Nfs3(t) \/ Nfs4(t) \/ Nfs5(t)
    \/ Ovl1(t) \/ Ovl2(t) \/ Ovl3(t) \/ Ovl4(t) \/ Ovl5(t)
    \/ Cifs1(t) \/ Cifs2(t) \/ Cifs3(t) \/ Cifs4(t) \/ Cifs5(t) \/ Cifs6(t)
    \/ Fuse1(t) \/ Fuse2(t) \/ Fuse3(t) \/ Fuse4(t) \/ Fuse5(t) \/ Fuse6(t) \/ Fuse7(t) \/ Fuse8(t)
    \/ RevalWait(t) \/ RevalUse(t)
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

\* a count is only frozen by whoever holds ->d_lock, and unfrozen before the
\* lock is dropped
FrozenAt == {"kd", "k3", "ku", "x4", "x5", "a3", "a4", "s4", "s5",
             "am3", "am4", "nf3", "nf4", "ov4", "ov5", "cf4", "f5", "f6", "f7"}
FreezeHeld == IsFrozen(cnt) => dlock # NoTask /\ pc[dlock] \in FrozenAt

\* witnesses (TRACK_HIST): violated when the case is reached
NoGetPending == "get_pending" \notin hist
NoGetDead == "get_dead" \notin hist
NoGetUnfrozen == "get_unfrozen" \notin hist
NoGetWaited == "get_waited" \notin hist
NoNorcuRefused == "norcu_refused" \notin hist
NoPutFrozen == "put_frozen" \notin hist
NoPutLeftKill == "put_left_kill" \notin hist
NoPutLeftLru == "put_left_lru" \notin hist
NoPutLeftDelete == "put_left_delete" \notin hist
NoPutLeftAfs == "put_left_afs" \notin hist
NoPutPendKill == "put_pend_kill" \notin hist
NoPutPendLru == "put_pend_lru" \notin hist
NoPutPendDelete == "put_pend_delete" \notin hist
NoPutPendAfs == "put_pend_afs" \notin hist
NoPendRef == "pend_ref" \notin hist
NoPendAdd == "pend_add" \notin hist
NoPendKill == "pend_kill" \notin hist
NoAfsmvSole == "afsmv_sole" \notin hist
NoAfsmvBusy == "afsmv_busy" \notin hist
NoNfsSole == "nfs_sole" \notin hist
NoNfsBusy == "nfs_busy" \notin hist
NoOvlDrop == "ovl_drop" \notin hist
NoOvlBusy == "ovl_busy" \notin hist
NoCifsSole == "cifs_sole" \notin hist
NoCifsBusy == "cifs_busy" \notin hist
NoFuseMove == "fuse_move" \notin hist
NoFuseBusy == "fuse_busy" \notin hist
NoFuseDead == "fuse_dead" \notin hist
NoRevalBlocked == "reval_blocked" \notin hist
NoRetainLockless == "retain_lockless" \notin hist
NoRetainAdd == "retain_add" \notin hist
NoDance == "dance" \notin hist
NoKillRefused == "kill_refused" \notin hist
NoRecheckBusy == "recheck_busy" \notin hist
NoKill == "kill" \notin hist
NoKillPending == "kill_pending" \notin hist
NoKillListed == "kill_listed" \notin hist
NoFreeByOwner == "free_by_owner" \notin hist
NoWalkOk == "walk_ok" \notin hist
NoWalkRetry == "walk_retry" \notin hist
NoDeleteSole == "delete_sole" \notin hist
NoDeleteBusy == "delete_busy" \notin hist
NoAfsSole == "afs_sole" \notin hist
NoAfsBusy == "afs_busy" \notin hist
NoLruIsolate == "lru_isolate" \notin hist
NoLruWentIdle == "lru_went_idle" \notin hist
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
NoIAliasFrozen == "ialias_frozen" \notin hist
NoDiscardBusy == "discard_busy" \notin hist
NoDiscardLast == "discard_last" \notin hist
NoFreed == mem.st # "freed"
=============================================================================
