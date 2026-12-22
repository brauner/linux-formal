# The reference count of a dentry as an atomic count

Status: proposed. The model follows the series "dcache: scale the
reference count", 64d0b2eb8742..751c20aab986, on top of Linus' tree,
with 9939985545d4 ("dcache: only wait in dput() for the last reference")
and 92389007fe2d ("dcache: don't warn about DCACHE_NORCU in
d_lock_frozen()") on top of it. The series has 30 patches: the first 11
remove d_time, and the other 19, 998ad22a8d41..751c20aab986, are the
count. Note that 9939985545d4 and 92389007fe2d aren't part of the series
as it was sent and will be folded into it so their ids will change.

The series takes the count of a dentry out of the lockref. It becomes an
atomic_long_t next to d_lock, `->__d_count`:

    0 ...                 the number of references; 0 is idle
    D_COUNT_FROZEN | n    n references, and the count is frozen
    D_COUNT_DEAD          dead, and everything around it is dead as well
    up to -1              only seen when a reference is dropped that
                          nobody held

`D_COUNT_FROZEN` is the sign bit. The frozen counts are the negative
numbers below `D_COUNT_DEAD_MIN`, which is LONG_MIN / 2. The dead ones
are those from `D_COUNT_DEAD_MIN` to `D_COUNT_DEAD_MAX`, which is just
below LONG_MIN / 4, with `D_COUNT_DEAD` in the middle. The fastpaths
only look at the sign.

A reference is taken and dropped with one atomic operation, also while
somebody else holds d_lock. So d_lock doesn't keep the count still
anymore. What it still does:

- a dentry only dies with d_lock held, so whoever holds it and finds the
  dentry alive can take a reference with dget_dlock();
- a count is only frozen and unfrozen with d_lock held, and it is never
  left frozen when the lock is dropped.

Ten functions freeze the count. d_delete() and the seven outside
fs/dcache.c take d_lock for it with d_lock_frozen(), which freezes the
count and returns the number of references, and drop it with
d_unlock_frozen(), which unfreezes the count first. So none of them can
leave the count frozen when the lock is dropped. lock_for_kill() and
dentry_lru_isolate() hold d_lock already and use
d_count_freeze_if_zero(), d_count_freeze() and d_count_unfreeze(),
which are for fs/dcache.c only.

Seven of the ten look at the count and then change the dentry in a way
that is only fine while what they saw stays true: lock_for_kill(),
dentry_lru_isolate(), d_delete(), afs_unlink(),
ovl_lookup_positive_unlocked(), nfs_unlink() and nfs_rename().
afs_rename() and `__cifs_unlink()` freeze the count to read it. The
first takes its target off the hash and the second blocks opens of the
dentry, and both have to know whether somebody else got a reference
before that. With the count in a word of its own a plain look can't
tell (`DREF-S1` and `DREF-S2` in [`litmus/`](litmus/)).
fuse_dentry_tree_work() sets a flag that the last dput() of a dentry
that is in use reads without d_lock and then looks at the count with
d_idle(), which leaves the frozen bit out, both with the count frozen
(`DREF-A4`). It holds no reference, so it can find a dentry that is
dead already. d_lock_frozen() returns zero for one and
d_unlock_frozen() leaves its count alone.

While the count is
frozen dget_not_dead() still adds to it and then waits for d_lock in
dget_not_dead_slowpath(): what it added is a reference once the count is
unfrozen, and it is gone if the dentry is marked dead. And whoever drops
the last reference and sees a frozen count takes d_lock before it looks
at the dentry again. A dput() that leaves a reference in the frozen
count has nothing to look at and is done. That is also the case when
all that is left is what a dget_not_dead() added that still waits: the
dentry can't be marked dead then, because its count wasn't frozen at
zero. A holder can still clone its reference with dget().

dget_not_dead() is an unconditional increment, from the patch that
switches to the atomic count on (f8d7e3c77121). An earlier version of
that patch had a cmpxchg loop that only adds to a count that isn't
negative. The series doesn't have it anymore, and the model keeps it as
a second shape of the get. In both the slowpath takes d_lock for a dead
count as well: a dentry is unhashed under the d_lock it is marked dead
under, so when dget_not_dead() fails the dentry is off the hash. The
last patch (751c20aab986) runs fast_dput() with preemption disabled
instead of under rcu_read_lock().

A reference is taken with a relaxed atomic, as it was with the lockref:
atomic_long_add_negative_relaxed() in dget_not_dead(). It is dropped
with a release one: atomic_long_dec_return_release() in fast_dput() and
in d_make_discardable(). The freeze and the unfreeze are fully ordered.
Whoever freezes the count or marks the dentry dead changes the count
itself to do it. So a get or a put either comes first, or it sees the
frozen or dead count, or it sees the count after it was unfrozen, and
then it has to see what was done to the dentry while the count was
frozen as well. For that a get and a put have an smp_rmb() between their
access to the count and what they read next: the one in
read_seqcount_retry() and the one in retain_dentry().

ceph's d_find_primary() took a plain dget() under i_lock of an alias
that it held no reference to. From 3462551857ad on it uses
dget_alias_ilocked(), so that nothing in the tree does that anymore.

[`../lockref-count/`](../lockref-count/) is the code as it is, over the
same world and with the same properties, see
[`../README.md`](../README.md).

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/) | the protocol: every way a reference is taken and dropped, the freezes of fs/dcache.c and of afs_unlink(), the kill, the LRU and the shrink lists, d_delete(), afs_unlink(), the alias list, a stashed dentry, DCACHE_NORCU, both shapes of the get, and the count at its limits |
| LKMM litmus (herd7) | [`litmus/`](litmus/) | the ordering between the count and what is read after it without d_lock: d_flags in the last dput() and in a lookup that cifs or NFS blocks, d_seq in the walk, the hash in a lookup that tries again, and the free by RCU |

## Why a relaxed get and a release put are enough

The gets of the series are relaxed atomics, its puts release ones. Four
things make that enough. Every test and every configuration named here
came out as it says: what herd7 printed is in [`litmus/`](litmus/), what
TLC found in [`tla/RESULTS.txt`](tla/RESULTS.txt).

- Every decision on the count is a read-modify-write of the count, on
  both sides. A get and a put change the count, and whoever needs it to
  hold still changes it as well: the freeze is atomic_long_fetch_or()
  and the unfreeze atomic_long_fetch_andnot(). Read-modify-writes of one
  word come one after the other whatever their ordering is.
- So a get or a put is in one of three places relative to a freeze. It
  comes first, and the freeze returns a count that has it. Or it comes
  while the count is frozen and sees the frozen bit. Then a get goes for
  d_lock, and so does a put that dropped the last reference. A put that
  left a reference in the count is done and reads nothing. Or it comes
  after the unfreeze and has read the count that the unfreeze wrote.
- Only in the third place does it read other memory that the freezer
  wrote, and there are two such reads: d_flags in the lockless
  retain_dentry() of a put, and d_seq in the check that the path walk,
  dget_parent() and `__d_alloc_parallel()` do after their get. Each has
  an smp_rmb() between the read of the count and the read of the other
  word, and on the other side the unfreeze is fully ordered. The release
  of the put doesn't do that: it orders what comes before the decrement,
  not what comes after it. Whoever calls dget_not_dead() and checks
  nothing afterwards reads nothing without d_lock that a freezer writes:
  the stashed dentries, the alias list, and the readdir cache of ceph,
  whose caller looks again under d_lock.
- Memory safety doesn't come from the ordering of the count. A dentry is
  freed after a grace period, and fast_dput() is inside a read-side
  section from its decrement on. A DCACHE_NORCU dentry is freed at once,
  but only by the task that dropped its last reference: nothing takes a
  reference to one from zero, and a put that leaves a reference in a
  frozen count doesn't touch the dentry again. That nothing takes one
  from zero needs d5ede7446231 ("fs: don't let a pseudo dentry become a
  mountpoint"), which the tree the series is on has: the path walk takes
  its reference to a mountpoint without holding one.

There is one more reader of other memory behind a count, and it isn't
about a freeze. A holder can change what the lockless retain_dentry()
reads, drop its reference and leave the last dput() to somebody else:
d_drop() and dput(). The last dput() has to see the change. With the
lockref it did, because the unlock and the decrement of the holder were
writes of the word that its cmpxchg read. With the count in a word of
its own the release decrement of the holder does it. It orders
everything the holder did before, and the read-modify-writes of the
count that come after pass that on to the last dput() (`R1`, and through
the gets and puts of others `R3` to `R5`). So the series doesn't rely on
the smp_wmb() that `__d_drop()` and `__d_move()` have behind the store
that takes a dentry off the hash when they write d_seq (`R1w`, `R3w`).
A bit of d_flags that a holder sets without a write to d_seq, as
d_mark_dontcache() does, is seen as well (`R2`), and so is what
d_make_discardable() stores in front of its own release decrement
(`D2`).

The series had relaxed puts before. What a relaxed put would allow is
in the tests with the suffix `x`: the last dput() can miss the unhash
when the smp_wmb() isn't there (`R1wx`, `R3wx`), miss DCACHE_DONTCACHE
(`R2x`) and read d_flags as they were before d_make_discardable()
changed them (`D2x`). And a holder can read, in front of its dput(),
what d_delete() stored after it saw that the holder was gone (`B1x`).
Mainline's lockref_put_return() has that last shape as well, and no CPU
does it.

The two smp_rmb() are mainline's. The one of the lockless dput() came
with 360f54796ed6 in 2015 and is at the top of retain_dentry() today,
the other is inside read_seqcount_retry(). The series relies on both and
adds none. The ordering could sit in the atomics instead: an `_acquire`
decrement, increment or cmpxchg needs no smp_rmb() behind it. For the
increment that isn't all, because its slowpath finds the count unfrozen
with a second look, a plain atomic_long_read(), which would have to
become atomic_long_read_acquire() as well. The series doesn't do that:
its gets stay relaxed, and its puts are release ones, which order what
comes before them and not what comes after.

What stands for what (the names of the tests without their `DREF-`):

| Claim | Litmus tests | TLA+ configurations |
|---|---|---|
| a get or a put that comes before a freeze is counted by it | `A1`, `A3`, `U1`, `K1`: no outcome in which the freezer saw nobody and still lost somebody | `witness_delete_busy`, `witness_afs_busy`, `witness_kill_refused`, `witness_lru_isolate` |
| one that comes while the count is frozen sees the frozen bit | `A1r`, `K1`, `K2` | `witness_get_pending`, `witness_put_frozen`; without it `no_get_frozen`, `no_put_frozen` |
| a put that leaves a reference in a frozen count reads nothing and is done. What it skipped is left to the dput() that drops that reference, also when it is the reference of a get that waited | `W1`, `W2`, `W3`: the dput() of the get that waited sees what was stored before the unfreeze; without the smp_rmb() `W1n`; with a relaxed unfreeze `W1m`; a put that is done for every frozen count `W4` | `witness_put_left_kill`, `witness_put_left_lru`, `witness_put_left_delete`, `witness_put_left_afs`; with only a get that waits left `witness_put_pend_kill`, `witness_put_pend_lru`, `witness_pend_ref`, `witness_pend_add`, `witness_pend_kill`; never under the freeze of d_delete() or afs_unlink() `witness_put_pend_delete`, `witness_put_pend_afs`; a put that never waits `no_put_wait`, `no_put_wait_kill`; one that always does `no_put_shortcut`, `no_put_shortcut_mix3` |
| a put after the unfreeze sees the d_flags that were written under the freeze | `A1`, `A3`; without the smp_rmb() `A1n`, `A3n`; `_acquire` in its place `A1a`, `A3a`; fully ordered `A1f`, `A3f` | `PUT_ORDER` `"rmb"` in every `fixed_*`, `mix*` and `sb_*`; `"none"` in `no_put_rmb`, `no_put_rmb_list`; `"full"` in `full_*` |
| a get after the unfreeze sees the d_seq that was written under the freeze | `U1`, `U4`; without the smp_rmb() `U1n`, `U4n`; `_acquire` in its place `U1a`, `U4a`; fully ordered `U1f`, `U4f` | `GET_ORDER` `"rmb"` in every `fixed_*`, `mix*` and `sb_*`; `"none"` in `no_get_rmb`, `no_get_rmb_afs`, `no_get_rmb_parallel`, `no_get_rmb_cas`; `"full"` in `full_*` |
| so does the slowpath that finds the count unfrozen in the meantime | `U3`; without the smp_rmb() `U3n`; an `_acquire` increment alone `U3a`, with an acquire look `U3aa`; fully ordered `U3f` | `witness_get_unfrozen`; `GET_ORDER` `"acquire"` in `no_get_rmb_acquire` |
| a get against a kill needs no ordering | `K1`, `K2`, `H1`; fully ordered `K1f`, `K2f` | `fixed_walk_kill`, `fixed_late`, `fixed_parallel`; `no_slow_dead`, `no_slow_lock` |
| the freezer's side has to be a read-modify-write of the count | `A1m`, `A1c`, `A1b` | `no_kill_freeze_cas_release`, `no_kill_freeze_look_release` |
| the unfreeze has to be ordered like an unlock | `A3r`, `A3m`, `U1r`, `U1m`, `A2`, `U2`; through the gets and puts of others `F5`, `F5m` | none: the unfreeze of the models is one step |
| what a freezer reads behind its freeze is ordered behind its read of the count | `F1`; with a relaxed decrement on the other side `F1x`; what is stored under d_lock needs nothing `F1l` | none: the freeze of the models is one step |
| the other freeze sites need the freeze to be one read-modify-write and nothing more | `F2`, `F3`, `F4` | `fixed_delete`, `fixed_afs`, `witness_kill_refused`, `fixed_alias_dance`; without the second freeze of lock_for_kill() `no_kill_recheck` |
| d_delete() takes a dentry that somebody else holds off the hash under the frozen count as well. Nothing needs that: with the unfreeze in front of the unhashing a get in between is as good as one that came before d_delete() | `U5`; with the unfreeze in front, as it was with a helper that only left a count of one frozen, `U5o`; the last dput() `F2` | `witness_delete_busy`; every property with it in `fixed_delete_lookup`, `fixed_aliash` and the mixes |
| with an acquire freeze and a release unfreeze every test that stands for a place in the code comes out the same | every test with a freeze or an unfreeze under four other pairs of orderings in [`litmus/freeze-order/`](litmus/freeze-order/); what the full ordering forbids beyond that `F6` to `F9` | none. `SB` empties the store buffer at a freeze, which is what a fully ordered one does |
| a look at the count behind a store that a get checks isn't ordered against that get, which is why afs_rename() and `__cifs_unlink()` freeze | `S1`; with one full barrier `S1f`, `S1b`; with both `S1bf`; as the lockref has it `S1l`; with the freeze of the series `S1z`, and in the other order `S1y`. For `__cifs_unlink()` `S2`, for a path from the root `S2p`, with one full barrier `S2b`, with both `S2bf`, as the lockref has it `S2l`, with the freeze of the series `S2z` | none: under sequential consistency the look is exact |
| a look at the count in front of a store that a get checks has to be a freeze that is held until the store, which is why nfs_unlink() and nfs_rename() freeze | `U6`; with a look `U6m`; as the lockref has it `U6l`; without the smp_rmb() between the get and its read of the flag `U6n` | the steps of afs_unlink(): `fixed_afs`, `witness_afs_busy`; with a look `no_afs_freeze` |
| a store to d_flags for the last dput() of a dentry that is in use needs a read-modify-write of the count on its side, which is why fuse_dentry_tree_work() freezes | `A4`; without it `A4m`, also against a fully ordered decrement `A4mf`; with the freeze as the look behind the store `A4y`; as the lockref has it `A4l` | none for this flag, which is a constant of the dentry in the model, and under sequential consistency the store is seen. The same store buffering with the bit that shrink_dentry_list() clears is `sb_no_kill_freeze_cas` |
| the free can't come between a decrement and the look behind it | `P1`, `P2`; without the read-side section `P1m`, `P2m` | `no_put_guard`, `no_put_bridge` |
| a DCACHE_NORCU dentry is only killed by who dropped its last reference | none: no ordering is involved | `mix3_norcu`; `no_norcu_alias_dlock`, `no_norcu_alias_plain`; under the freeze of a holder `no_norcu_callers`, and with a put that always waits `no_put_shortcut_norcu` |
| the last dput() of somebody else sees what a holder took off the hash before it dropped its reference | `R1`, and through the gets and puts of others `R3`, `R4`, `R5`; also without the smp_wmb() of the write to d_seq `R1w`, `R3w`, and with a fully ordered decrement `R1wf`; not with a relaxed decrement and without the smp_wmb() `R1wx`, `R3wx` | none: the models have no store buffer for the hash |
| and a bit of d_flags that a holder set | `R2`; not with a relaxed decrement `R2x` | none |
| a holder doesn't read in front of its dput() what d_delete() stored after it | `B1`; not with a relaxed decrement `B1x` or an `_acquire` one `B1a`; fully ordered `B1f` | none: the models have no load buffering |
| d_make_discardable() can go by what its decrement returns | `D1`, `D1w`; what it stores in front of the decrement `D2`, with a relaxed decrement `D2x`, with a fully ordered one `D2f`, as it was before `D2o` | `fixed_discard_put`, `fixed_discard_drop`, `fixed_discard_delete`, `sb_discard_put`; the form before `no_discard_shortcut`; a look in place of the result `no_discard_result`, `no_discard_rmw`; a store in front of the decrement `no_discard_clean`, `sb_no_discard_clean`, with a relaxed decrement `sb_no_discard_clean_relaxed` |

In the TLA+ models the release put with its smp_rmb() is the same
transition as a relaxed one with it, and as an `_acquire` put, and so is
an `_acquire` get that needs no slowpath. `GET_ORDER` `"acquire"` is
what differs: the second look of the slowpath stays a plain read.

What neither covers:

- The two together. A litmus test has two to four processes and one
  shape. The TLA+ models have every mix of the tasks, and weak memory in
  three places only: the look of a put at d_flags and of a get at d_seq
  ahead of its write of the count, and a store buffer for d_flags.
- The hash under weak memory in the TLA+ models. They read d_unhashed()
  after the decrement and see every unhash at once. What orders an
  unhash by a holder before the last dput() of somebody else is in the
  litmus tests only (`R1` to `R5`).
- A store that is still on its way after the lock was dropped. The store
  buffer of the TLA+ models is empty when d_lock is dropped. For the
  last dput() of somebody else that is what the release decrement of
  the storing task gives (`R2`), and a relaxed one wouldn't (`R2x`).
- The d_seq that dget_parent() checks. It is the child's, and these two
  models have no child. It is in [`../tree/`](../tree/) and in
  `DREF-M1`.
- That the callers of dget_not_dead() which check nothing afterwards
  read nothing a freezer writes. That is from reading them.
- The lockref of the base under the memory model, which has no accesses
  of mixed size.
- That a region with preemption disabled holds off a grace period, and
  what a compiler does to the plain accesses.
- Load buffering, in the TLA+ models. It is in the litmus tests only:
  the release decrement forbids that a holder reads, in front of its
  dput(), what d_delete() stored after it saw that the holder was gone
  (`B1`), a relaxed one wouldn't (`B1x`).

## What is modelled

The world is the one of
[`../lockref-count/README.md`](../lockref-count/README.md): one dentry
with its hash state, inode, lists, flags, d_seq and memory, d_lock and
i_lock, and up to six tasks. The kinds of tasks are those of the base,
the six other functions that freeze the count, `->d_revalidate()` of
NFS and cifs behind a get, and a dput() for a reference that nobody
holds. What differs is every step on the count:

- dget_not_dead() with atomic_long_add_negative_relaxed(), and with the
  cmpxchg loop of the earlier version as a second shape, and
  dget_not_dead_slowpath(): the look without the lock for a count that
  was unfrozen in the meantime, d_lock, the store that puts a dead count
  back to `D_COUNT_DEAD`, the decrement for a count below zero.
- fast_dput(): the region with preemption disabled, the release
  decrement, the frozen count, the warning for a count below zero, the
  lockless retain_dentry() whose look at d_flags isn't ordered after the
  write of the decrement, and fast_dput_slowpath(), which is done for a
  frozen count that has a reference left in it and else takes d_lock,
  with rcu_read_lock() taken before preempt_enable().
- d_count_freeze_if_zero() in lock_for_kill(), before the trylock of
  i_lock and again after the dance, and d_mark_dead().
- d_count_freeze() and d_count_unfreeze() in dentry_lru_isolate(), and
  d_lock_frozen() and d_unlock_frozen() in d_delete() and afs_unlink().
  The lock and the freeze are two steps, the unfreeze and the unlock
  are one. d_delete() unfreezes by itself: for the only user behind
  `__dentry_unlink_inode()`, which turns the dentry negative, and for a
  busy dentry behind `__d_drop()`. The kill has no unfreeze:
  dentry_unlink_inode() is the kill's alone, around
  `__dentry_unlink_inode()` and dentry_iput().
- The six other callers of d_lock_frozen(), each as a kind of task with
  the steps of its code. afs_rename() freezes, takes its target off the
  hash whatever the count is and unfreezes (`afsmv`). nfs_unlink() and
  nfs_rename() freeze, block revalidation as the only user and
  unfreeze, and unblock it when the server is done (`nfsul`, `nfsmv`).
  ovl_lookup_positive_unlocked() looks at the flags and the count
  without the lock, freezes, and unhashes a dentry that is still
  negative and that only it holds (`ovl`). `__cifs_unlink()` sets
  DCACHE_PRIVATE, freezes to read the count, and clears the flag when
  the server is done (`cifs`). fuse_dentry_tree_work() takes the dentry
  out of its tree, freezes, sets DCACHE_OP_DELETE, moves an idle dentry
  to its list and unfreezes, and it holds no reference (`fuse`).
  `reval` and `lreval` are a walk and a `__d_lookup()` that wait in
  `->d_revalidate()` for the flag of the block and then use the dentry
  for an open.
- A dput() for a reference that nobody holds (`xput`, and `put2` for a
  holder that calls dput() twice). `XPUT_AT` says which count it finds:
  zero, frozen at zero or dead. With every dput() balanced the count is
  still frozen at every unfreeze: a task only drops a reference that it
  holds (`Ledger`), and nothing but the unfreeze and d_mark_dead() of
  the task that froze it takes the bit away. An unfreeze of a dead
  count is what the warning of d_count_unfreeze() would catch as well,
  and with every dput() balanced the model only has it with a
  protection off: a d_count_freeze_if_zero() that unfreezes a count
  that was dead already (`no_freeze_dead`), and a kill that unfreezes,
  which is what the series would have if d_delete()'s unfreeze was in
  the half that the kill shares with it (`no_unlink_dead`).
  d_unlock_frozen() leaves a dead count alone for the same reason.
  fuse_dentry_tree_work() is the one task that gets there because it
  holds no reference (`witness_fuse_dead`). In [`../tree/`](../tree/)
  the frozen bit is kept apart from the number of references, so there
  it can't be otherwise.
- d_idle() with the frozen bit left out, in the locked part of dput(),
  in `__move_to_shrink_list()` and for the parent in dentry_kill(). A
  count that is frozen at zero is idle. With every protection on none
  of the three sees one: each holds d_lock of a dentry that it didn't
  freeze (`FreezeHeld`).
- dget_alias_ilocked() for DCACHE_NORCU: the cmpxchg loop that only
  takes a count above zero.
- The plain atomic_long_inc() and atomic_long_dec() of dget(),
  dget_dlock() and d_del_child().
- d_make_discardable(): the release decrement under d_lock, the dentry
  left to whoever else holds it when the decrement doesn't return zero,
  and finish_dput() when it does. The relaxed decrement it had before,
  and the form before that, which always went on to finish_dput() and
  let lock_for_kill() freeze the count to find the other reference, are
  kept behind a switch.
- The plain dget() under i_lock that ceph's d_find_primary() had before
  the series, as a kind of task of its own.

The count is scaled from 64 bits to `BITS` bits with the same layout, so
that TLC reaches its zones and its limits.

## What is left out, and why

- What [`../lockref-count/README.md`](../lockref-count/README.md) leaves
  out. First of all that is more than one dentry. This model has a
  single dentry as well, and a parent and its children are in
  [`../tree/`](../tree/).
- Memory ordering, in the TLA+ model, but for three things. `PUT_ORDER`
  lets the look of a dput() at d_flags come before its decrement: as
  long as nothing writes the count in between, which is what the
  smp_rmb() of retain_dentry() leaves, or whatever happens in between,
  which is what there is without it. And `SB` adds a store buffer for
  the two d_flags bits that the lockless retain_dentry() reads, which
  the release decrement of d_make_discardable() empties. `GET_ORDER`
  does for a get and its check of d_seq what `PUT_ORDER` does for a put.
  Everything else about ordering is in [`litmus/`](litmus/).
- PREEMPT_RT. A spinlock that sleeps is not modelled. What it means for
  a lookup that tries again is modelled as a task with priority over the
  task that kills the dentry (`PRIO`).
- The users of d_count() outside fs/dcache.c that only read it.
- The six other functions that freeze, in the model of the base and in
  the tree. They are tasks of this model only. In the base d_lock keeps
  the count still, and the tree has none of the flags that a filesystem
  sets.
- A lookup in RCU mode whose `->d_revalidate()` passed before
  nfs_unlink() blocked it and that takes its reference afterwards
  without asking again. `reval` and `lreval` revalidate behind their
  get. The base has such a lookup as well.
- More than six tasks.
- What the atomics cost. The models say which orderings the protocol
  needs and not what they cost. That was measured on a Graviton3 with 64
  CPUs, with 64 processes that each stat() a file of their own, for 120
  seconds per kernel, as the seconds that had a burst of cache refills
  in them: mainline 0, the increment with fully ordered atomics 14, the
  increment with relaxed atomics 0, the cmpxchg loop with relaxed
  atomics 46. That was with a relaxed put. So the ordering isn't all
  there is to it, and why isn't known.
- 2^62 references. The limits are shown with five and four bits, and
  with six for five tasks (`zone_escape_five`).

## Results

Every configuration and every litmus test that has run comes out as
expected, see [`tla/RESULTS.txt`](tla/RESULTS.txt), the traces in
[`tla/traces/`](tla/traces/),
[`litmus/RESULTS-lkmm.txt`](litmus/RESULTS-lkmm.txt) and the shared
tables in [`../README.md`](../README.md). In short:

- With every protection on all properties hold in all layouts, with both
  shapes of the get, in every mix of two and of three of the eighteen
  kinds of tasks of the base, of four of six and of five of four, and
  with a store buffer for d_flags. With the six other callers and the
  two that revalidate there are twenty-six kinds, and all properties
  hold in every mix of two of them and of three with one of the eight
  (`mixc2`, `mixc3_*`), and in scenes of five and of six tasks. Every
  task gets through under weak fairness.
- The put needs the smp_rmb() of retain_dentry(): its release orders
  nothing behind the decrement. With it the look at d_flags can come
  before the decrement only while nothing writes the count in between,
  and everything passes as it does with the fully ordered decrement that
  the series had at first (`full_*`).
  Without it a put reads DCACHE_LRU_LIST, dentry_lru_isolate() or
  shrink_dentry_list() takes the dentry off its list between the look
  and the decrement, and the dentry ends idle on no list (`no_put_rmb`:
  `NotLost`). The same goes for the base and its lockref_put_return().
- The relaxed get needs the smp_rmb() of read_seqcount_retry() in the
  same way. With it the second look at d_seq can come before the get
  only while nothing writes the count in between, and everything passes.
  Without it a walk looks at d_seq, d_delete() or afs_unlink() acts as
  the only user, and the walk takes its reference from the unfrozen
  count and goes on as if nothing had happened (`no_get_rmb`:
  `PositiveStays`, `no_get_rmb_afs`: `WalkSees`).
- Every protection the model has a switch for is needed: with one off
  TLC finds the trace it prevents. That is each of the freezes that the
  model has but the one of `__cifs_unlink()`, the second freeze of
  lock_for_kill() after the dance, the get that waits for a frozen count
  and the put that waits for one it took to zero, each of the thirteen
  unfreezes (d_delete(), afs_unlink() and the two of NFS have one for
  the only user and one for a busy dentry), the unfreeze as a cleared
  bit, a dead count that is never unfrozen, the slowpath that fails for
  a dead count and puts it back to `D_COUNT_DEAD`, d_idle() in the
  locked part of dput(), the two read-side sections of fast_dput(), and
  what the base has as well.
- lock_for_kill() can't look at the count and then store "dead": a get
  between the two has a reference to a dead dentry
  (`no_kill_freeze_look`). It can't kill with a cmpxchg from zero
  either. Under sequential consistency and with a fully ordered
  decrement nothing breaks then, in every mix of three kinds
  (`no_kill_freeze_cas_mix3`). But shrink_dentry_list() clears
  DCACHE_LRU_LIST before lock_for_kill(), and the last dput() reads the
  flags next to its decrement. With the release decrement and its
  smp_rmb() the put looks at the flag first, the cmpxchg-side look still
  reads the reference, and the dentry ends idle on no list
  (`no_kill_freeze_cas_release`).
  With the fully ordered one the same happens once the store to d_flags
  sits in a store buffer (`sb_no_kill_freeze_cas`, and `DREF-A1c` in
  `litmus/`). The freeze is a read-modify-write of the count for a busy
  dentry too, so it can't come between the two halves of a put's, and
  it passes. Against the put of the series nothing else would do, see
  `DREF-A1b` in [`litmus/README.md`](litmus/README.md).
- The slowpath of the get has to take d_lock before it says "dead". When
  it doesn't, a lookup finds a dentry in the hash that is dead and not
  unhashed yet, gets no reference, and finds it again (`no_slow_lock`:
  `FailUnhashed`). With priority over the task that kills the dentry the
  lookup of `__d_alloc_parallel()` goes around forever
  (`no_slow_lock_prio`: `Terminates`). Nothing else breaks
  (`no_slow_lock_mix3`). With the lock the lookup waits, fails once and
  finds the hash without the dentry (`prio_parallel_loop`).
- A dput() only has to wait for a frozen count that it took to zero.
  With a reference left in the count it is done, and all properties
  hold in every layout and every mix. That reference may be what a
  dget_not_dead() added that still waits for d_lock. It is a reference
  once the count is unfrozen, and the dput() that drops it finds the
  dentry off the LRU and puts it back, or kills it
  (`witness_pend_add`, `witness_pend_kill`). Three things freeze a
  count that has references without holding one: dentry_lru_isolate(),
  a lock_for_kill() that finds the dentry busy, and
  fuse_dentry_tree_work() (`witness_fuse_busy`, and `DREF-W3` in
  `litmus/`).
  Every other caller of d_lock_frozen() holds a reference so a put
  under their freeze always leaves one (`witness_put_pend_delete` and
  `witness_put_pend_afs` for the two that the model has). The put that
  takes a frozen count to zero has to wait. One that doesn't leaves the
  dentry idle on no list (`no_put_wait`: `NotLost`).
- d_lock_frozen() doesn't warn about a DCACHE_NORCU dentry anymore. As
  long as every put that saw a frozen count went for d_lock, d_delete()
  called for one that others hold was a use-after-free: a put that
  wasn't the last one waited for d_lock, found the dentry idle once the
  others had dropped their references, killed it and freed it without an
  RCU delay, while the put that dropped the last reference still looked
  at d_flags (`no_put_shortcut_norcu`: `NoUAF`). With the put that only
  waits for the last reference nobody waits under the freeze of
  d_delete(), and nothing breaks (`no_norcu_callers`). lock_for_kill()
  only leaves an idle count frozen. The base passes the same
  configuration.
- A freeze doesn't stop a plain dget() by somebody who holds no
  reference. ceph's d_find_primary() did that under i_lock to an alias
  that may be idle, until the series made it use dget_alias_ilocked().
  lock_for_kill() and d_delete() hold i_lock, or freeze again after they
  got it (`no_kill_recheck_ialias`), and dentry_lru_isolate() doesn't
  mind. afs_unlink() freezes with d_lock alone: next to such a dget() it
  would unhash a dentry that somebody else just got (`no_ilock_callers`:
  `SoleUser`). With the lockref that dget() waited for d_lock. The kind
  of task stays in the mixes, as what the tree did before.
- d_make_discardable() can go by what its decrement returns. With a
  result that isn't zero somebody else holds a reference and their last
  dput() takes care of the dentry, and everything holds in every layout
  and every mix, as it does with the form before, which froze the count
  to find that reference (`no_discard_shortcut`). A look at the count in
  place of the result is as good as long as it comes behind the
  decrement, which is what d_del_child() does for the parent
  (`no_discard_result`). In front of the decrement it isn't: the other
  reference goes in between, the decrement takes the count to zero and
  nobody looks at the dentry again (`no_discard_rmw`: `NotLost`). What
  the form before had the ordering of the freeze, and the release
  decrement has it too: d_make_discardable() could even take the dentry
  off the LRU in front of it, and the last dput() of somebody else sees
  that, also with a store buffer (`sb_no_discard_clean`, and `DREF-D2`
  in `litmus/`). With a relaxed decrement it would read the old flags
  (`sb_no_discard_clean_relaxed`: `NotLost`, and `DREF-D2x`). The bit
  that it does clear, DCACHE_PERSISTENT, isn't read by the lockless
  retain_dentry() anyway.
- The release put forbids load buffering through the decrement
  (`DREF-B1`), which a relaxed put allows, as mainline's
  lockref_put_return() does (`DREF-B1x`). See "Why a relaxed get and a
  release put are enough".
- The limits. A frozen count with 2^(`BITS` - 2) references reads as
  dead (`limit`, five bits and eight references): in the kernel that is
  2^62 references on 64-bit and 2^30 on 32-bit, and the model says
  nothing about whether that many can exist. A dead count gets out of
  the dead ones when 2^(`BITS` - 4) gets that come too late have added
  to it and none has put it back yet (`zone_escape`, four bits and one
  get): in the kernel 2^60 tasks at once. One task after the other can't
  do it, because each puts the count back under d_lock
  (`small_parent_twice`), which is what the store in the slowpath is for
  (`no_dead_reset`).
- The base's count wraps (`wrap_kill` in `../lockref-count/tla/`). The
  same layout passes here (`fixed_many`).
- The TLA+ model found no bug in the series.
- The litmus tests found one place that the lockref ordered and the
  atomic count wouldn't have, outside fs/dcache.c. afs_rename() took
  the target off the hash and then looked at d_count() without d_lock.
  A walk in RCU mode could take a reference that the look didn't see
  and still pass its check of d_seq (`DREF-S1`). Under sequential
  consistency that look is exact, so the TLA+ model can't show it. The
  series freezes the count around the look now, as it does in
  afs_unlink() (`DREF-S1z`).
- No model had the other filesystems that read d_count(), and reading
  them found four more functions that relied on d_lock keeping the
  count still. `__cifs_unlink()` is the case of afs_rename(): it sets
  DCACHE_PRIVATE to block opens and then looks at the count, and an
  open could take a reference that the look didn't see and read
  d_flags without the flag (`DREF-S2`). fuse_dentry_tree_work() sets
  DCACHE_OP_DELETE on a dentry that is in use, and the dput() that
  drops the last reference could miss the flag while the work still
  saw that reference (`DREF-A4m`). Both are store buffering, and the
  TLA+ model has no store buffer for these two flags. nfs_unlink() and
  nfs_rename() look at the count and then block revalidation. A lookup
  that left RCU mode could take its reference in between and go on to
  open a file that is being removed without a silly rename
  (`DREF-U6m`). That takes no weak ordering. It is what the TLA+ model
  has for afs_unlink() without its freeze (`no_afs_freeze`). The series
  freezes the count in all four (`DREF-S2z`, `DREF-A4`, `DREF-U6`).
- The six are tasks of the TLA+ model as well now, with the code as the
  series has it. Without its freeze afs_rename() and
  ovl_lookup_positive_unlocked() act as the only user of a dentry that
  a walk just got (`no_afsmv_freeze`, `no_ovl_freeze`: `SoleUser`), and
  an open gets through the block of nfs_unlink() and nfs_rename()
  (`no_nfs_freeze`, `no_nfs_freeze_rename`: `BlockHolds`). Against
  `__d_lookup()` alone d_lock is enough (`no_nfs_freeze_look`).
  `__cifs_unlink()` passes without its freeze under sequential
  consistency (`no_cifs_freeze`). What it needs there is the flag in
  front of the look (`no_cifs_order`: `BlockHolds`).
  fuse_dentry_tree_work() needs its freeze in this model too, and no
  store buffer is involved. The last dput() looks at d_flags ahead of
  its decrement, the work sets DCACHE_OP_DELETE and finds the dentry
  busy, and the decrement returns zero with the old flags
  (`no_fuse_freeze`: `Reaped`). With a fully ordered put it passes
  (`full_no_fuse_freeze`).
- A dput() for a reference that nobody holds isn't safe, and the model
  finds the two ways in which the code as it is makes it worse than a
  warning. If the decrement comes first the count is -1. A freeze
  changes nothing about that, the unfreeze clears the sign bit, and the
  increment that puts the decrement back leaves the count frozen at
  zero with nobody holding d_lock (`imb_a_fuse`, `imb_a_lru`:
  `FreezeHeld`). If the freeze comes first the decrement wraps a count
  that is frozen at zero around to the largest count there is.
  fast_dput() sees a count above zero, nothing is warned about
  (`imb_b_fuse`: `ImbWarned`), and the dget_dlock() of the next
  `__d_lookup()` leaves the count frozen at zero (`imb_b_lookup`). With
  the two tests of fast_dput_slowpath() the other way around the first
  isn't warned about either (`imb_slow_order`).
- The count is one too low from the decrement until it is put back. A
  get in that time has a reference that the count doesn't show
  (`imb_c_walk`, `imb_c_lookup`: `HeldCounted`), a kill takes the dentry
  from under it (`imb_c_kill`, `imb_c_lookup_kill`: `NoRefOnDead`), its
  dput() is the one that is warned about (`imb_d_walk`:
  `NoBalancedWarn`), and the count ends one too high (`imb_d_count`). A
  freezer that looks at the count in that time takes an idle dentry for
  busy: fuse's work leaves it to a last dput() that never comes
  (`imb_a_fuse_busy`: `Reaped`), and the LRU walk takes it off the LRU
  and nothing puts it back (`imb_a_lru_busy`: `NotLost`).
- Only a decrement that leaves a count alone that shows no reference
  closes all of it, and then nothing is left but the warning
  (`imb_cond_*`). That is a cmpxchg loop in fast_dput(), which is what
  the series takes out. The base has such a loop and a window of its
  own behind it: a dput() that lockref_put_return() refused takes
  d_lock, and a reference that was taken in the meantime is in the
  count by then and the dput() takes it without a word (`imb_lock_*`,
  and `imb_c_walk` in `../lockref-count/tla/`).
- A dput() for a reference that its caller doesn't hold can't be told
  from a balanced one while another task holds a reference (`imb_theft`,
  `imb_cond_theft`).

What the litmus tests add is in [`litmus/README.md`](litmus/README.md).

## Running it

    ln -s "$(git rev-parse --show-toplevel)/tools/tla2tools.jar" tla/
    cd tla && ./gen-cfgs.py && JOBS=2 ./check-all.sh 4
    ./collect-traces.sh
    cd ../litmus && ./run-lkmm.sh

See [`tla/README.md`](tla/README.md) and
[`litmus/README.md`](litmus/README.md).
