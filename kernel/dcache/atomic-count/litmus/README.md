# LKMM litmus tests of the atomic count of a dentry

Linux kernel memory model tests (herd7, run against the tree's
`tools/memory-model`) for the ordering between the count of a dentry
and what its lockless users read after it: d_flags in the last dput(),
d_seq in the path walk, the hash in a lookup that tries again, and the
memory of the dentry against the free by RCU. The TLA+ model in
[`../tla/`](../tla/) treats every atomic as one step. These tests are
where the ordering of the count against the other words is decided.

The series takes references with a relaxed atomic, as the lockref did,
atomic_long_add_negative_relaxed() in dget_not_dead(), and drops them
with a release one, atomic_long_dec_return_release() in fast_dput() and
d_make_discardable(). The freeze (atomic_long_fetch_or()) and the
unfreeze (atomic_long_fetch_andnot()) are fully ordered. What a get or a
put reads after the count has an smp_rmb() in front of it: the one of
retain_dentry() and the one of read_seqcount_retry(). An earlier version
of the series had a loop around atomic_long_try_cmpxchg_relaxed() in
dget_not_dead(). The tests of group K and U keep it as a second shape of
the get (K2, U4).

Tree: the series at 9939985545d4. Thirty-four tests quote the code they
encode with the line numbers of that commit, and `check-quotes.py`
compares the quoted lines with the tree. `S1`, `S2`, `A4m` and `U6m` are
code as it is without the series and quote it at 64d0b2eb8742. The other
tests are variants and name the test they vary. Note that 9939985545d4
isn't part of the series as it was sent and will be folded into the
patch that switches to the atomic count so its id will change.

## Running

    ./run-lkmm.sh            # all DREF-*.litmus -> *.out, RESULTS-lkmm.txt
    ./run-lkmm.sh DREF-A1-shrink-list-freeze
    DIR=freeze-order JOBS=8 ./run-lkmm.sh
    ./check-quotes.py --repo <kernel tree>

`run-lkmm.sh` takes `LKMM=<kernel tree>/tools/memory-model` and `HERD7`
and runs `herd7 -conf linux-kernel.cfg` on each test. Every test has an
`Expected:` line in its header, and the summary flags a mismatch.
`DIR` names a subdirectory whose tests are run in place of these, and
`JOBS` how many run at a time. `check-quotes.py` prints every quoted
line that isn't the line with that number in its file at the commit the
test names. Run it on every new state of the series, after the commit
in the tests was moved there.

[`freeze-order/`](freeze-order/) has every test with a freeze or an
unfreeze again, with other orderings for the two.

## Naming

`DREF-<group><n><suffix>-<what>`. A plain name is the series as it is.
Suffix `n` is the same without the smp_rmb(), which must come out
Sometimes to show that the test sees the difference. `a` is the same
without the smp_rmb() and with the `_acquire` operation in place of the
one of the series: the ordering inside the atomic. `f` is the same with
the fully ordered operation, as the series had it at first. `x` is the
same with relaxed decrements in place of the release ones, as the
series had them before: what a relaxed put would allow. `m` is a mutant
of the other side with one ordering or one step taken away, also
Sometimes. `r` is a relaxation that still holds, `c` and `b` are other
ways to write the same place. `w` is the same without the smp_wmb() of
the write to d_seq, and `o` is the place as it was before a change. `l`
is the same with d_lock where the series has none, and `z` and `y` are
the same with a freeze added, in two orders. `p` is the same for a path
that starts at the root, where the walk has the smp_mb() of
`__legitimize_mnt()` behind its get. In group S the plain name is the
code as it is without the series, and `S1z` and `S2z` are the series.

| group | question |
|---|---|
| A | the last dput() without d_lock against somebody who changes what retain_dentry() reads and looks at the count: shrink_dentry_list() into lock_for_kill() (A1, A2), dentry_lru_isolate() (A3) and fuse_dentry_tree_work(), which sets DCACHE_OP_DELETE and leaves a dentry that is in use to its last dput() (A4) |
| B | what a holder read before its dput() against d_delete() by the last other holder |
| K | the kill against dget_not_dead() and its slowpath |
| U | a get against d_delete(): the increment and the cmpxchg after the unfreeze, the slowpath that finds the count unfrozen in the meantime, and the one that waits for d_lock (U1 to U4), a get against d_delete() of a dentry that somebody else holds (U5), and a get against nfs_unlink(), which blocks revalidation under the d_lock it looked at the count under (U6) |
| P | the decrement and the look after it inside a read-side section against the free by call_rcu() |
| L | a decrement under d_lock that has no ordering, against the last dput() |
| D | d_make_discardable() against the last dput() of somebody else: what its caller stored before, and what it stores itself in front of its decrement |
| R | a holder that changes what the lockless retain_dentry() reads and drops its reference, against the last dput() of somebody else: the unhash (R1, R3 to R5) and a bit of d_flags (R2) |
| H | a get that fails against the unhashing of the dentry it failed for |
| M | a rename, which changes d_parent and the hash without touching the count of the dentry it moves: dget_parent() and try_to_unlazy_next() against the old parent that gives up the reference for its child (M1, M2), and the target that it unhashes against the last dput() of somebody else (M3) |
| F | the freeze and the unfreeze: what a freezer reads behind its freeze of something a holder changed before it dropped its reference (F1), the freeze sites that the other groups don't have (F2 to F5), and four shapes that only the full ordering of the two forbids and that no code has (F6 to F9) |
| W | a dput() that leaves a reference in a frozen count and doesn't wait for d_lock, where that reference is what a dget_not_dead() added that still waits: the dput() of that get against dentry_lru_isolate() (W1), against a lock_for_kill() that found the dentry busy (W2) and against fuse_dentry_tree_work() (W3); and a dput() that is done for every frozen count (W4) |
| S | a look at the count behind a store that a lockless get checks, which the lockref orders: afs_rename() without the series takes the target off the hash and then reads d_count() (S1), and the series freezes the count around the look (S1z; S1y is the other order). `__cifs_unlink()` without the series looks at d_count() behind DCACHE_PRIVATE, which an open reads after it took its reference (S2), and the series takes d_lock with d_lock_frozen() for the look (S2z) |

## Encodings

- The count is an `atomic_t`: `D_COUNT_FROZEN` is -128, the sign bit of
  the eight bits used, and `D_COUNT_DEAD` -48. A frozen count with n
  references is -128 + n.
- atomic_long_add_negative_relaxed(1) is `atomic_add_return_relaxed(1)`.
  The memory model has atomic_add_negative_relaxed() as well. It is the
  same operation, and the conditions need the value. The same goes for
  atomic_add_return_acquire() and atomic_long_add_negative_acquire().
  atomic_long_try_cmpxchg_relaxed() is `atomic_cmpxchg_relaxed()`, one
  round of the loop. atomic_long_dec_return_release() and its relaxed,
  `_acquire` and fully ordered forms, atomic_long_fetch_or() and
  atomic_long_fetch_andnot() are themselves, d_mark_dead() is
  `atomic_set()`.
- `flags` is d_flags: 1 is DCACHE_LRU_LIST, 2 DCACHE_REFERENCED. In A4,
  W3, S2 and U6 it is the one bit that the test is about:
  DCACHE_OP_DELETE, DCACHE_PRIVATE and DCACHE_NFSFS_BLOCKED. `seq` is
  d_seq, `hashed` the dentry in its hash chain, `inode` d_inode.
- A region with preemption disabled is rcu_read_lock(): the memory model
  has no preempt_disable(). That such a region holds off the end of a
  grace period is a property of RCU since its flavours were merged in
  v4.20, not of the memory model.
- call_rcu() is a release store, an acquire load and synchronize_rcu()
  in a process of its own, with a filter for the executions in which
  that process starts too early. The freed memory is a store of 99 to
  what the reader reads.
- Registers that are only assigned on one branch start at -9 so that
  "did not run" can't read as a result.

The lockref of the base has no tests: its lockless steps are a cmpxchg
on a 64-bit word of which d_lock is one half, and the memory model has
no accesses of mixed size. Its put has the shape of the series' put
with a relaxed read-modify-write in place of the release one, and the
smp_rmb() of retain_dentry().

## Results

`RESULTS-lkmm.txt` has the result of every test and the `.out` files
what herd7 printed. Every test comes out as its `Expected:` line says.
`S1`, `S2`, `A4m` and `U6m` are afs_rename(), `__cifs_unlink()`,
fuse_dentry_tree_work() and nfs_unlink() as they are without the series,
with the count of the series. Their Sometimes is why the series freezes
there: see the last four items of "What follows".

| Test | Result | Meaning |
|---|---|---|
| `A1-shrink-list-freeze` | Never | shrink_dentry_list() clears DCACHE_LRU_LIST and d_count_freeze_if_zero() finds the dentry busy; the dput() that drops the count to zero can't still read the flag |
| `A1n-shrink-list-freeze-no-rmb` | Sometimes | without the smp_rmb() of retain_dentry() it can: the release orders nothing behind the decrement |
| `A1a-shrink-list-freeze-acquire` | Never | atomic_long_dec_return_acquire() and no smp_rmb(): the acquire orders the read of d_flags as well |
| `A1f-shrink-list-freeze-full` | Never | the same with a fully ordered decrement |
| `A1m-shrink-list-look` | Sometimes | with a look at the count in place of the freeze: a store and a load on each side, and nothing orders them |
| `A1c-shrink-list-cmpxchg` | Sometimes | with a kill by cmpxchg from zero: a cmpxchg that fails gives no ordering |
| `A1b-shrink-list-look-mb` | Sometimes | a look with smp_mb() in front of it isn't enough against the release decrement |
| `A1bf-shrink-list-look-mb-full` | Never | it is against a fully ordered one |
| `A1r-shrink-list-freeze-relaxed` | Never | while the count is frozen nothing has to be ordered, also with a relaxed decrement: the two read-modify-writes are on one word |
| `A2-shrink-list-unfreeze-relaxed` | Never | here the store to d_flags is in front of the freeze, so a relaxed unfreeze doesn't hurt |
| `A3-lru-isolate-unfreeze` | Never | dentry_lru_isolate() freezes, clears DCACHE_LRU_LIST and unfreezes; a dput() that sees the count unfrozen sees the flag cleared |
| `A3n-lru-isolate-no-rmb` | Sometimes | not without the smp_rmb() |
| `A3a-lru-isolate-acquire` | Never | atomic_long_dec_return_acquire() and no smp_rmb() |
| `A3f-lru-isolate-full`, `A3fn-lru-isolate-full-no-rmb` | Never | a fully ordered decrement, with and without the smp_rmb() |
| `A3r-lru-isolate-unfreeze-release` | Never | release ordering is enough for the unfreeze |
| `A3m-lru-isolate-unfreeze-relaxed` | Sometimes | no ordering isn't |
| `A4-tree-work-freeze` | Never | fuse_dentry_tree_work() takes d_lock with d_lock_frozen(), sets DCACHE_OP_DELETE, and `__move_to_shrink_list()` finds the dentry in use, all in front of d_unlock_frozen(); the dput() that drops the last reference sees the flag |
| `A4m-tree-work-look` | Sometimes | without the freeze, as it is without the series: the store and then the look, and nothing orders them |
| `A4mf-tree-work-look-full` | Sometimes | also against a fully ordered decrement: there is no barrier between the store of the flag and the load of the count |
| `A4y-tree-work-store-freeze` | Never | with the look as a freeze behind the store, which is the order of `A1` and of `S2z` |
| `A4l-tree-work-look-lockref` | Never | nor with the reference dropped inside a critical section of d_lock, which is what the cmpxchg of the lockref came to |
| `B1-put-load-buffering`, `B1f-put-load-buffering-full` | Never | a holder's read in front of its release decrement can't return what d_delete() stored after it saw that decrement, nor in front of a fully ordered one |
| `B1x-put-load-buffering-relaxed` | Sometimes | it can in front of a relaxed one |
| `B1a-put-load-buffering-acquire` | Sometimes | and in front of an acquire, which doesn't order what is in front of it |
| `K1-kill-get`, `K1f-kill-get-full` | Never | no reference to a dentry that was killed, and the count ends up as `D_COUNT_DEAD` |
| `K1m-kill-look-get` | Sometimes | with a look in place of the freeze a get slips in between |
| `K2-kill-cas-get`, `K2f-kill-cas-get-full` | Never | the same for the cmpxchg loop that an earlier version of the series had |
| `U1-unfreeze-walk` | Never | a walk that got its reference from a count that d_delete() unfroze sees the new d_seq |
| `U1n-unfreeze-walk-no-rmb` | Sometimes | not without the smp_rmb() of read_seqcount_retry() |
| `U1a-unfreeze-walk-acquire` | Never | no smp_rmb(), atomic_long_add_negative_acquire() and atomic_long_read_acquire() for the second look of the slowpath |
| `U1f-unfreeze-walk-full` | Never | the same with a fully ordered increment |
| `U1r-unfreeze-release-walk` | Never | also with release ordering on the unfreeze |
| `U1m-unfreeze-relaxed-walk` | Sometimes | not with none |
| `U2-unfreeze-relaxed-waiter` | Never | the get that waited for d_lock sees it whatever the unfreeze is |
| `U3-unfrozen-meantime` | Never | the slowpath that finds the count unfrozen without d_lock |
| `U3n-unfrozen-meantime-no-rmb` | Sometimes | not without the smp_rmb() |
| `U3a-unfrozen-meantime-acquire` | Sometimes | nor with an `_acquire` increment in its place: the look that finds the count unfrozen is a plain read |
| `U3aa-unfrozen-meantime-acquire-look` | Never | with atomic_long_read_acquire() for that look |
| `U3f-unfrozen-meantime-full` | Never | a fully ordered increment, and the smp_rmb() |
| `U4-unfreeze-cas-walk` | Never | the cmpxchg loop against d_delete() |
| `U4n-unfreeze-cas-walk-no-rmb` | Sometimes | not without the smp_rmb() |
| `U4a-unfreeze-cas-walk-acquire` | Never | atomic_long_try_cmpxchg_acquire() and no smp_rmb() |
| `U4f-unfreeze-cas-walk-full` | Never | a fully ordered cmpxchg |
| `U5-delete-busy-walk` | Never | d_delete() finds the dentry busy and takes it off the hash under the frozen count. A walk that d_delete() didn't count fails its check of d_seq |
| `U5o-delete-busy-walk-unfrozen` | Sometimes | with the unfreeze in front of `__d_drop()`, as d_delete() had it with a helper that only left a count of one frozen, such a walk takes its reference in between and passes its check. It is as good as the walk that came before d_delete(): the dentry stays positive, and d_delete() went by nothing but that the count wasn't one |
| `U6-unlink-block-walk` | Never | nfs_unlink() freezes, counts one, blocks revalidation and unfreezes; a lookup that left RCU mode and wasn't counted reads d_flags with the block in it |
| `U6n-unlink-block-walk-no-rmb` | Sometimes | not without the smp_rmb() of read_seqcount_retry() between its get and that read |
| `U6m-unlink-look-block-walk` | Sometimes | with a look in place of the freeze, as it is without the series: the get lands between the look and the block. That takes no weak ordering |
| `U6l-unlink-look-block-walk-lockref` | Never | not with the reference taken inside a critical section of d_lock |
| `P1-put-rcu-free` | Never | the dentry isn't freed between the decrement and the look at d_flags |
| `P1m-put-outside-rcu` | Sometimes | it is when the decrement is in front of the read-side section |
| `P2-put-handover` | Never | nor between the region with preemption disabled and spin_lock(), with rcu_read_lock() taken first |
| `P2m-put-handover-gap` | Sometimes | it is with preempt_enable() first |
| `L1-locked-dec-look` | Never | of two decrements, one under d_lock with a look after it and one by dput(), one sees zero |
| `L2-locked-dec-freeze` | Never | the same with the freeze of lock_for_kill() as the look |
| `D1-discard-drop` | Never | d_drop() and then d_make_discardable(), which goes by what its decrement returns and leaves the dentry to the other holder: their last dput() finds it off the hash |
| `D1w-discard-drop-no-wmb` | Never | also without the smp_wmb() of write_seqcount_invalidate(): the decrement is a release, under the lock that the store was under |
| `D1wx-discard-drop-no-wmb-relaxed` | Never | with a relaxed decrement the unlock and the lock of d_lock in between are enough by themselves |
| `D2-discard-flags` | Never | the store that clears DCACHE_PERSISTENT is in front of the release decrement under the same lock, and the last dput() sees it |
| `D2x-discard-flags-relaxed` | Sometimes | not with a relaxed decrement: it can read the old d_flags. That was fine for a bit that the lockless retain_dentry() doesn't look at |
| `D2f-discard-flags-full` | Never | a fully ordered decrement orders the store |
| `D2o-discard-flags-freeze` | Never | and so did d_make_discardable() as it was before, with atomic_long_dec() and the freeze of lock_for_kill() |
| `R1-drop-dput` | Never | d_drop() and dput() by one holder, the last dput() by another: it finds the dentry off the hash |
| `R1w-drop-dput-no-wmb` | Never | also without the smp_wmb() of write_seqcount_invalidate(): the release decrement orders the store under d_lock before it |
| `R1wx-drop-dput-no-wmb-relaxed` | Sometimes | not with a relaxed decrement: nothing else orders a store under d_lock before a relaxed decrement that comes after the unlock |
| `R1wf-drop-dput-no-wmb-full` | Never | a fully ordered one does |
| `R2-dontcache-dput` | Never | the same for a store with no smp_wmb() behind it: d_mark_dontcache() by a holder who drops its reference afterwards. The last dput() of somebody else sees DCACHE_DONTCACHE |
| `R2x-dontcache-dput-relaxed` | Sometimes | not with a relaxed decrement: it can miss the bit and keep the dentry, as it does when it comes before d_mark_dontcache() |
| `R3-drop-dput-chain` | Never | `R1` with the dput() of a third holder in between: the read-modify-writes of the count pass the ordering on |
| `R3w-drop-dput-chain-no-wmb` | Never | also without the smp_wmb() |
| `R3wx-drop-dput-chain-no-wmb-relaxed` | Sometimes | not with relaxed decrements and without the smp_wmb() |
| `R4-drop-dput-chain2` | Never | with two holders in between |
| `R5-drop-dput-chain-get` | Never | with a get and a put of somebody else in between |
| `H1-dead-unhashed` | Never | a get that failed after it took d_lock finds the dentry off the hash |
| `H1m-dead-lockless` | Sometimes | one that read the dead count without the lock can find it again |
| `M1-move-dget-parent` | Never | `__d_move()` takes the last child out of a directory and d_del_child() drops the directory's reference for it; a dget_parent() of that child whose get of the old parent comes after that decrement doesn't pass its check of d_seq |
| `M1n-move-dget-parent-no-rmb` | Sometimes | it does without the smp_rmb() of read_seqcount_retry() |
| `M1w-move-dget-parent-no-wmb` | Sometimes | and without the smp_wmb() of write_seqcount_begin(): nothing else orders the store to d_seq before a plain atomic_long_dec() |
| `M2-move-unlazy-next` | Never | the same for try_to_unlazy_next(), which takes the directory and then the child and checks the child's d_seq behind both |
| `M3-move-target-dput` | Never | `R1` for the target of a rename: `__d_move()` unhashes it, whoever renamed drops its reference, and the last dput() of somebody else finds the target off the hash |
| `M3x-move-target-dput-relaxed` | Never | also with relaxed decrements: the store has the smp_wmb() of write_seqcount_end() behind it |
| `F1-freeze-handover` | Never | a holder changes something of the dentry without d_lock and drops the last reference; a shrinker that freezes the count, finds zero and marks the dentry dead reads the change |
| `F1x-freeze-handover-relaxed` | Sometimes | not with a relaxed decrement: nothing orders the holder's store before it |
| `F1l-freeze-handover-locked` | Never | with the change under d_lock the lock orders it, and the freeze only has to see the decrement |
| `F2-delete-busy-dput`, `F2m-delete-busy-dput-relaxed` | Never | d_delete() finds the dentry busy and takes it off the hash under the frozen count; the last dput() of the other holder finds it off the hash, also with a relaxed unfreeze: it can only come behind the release decrement of d_delete()'s caller |
| `F3-freeze-busy-get` | Never | d_count_freeze_if_zero() finds a reference and unfreezes; a get against it has its reference and the count ends at two |
| `F4-kill-dance-get` | Never | lock_for_kill() without i_lock: it freezes at zero, unfreezes, takes both locks and freezes again; an increment that landed on the frozen count is a reference, and the second freeze finds it |
| `F5-lru-isolate-chain` | Never | `A3` with the get and the put of somebody else between the unfreeze and the last dput() |
| `F5m-lru-isolate-chain-relaxed` | Sometimes | not with a relaxed unfreeze |
| `F6-freeze-store-buffering` | Never | a shape no code has: somebody stores, has a full barrier and finds the count not frozen, and the freezer doesn't see the store. The fully ordered freeze forbids it, an acquire wouldn't |
| `F7-frozen-old-flags` | Never | the programs of `A1`: a decrement that returns the frozen bit doesn't read d_flags as they were in front of the freeze. Nothing relies on it: with the frozen bit fast_dput() takes d_lock |
| `F8-dead-old-count` | Never | a shape no code has: somebody sees the dentry unhashed by the kill and then, with a plain load, the count as it was before the freeze |
| `F9-unfreeze-store-buffering` | Never | a shape no code has: store buffering behind the unfreeze. The fully ordered unfreeze forbids it, a release wouldn't |
| `S1-drop-look-walk` | Sometimes | afs_rename() as it is without the series, with the atomic count: d_drop() of the target and then a look at d_count() without d_lock. A walk in RCU mode takes a reference that the look doesn't see and passes its check of d_seq |
| `S1f-drop-look-walk-full` | Sometimes | also with a fully ordered increment: there is no barrier between the stores of d_drop() and the load of the count |
| `S1b-drop-look-walk-mb` | Sometimes | and with smp_mb() in front of the look: the relaxed increment has none in front of the read of d_seq |
| `S1bf-drop-look-walk-mb-full` | Never | not with both |
| `S1l-drop-look-walk-lockref` | Never | nor with the reference taken inside a critical section of d_lock, which is what the cmpxchg of the lockref came to |
| `S1z-freeze-drop-walk` | Never | afs_rename() as the series has it: a freeze in place of the look, in the order of afs_unlink(): freeze, unhash, unfreeze |
| `S1zm-freeze-drop-walk-relaxed` | Sometimes | which needs the ordering of the unfreeze |
| `S1y-drop-freeze-walk` | Never | and in the other order: unhash, freeze, unfreeze |
| `S1ym-drop-freeze-walk-relaxed` | Never | where the fully ordered freeze is enough by itself |
| `S2-block-look-open` | Sometimes | `__cifs_unlink()` as it is without the series, with the atomic count: DCACHE_PRIVATE is set under d_lock and a look at d_count() under d_lock follows. An open that leaves RCU mode takes a reference that the look doesn't see and reads d_flags without the flag |
| `S2p-block-look-open-mnt-mb` | Sometimes | also for a path that starts at the root, where the open has the smp_mb() of `__legitimize_mnt()` behind its get |
| `S2b-block-look-open-mb` | Sometimes | and with smp_mb__after_spinlock() in front of the look |
| `S2bf-block-look-open-mb-full` | Never | not with a full barrier on both sides |
| `S2l-block-look-open-lockref` | Never | nor with the reference taken inside a critical section of d_lock |
| `S2z-block-freeze-open` | Never | `__cifs_unlink()` as the series has it: d_lock_frozen() in place of spin_lock() for the look |
| `W1-lru-isolate-waiter` | Never | dentry_lru_isolate() freezes the count at one and takes the dentry off the LRU, a get adds to the frozen count and waits, and the dput() of the holder leaves that increment in the count and is done. The dput() of the get that waited drops the last reference and sees the dentry off the LRU |
| `W1n-lru-isolate-waiter-no-rmb` | Sometimes | not without the smp_rmb() of retain_dentry() |
| `W1m-lru-isolate-waiter-relaxed` | Sometimes | nor with a relaxed unfreeze |
| `W2-shrink-list-waiter` | Never | the same against shrink_dentry_list(), where lock_for_kill() finds the dentry busy and unfreezes: there the store to d_flags comes before the freeze |
| `W3-tree-work-waiter` | Never | the same against fuse_dentry_tree_work(): its look counts the get that waits as a reference and leaves the dentry alone, and the dput() of that get sees DCACHE_OP_DELETE |
| `W4-lru-isolate-no-wait` | Sometimes | a dput() that is done for every frozen count, also for one that it took to zero: nobody looks at the dentry that dentry_lru_isolate() took off the LRU. That takes no weak ordering |

## What follows

- The freeze, the unfreeze, the get and the put are read-modify-writes
  of one word, so they come one after the other whatever their ordering
  is. A get or a put comes before the freeze and is seen by it, or sees
  the frozen count, or reads the count after the unfreeze wrote it. Only
  the last case needs an ordering, for what it reads next.
- The relaxed get and the release put need the smp_rmb() in front of
  what they read next (A1n, A3n, U1n, U3n, U4n): a release orders what
  comes before the decrement, not what comes after it. With the
  smp_rmb() they are as good as the fully ordered ones for everything
  the dcache does with them.
- The ordering can sit in the atomic instead of in an smp_rmb(): an
  `_acquire` decrement (A1a, A3a), an `_acquire` increment or cmpxchg
  (U1a, U4a). For the increment that isn't all: its slowpath finds the
  count unfrozen with a second, plain look, and that look has to be an
  acquire as well (U3a, U3aa). The two smp_rmb() are mainline's, the one
  of retain_dentry() since 360f54796ed6 and the one inside
  read_seqcount_retry(). The series relies on them and adds none.
- Against the put of the series only a read-modify-write of the count
  works on the side that changes d_flags. A look at the count doesn't
  (A1m), a cmpxchg that fails doesn't (A1c), and a look behind an
  smp_mb() doesn't either (A1b): the smp_rmb() of the put orders its
  read of the count before its read of d_flags, not its write of the
  count, and the release orders neither. The series relies on that:
  every place that changes what the lockless retain_dentry() reads for a
  dentry that may be busy freezes.
- d_count_unfreeze() has to be ordered like an unlock, as its comment
  says. atomic_long_fetch_andnot() is more than that: release ordering
  is enough (A3r, U1r), no ordering isn't (A3m, U1m), also through the
  gets and puts of others (F5, F5m).
- The freeze has to be one read-modify-write of the count, and what the
  freezer reads behind it has to be ordered behind its read of the
  count: a holder may have changed something without d_lock before it
  dropped its reference, and the release of its decrement is only half
  of what lets a freezer see that (F1, F1x). All that fs/dcache.c reads
  behind a freeze is stored under d_lock, where nothing is needed
  (F1l). The other freeze sites need nothing of the freeze but the
  atomicity (F2 to F4).
- d_delete() keeps the count frozen while it turns the dentry negative,
  and also while it takes a dentry that somebody else holds off the
  hash: d_lock_frozen() and d_unlock_frozen() are its lock and its
  unlock. The second isn't needed. With the unfreeze in front of
  `__d_drop()` a walk can take its reference in between and pass its
  check of d_seq (U5o), which it can't under the frozen count (U5). But
  d_delete() doesn't look at the count again, the dentry stays
  positive, and the last dput() finds it off the hash either way (F2).
- A dput() that finds the count frozen only waits for d_lock if it
  dropped the last reference. One that left a reference in the count
  reads nothing behind its decrement so nothing has to be ordered for
  it. What it skipped is left to the dput() that drops that reference.
  That dput() either finds the count still frozen and waits for d_lock
  or it reads the count after the unfreeze wrote it. The reference can
  be what a dget_not_dead() added while the count was frozen. That get
  only gets past its slowpath once the count is unfrozen, with d_lock
  or without it. So its dput() reads the count after the unfreeze
  wrote it (W1, W2, W3) and needs the smp_rmb() and the ordering of
  the unfreeze as the dput() of A3 does (W1n, W1m). The dput() that
  takes a frozen count to zero has to wait, because there is nobody
  else left to look at the dentry (W4).
- The freeze and the unfreeze are fully ordered. That is more than any
  test that stands for a place in the code needs: with an acquire
  freeze and a release unfreeze each of them comes out the same. What
  the full ordering forbids beyond that are shapes that no code has (F6
  to F9). [`freeze-order/`](freeze-order/) has every test with a freeze
  or an unfreeze again with four other pairs of orderings.
- The plain store of d_mark_dead() is fine: whoever reads the count
  without d_lock only acts on its sign, and the gets that act on more
  take d_lock (K1, K2).
- The slowpath that takes d_lock for a dead count is what lets a lookup
  try again (H1).
- d_make_discardable() can go by what its decrement returns and leave a
  dentry to whoever else holds it. What its caller took off the hash
  before is seen by the last dput() of that holder (D1, D1w), also with
  a relaxed decrement, because of d_lock (D1wx). What it stores itself
  in front of its release decrement is seen as well (D2). With a relaxed
  decrement that store could be missed (D2x).
- A holder that changes what the lockless retain_dentry() reads and
  drops its reference has the change seen by the last dput() of
  somebody else because its decrement is a release: the unhash, also
  without the smp_wmb() of the write to d_seq that follows it (R1, R1w),
  also through the gets and puts of others (R3 to R5, R3w), and the bit
  that d_mark_dontcache() sets, which has no smp_wmb() behind it (R2).
  The lockref needed no barrier for that, the word did it. With a
  relaxed decrement the unhash would rely on the smp_wmb() (R1wx, R3wx)
  and the bit could be missed (R2x).
- The release put forbids that a holder reads, in front of its dput(),
  what d_delete() stored after it saw that the holder was gone (B1),
  which is why a reference count is usually dropped with release
  ordering. A relaxed put allows it in the memory model (B1x), and so
  does mainline's lockref_put_return() with its relaxed cmpxchg. No CPU
  does it: a store isn't visible to others before the earlier loads of
  its CPU are done.
- A rename doesn't touch the count of the dentry it moves. What ties it
  to a get that doesn't wait for d_lock anymore is d_seq, and where it
  takes the last child out of a directory the count of that directory.
  A get of the old parent that comes after d_del_child()'s decrement
  can't pass the check of d_seq behind it, in dget_parent() (M1) and in
  try_to_unlazy_next() (M2). That is the seqcount's own two barriers,
  the smp_wmb() of write_seqcount_begin() and the smp_rmb() of
  read_seqcount_retry() (M1w, M1n). The target that a rename unhashes
  is seen as unhashed by the last dput() of another holder as the
  dentry of a d_drop() is (M3, M3x). The rest of rename and
  d_splice_alias() is in [`../../tree/`](../../tree/).
- A look at the count isn't what it is with the lockref, also not
  behind a store that a lockless get checks. Without the series
  afs_rename() takes the target off the hash, which writes d_seq, and
  then reads d_count() without d_lock to see whether somebody else uses
  the target. With the lockref a walk in RCU mode either has its
  reference counted by that look or fails its check of d_seq, because
  its cmpxchg only goes through while d_lock is free (S1l). With the
  count in a word of its own the two could miss each other (S1):
  afs_rename() stores and then loads the count, the walk stores the
  count and then loads d_seq, and nothing orders a store before a later
  load on either side. That doesn't take a weakly ordered CPU: the
  stores of d_drop() can sit in a store buffer while the load of the
  count runs. Under sequential consistency the look is still exact, so
  no interleaving shows it. One full barrier doesn't close it (S1f,
  S1b). A freeze around the look does, in either order (S1z, S1y): the
  look is a read-modify-write of the count then. So the series makes
  afs_rename() take d_lock with d_lock_frozen(), which returns the
  count, as afs_unlink() does (S1z).
- `__cifs_unlink()` is the same case in another place. It blocks opens
  with DCACHE_PRIVATE and then looks at the count to decide on a silly
  rename, and an open takes its reference and then reads the flag. With
  the lockref one of the two saw the other (S2l). With the atomic count
  both could miss each other (S2), also for a path from the root, where
  the open has a full barrier behind its get (S2p). So the series takes
  d_lock with d_lock_frozen() for the look (S2z).
- nfs_unlink() and nfs_rename() look first and then block revalidation,
  under one d_lock. A lookup that left RCU mode takes its reference
  without d_lock and then reads the block. With the lockref that
  reference came before the look or after the unlock (U6l). With the
  atomic count it lands between the look and the block, which takes no
  weak ordering (U6m). So the freeze is at the look and is held across
  the block (U6), as d_delete() holds it while it turns a dentry
  negative. What orders the read of the flag behind the get is the
  smp_rmb() of the check of d_seq that lies in between (U6n).
- fuse_dentry_tree_work() sets DCACHE_OP_DELETE on a dentry that is in
  use and leaves it to the last dput(), which reads d_flags without
  d_lock. That is the case of A1 and A3 with another bit: without a
  read-modify-write of the count on the side that stores, the store and
  the look aren't ordered (A4m), also against a fully ordered decrement
  (A4mf). The series has the store and the look between d_lock_frozen()
  and d_unlock_frozen() (A4). The look is d_idle(), which leaves the
  frozen bit out. A freeze as the look behind the store would do as
  well (A4y).
