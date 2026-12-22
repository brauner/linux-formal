# The reference count of a dentry in a lockref

Status: mainline. The model follows Linus' tree at 64d0b2eb8742
(v7.4-769), which the series of [`../atomic-count/`](../atomic-count/)
is based on.

A dentry counts its references in `d_lockref`: an int that shares a
64-bit word with d_lock. The count changes with d_lock held, or without
it by a cmpxchg on the whole word that only goes through while the lock
is free. lockref_get(), lockref_get_not_dead() and
lockref_get_not_zero() fall back to taking the lock,
lockref_put_return() gives up and fast_dput() takes the lock itself. So
whoever holds d_lock has a count that holds still, and everything in the
dcache that looks at the count and then acts on it relies on that:

- lock_for_kill() finds the count at zero and dentry_kill() marks the
  dentry dead (`__LOCKREF_DEAD_VAL`, -128), all under one d_lock;
- dentry_lru_isolate() takes a busy dentry off the LRU, and the last
  dput() of it puts it back;
- d_delete() turns a dentry negative if its caller holds the only
  reference;
- afs_unlink() unhashes a dentry if its caller holds the only reference.

The count is 32 bits wide and nothing stops it from wrapping: it can be
made to wrap by holding enough references. After 2^32 of them it is zero
again and the dentry is killed with all of them held.

This is the base that [`../atomic-count/`](../atomic-count/) is compared
with. The two models are written over the same world and check the same
properties, see [`../README.md`](../README.md).

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/) | the count and d_lock with every way a reference is taken and dropped, the kill, the LRU and the shrink lists, d_delete(), d_drop(), afs_unlink(), the alias list, a stashed dentry, DCACHE_NORCU, and the count scaled to three bits so that it wraps |

There are no litmus tests for the base. Its lockless steps are a cmpxchg
on a 64-bit word and a spinlock that is half of that word, and the Linux
kernel memory model has no accesses of mixed size. What the base needs
from memory ordering is the smp_rmb() of retain_dentry() after the
relaxed cmpxchg of lockref_put_return() and the one of
read_seqcount_retry() after the relaxed cmpxchg of
lockref_get_not_dead(). The litmus tests of the series have those two
shapes with the freeze in the place of d_lock: `DREF-A1` and `DREF-A3`
for the put, where nothing is in front of the release decrement for it
to order, and `DREF-U4` for the get, in
[`../atomic-count/litmus/`](../atomic-count/litmus/).

## What is modelled

- One dentry: hashed or not, positive or not (and with that on the alias
  list of its inode), on the LRU, on somebody's shrink list or on
  neither (DCACHE_LRU_LIST, DCACHE_SHRINK_LIST), DCACHE_REFERENCED,
  d_seq, DCACHE_DENTRY_KILLED, DCACHE_NORCU, whether the stashed pointer
  of fs/libfs.c points at it, and whether it is worth keeping when it
  goes idle (DCACHE_OP_DELETE with a `->d_delete()` that says no, or
  DCACHE_DONTCACHE).
- d_lock and i_lock of its inode, with the trylock of lock_for_kill()
  and of the LRU walk.
- Its memory: call_rcu() and the grace period, which waits for whoever
  was inside a read-side section when the dentry was freed; the free at
  once of a DCACHE_NORCU dentry.
- Up to six tasks. Each is one of: an RCU path walk that legitimizes
  the dentry and checks d_seq; `__d_lookup()` under d_lock;
  `__d_alloc_parallel()` looking in the hash, with its retry; a holder
  that clones its reference and drops it; a holder that drops it;
  d_delete(); afs_unlink(); d_drop(); the LRU walk with
  dentry_lru_isolate() and shrink_dentry_list(), twice; a d_walk() with
  select_collect(), select_collect2() and shrink_dentry_list();
  d_find_any_alias() and d_find_alias() with dget_alias_ilocked() and
  its rule for DCACHE_NORCU; a plain dget() under i_lock as ceph's
  d_find_primary() has it; d_prune_aliases(); stashed_dentry_get();
  dget_parent() with the dentry as the parent; the reference a directory
  holds for having children going away with the last child;
  d_make_discardable(); a dput() for a reference that nobody holds, and
  a holder that calls dput() twice.
- dput() in all its parts: lockref_put_return() under rcu_read_lock(),
  the lockless retain_dentry() with its two reads, the locked part,
  retain_dentry() under the lock, lock_for_kill() with the i_lock dance,
  dentry_kill(), dentry_unlist(), dentry_free(), and a dentry that is
  killed while it sits on a shrink list and is freed by the list's
  owner.

## What is left out, and why

- A reference to a DCACHE_NORCU dentry from zero. Nothing in the model
  finds such a dentry without a reference but the alias list of its
  inode. The code needs d5ede7446231 ("fs: don't let a pseudo dentry
  become a mountpoint") for that, which the tree at 64d0b2eb8742 has:
  the path walk takes its reference to a mountpoint without holding
  one, with lockref_get_not_dead() here and with dget_not_dead() in the
  series.
- More than one dentry. This model has a single dentry. A parent and
  its children are in [`../tree/`](../tree/), for this count and for
  the atomic one, with d_move(), d_exchange(), d_splice_alias(), the
  second half of dget_parent(), the in-lookup hash of
  `__d_alloc_parallel()` and d_wait_lookup(). What this model has of
  them is what children do to their parent: "the last child goes" drops
  a reference of the dentry under its d_lock, and dget_parent() comes
  for it without a reference.
- The lockref without CONFIG_ARCH_USE_CMPXCHG_LOCKREF: then every step
  on the count takes d_lock, which is the model with nothing lockless
  left.
- Memory ordering, but for three things. `PUT_ORDER` lets the look of a
  dput() at d_flags come before the relaxed cmpxchg of
  lockref_put_return(), as long as nothing writes the word in between,
  which is what the smp_rmb() of retain_dentry() leaves. `GET_ORDER`
  does the same for a get and the check of d_seq behind it. And `SB`
  adds a store buffer for the two d_flags bits that the lockless
  retain_dentry() reads. The base passes with all three.
- The size of the count other than by scaling it down. The wrap is shown
  with three bits; the model doesn't say how 2^32 references are got.

## Results

Every configuration comes out as expected, see
[`tla/RESULTS.txt`](tla/RESULTS.txt), the traces in
[`tla/traces/`](tla/traces/) and the shared tables in
[`../README.md`](../README.md). In short:

- with every protection on all properties hold in all layouts, in every
  mix of two and of three of the eighteen kinds of tasks and of four of
  six, with a store buffer for d_flags, and every task gets through
  under weak fairness, also a lookup that has priority over whoever
  kills the dentry;
- every protection the model has a switch for is needed: with one off
  TLC finds the trace it prevents. That includes the two smp_rmb()
  behind the relaxed cmpxchgs of the lockref: the one of
  retain_dentry() behind lockref_put_return() (`no_put_rmb`) and the
  one of read_seqcount_retry() behind lockref_get_not_dead()
  (`no_get_rmb`);
- when a get of a dentry that was found in the hash fails the dentry is
  off the hash. lockref_get_not_dead() only fails on a count it read
  with d_lock free, and the dentry is unhashed under the d_lock it is
  marked dead under;
- the count wraps. With three bits the fourth reference makes it
  negative (`wrap_count`), the sixth makes it the dead value while six
  references are held (`wrap_dead`), and the eighth makes it zero: the
  LRU walk puts the dentry on its shrink list and kills it with eight
  references held (`wrap_kill`);
- nothing breaks when d_delete() is called for a DCACHE_NORCU dentry or
  when afs_unlink() meets a plain dget() under i_lock. Both matter for
  the atomic count;
- a dput() for a reference that nobody holds is warned about and
  changes nothing as long as nobody takes a reference before it has
  d_lock. lockref_put_return() refuses a count of zero, and fast_dput()
  takes d_lock and warns if the count is still zero or dead (`imb_lru`,
  `imb_lru_twice`, `imb_dead`). A reference that was taken between the
  two is in the count by then, and the dput() takes it without a
  warning. The task that took it holds a dentry with a count of zero
  (`imb_c_walk`, `imb_c_lookup`: `HeldCounted`), a kill takes the dentry
  from under it (`imb_c_kill`: `NoRefOnDead`), and its own dput() is the
  one that is warned about (`imb_d_walk`: `NoBalancedWarn`). The count
  is right at the end (`imb_d_count`). A dput() like that can't be told
  from a balanced one while another task holds a reference
  (`imb_theft`);
- no bug other than the wrap.

## Running it

    ln -s "$(git rev-parse --show-toplevel)/tools/tla2tools.jar" tla/
    cd tla && ./gen-cfgs.py && JOBS=2 ./check-all.sh 4
    ./collect-traces.sh

See [`tla/README.md`](tla/README.md).
