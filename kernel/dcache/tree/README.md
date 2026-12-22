# The reference count in a tree of dentries

Status: proposed. With `COUNT = "atomic"` the model follows the series
"dcache: scale the reference count", 64d0b2eb8742..751c20aab986, whose
last 19 patches are the count, with 9939985545d4 ("dcache: only wait in
dput() for the last reference") and 92389007fe2d ("dcache: don't warn
about DCACHE_NORCU in d_lock_frozen()") on top of it. With `COUNT =
"lockref"` it follows Linus' tree at 64d0b2eb8742 (v7.4-769), which the
series is based on and where the count is in a lockref. Note that
9939985545d4 and 92389007fe2d aren't part of the series as it was sent
and will be folded into it so their ids will change.

[`../lockref-count/`](../lockref-count/) and
[`../atomic-count/`](../atomic-count/) have one dentry. This model has a
tree of them, far enough for rename and d_splice_alias(): a root, two
directories, a dentry in each and a child of the dentry that moves. It
is one module for both counts. Everything that isn't a step on the count
is the same text, and every scenario runs twice.

What the code does. A dentry doesn't hold a reference on its parent. A
parent holds one reference for as long as its list of children isn't
empty: d_add_child() takes it with the first child and d_del_child()
drops it with the last, both with d_lock of the parent held.
`__d_move()` takes d_lock of the old parent, of the new parent, of the
dentry and of the target, writes d_seq of the dentry and of the target
around everything it changes, and changes d_parent, the name, the hash
and the two lists of children. It doesn't touch the count of the dentry
or of the target. It changes the count of a parent when the dentry was
the last child of the old one or is the first of the new one. Whoever
calls it holds the dentry, the target and both parents. d_splice_alias()
finds the alias of a directory inode under i_lock, takes a reference to
it, and under rename_lock takes one to its parent and moves it to the
dentry of the lookup. dentry_kill() takes a dead dentry off its parent's
list under the parent's d_lock and hands the parent to its caller when
that left it idle.

The question this model is for: what did the lockref give all of this
by having d_lock in the word of the count, and what gives it with the
atomic count. With the lockref no reference to a dentry is taken or
dropped while somebody holds its d_lock: lockref_get_not_dead() and
lockref_put_return() wait. So nothing got in between the steps of
`__d_move()`, or between a look at a count with d_lock held and what
followed. With the atomic count a get and a put go through at any time,
unless the count is frozen.

## A get or a put in the middle of a rename

`__d_move()` doesn't freeze anything. So with the atomic count every
lockless get and put of one of its four dentries can land in the middle
of it. The table has all of them, what each reads next and what catches
the middle state. The last column names the configurations in
[`tla/`](tla/): `witness_*` reach the case (`at_` for the atomic count,
with the lockref the same configuration passes, which says that the
case isn't reached there), `no_*` take the check away.

| Who | With the lockref | With the atomic count | Reads next | What catches the middle | Configurations |
|---|---|---|---|---|---|
| the path walk that leaves RCU mode with the dentry it found: `__legitimize_path()`, try_to_unlazy_next() for the child, the lookup in the hash of `__d_alloc_parallel()` | lockref_get_not_dead() waits for d_lock of the dentry, so the reference is taken after the move | dget_not_dead() takes it in the middle | d_seq of that dentry | read_seqcount_retry(): d_seq is odd from write_seqcount_begin() to write_seqcount_end() and has changed afterwards. The walk drops the reference | `witness_get_mid_child`, `_into`, `_par`, `_splice`; `no_walk_seq*`, `no_move_seq_*`: `WalkRight` |
| try_to_unlazy_next() for the directory the walk stands in, try_to_unlazy() | waits for d_lock of the directory, which `__d_move()` holds while a child leaves or arrives | in the middle | nothing of the directory. Then the get of the child and the child's d_seq | nothing is needed for the directory: a rename of a child changes its list of children and its count, and a walk reads neither. If the child is the one that moves, its d_seq says so, and the check is behind both gets (`DREF-M2`) | `witness_get_mid_dir`, `_none` |
| the same, with the directory itself being moved | waits | in the middle | the child's d_seq | nothing is needed: lookup_fast() checked the directory's d_seq before, and a rename after that check is a rename after the lookup | `fixed_dir_move_walk`, `fixed_dir_xchg_walk`, `fixed_dir_splice_walk` |
| dget_parent(), first half | lockref_get_not_zero() of what d_parent pointed to waits for d_lock of that parent | dget_not_dead() takes it in the middle, also from zero: an old parent that has lost its last child and every holder | d_seq of the child | read_seqcount_retry() of the child, then dput() of the wrong parent, which can be its last one (`DREF-M1`) | `witness_get_mid_parent`; `no_parent_seq*`, `no_move_seq_parent`: `ParentRight` |
| dget_parent(), second half | starts when the rename is over: the dput() of the first half waited for d_lock of the old parent | starts in the middle: it reads d_parent before `__d_move()` changed it and then waits for the lock of the old parent | d_parent again, with the parent's d_lock held | the second look under the lock. See below | `witness_parent_stale`; `no_parent_recheck*` |
| dput() of the dentry, the target or a directory by somebody else; the dput() of a walk or of dget_parent() that failed its check | lockref_put_return() doesn't go through while d_lock is held: the put waits | the decrement lands in the middle | nothing: it isn't the last reference, whoever moves holds all four dentries | nothing is needed, because of those references. d_splice_alias() takes the one to the old parent for that | `witness_put_mid*`; `MoveHeld`; `no_move_pin*` |
| d_del_child() of `__d_move()` and of dentry_kill(): the parent's count drops with d_lock of the parent held | nothing else changes the count meanwhile | gets and puts of the parent go on | dentry_kill(): the count of the parent, to see whether it is idle now | the look is behind the decrement, so of two decrements one sees zero (`DREF-L1`). `__d_move()` only warns, and the reference of its caller keeps the count above zero | `no_parent_look*`: `NotLost`, `Reaped` with the atomic count, passes with the lockref |
| a parent that dentry_kill() handed up, until lock_for_kill() or retain_dentry() | its count can't change: d_lock is held from the look to the kill | a walk takes a reference in between | - | d_count_freeze_if_zero() in lock_for_kill(), as for any dentry | `no_kill_freeze_up`: `NoRefOnDead` |
| d_splice_alias(): the reference to the alias under i_lock | lockref_get() waits for d_lock of the alias | dget_alias_ilocked() goes through while somebody holds that lock | d_parent of the alias, with rename_lock held for writing | rename_lock: whatever moves the alias holds it. A frozen count makes the get wait for d_lock, and i_lock keeps the alias from being killed (`AliasGet`) | `fixed_splice_lru`, `witness_kill_refused_dance`; `no_splice_ref*` |
| d_splice_alias(): dget() of the old parent | lockref_get() waits for d_lock of the parent | goes through | nothing | nothing is needed: the alias is held and on that parent's list, so the parent is alive (`ParentAlive`) | `fixed_splice_*` |
| a walk that leaves RCU mode with the target of afs_rename(), which takes the target off the hash and has to know whether somebody else holds it | lockref_get_not_dead() only goes through while d_lock is free. So afs_rename() can call d_drop() and then look at d_count() without d_lock: a reference taken in front of d_drop() is counted by the look, and behind it the walk sees the new d_seq | dget_not_dead() goes through at any time. A look behind d_drop() and the walk's check could both miss the other | d_seq of the target | afs_rename() freezes: it takes d_lock with d_lock_frozen(), which returns the count, unhashes, and unfreezes and unlocks with d_unlock_frozen(). An increment in front of the freeze is counted, and one that lands on the frozen count or comes behind the unfreeze sees the new d_seq (`DREF-S1z`; the plain look is `DREF-S1`) | none: the plain look is store buffering, and under sequential consistency it is exact. It is in the litmus tests of [`../atomic-count/litmus/`](../atomic-count/litmus/) |
| a lookup that leaves RCU mode with the target of nfs_rename(), which blocks revalidation of the target if nobody else holds it | lockref_get_not_dead() only goes through while d_lock is free. So nfs_rename() can look at d_count() and then block revalidation under one d_lock: a reference is taken in front of the look and counted, or behind the unlock, where the lookup finds the block | dget_not_dead() goes through at any time, also between the look and the block | d_flags of the target, in ->d_revalidate() | nfs_rename() freezes: d_lock_frozen() is its look, and d_unlock_frozen() comes behind block_revalidate(). An increment in front of the freeze is counted, and one that lands on the frozen count or comes behind the unfreeze reads the block (`DREF-U6`; the plain look is `DREF-U6m`) | none: no model has the block. The plain look fails in an interleaving, the one of afs_unlink() without its freeze in [`../atomic-count/`](../atomic-count/) |

The last two rows aren't `__d_move()`. They are what afs_rename() and
nfs_rename() do with their target before anything is moved, and they
are the two rows where the series had to add the check. For
afs_rename() no interleaving shows what a plain look misses, only a
store buffer does. For nfs_rename() an interleaving does.

The gets that have no check behind them and need none aren't in the way
of a rename. They are in
[`../atomic-count/`](../atomic-count/README.md): stashed_dentry_get()
and stash_dentry() take a dentry that is never hashed, moved or frozen
for anything but its kill. dget_alias_ilocked() is called with i_lock
held, which keeps the dentry an alias and alive, and its callers read
nothing else without a lock. ceph's `__dcache_find_get_entry()` hands
the dentry to a caller that looks again under d_lock. And the look of
dget_not_dead_slowpath() that finds the count unfrozen in the meantime
is followed by whatever its caller does next, which is one of the rows
above.

### The second half of dget_parent()

This is the one place where the lockref carried something by waiting
that a check in the code carries alone now.

    seq = raw_seqcount_begin(&dentry->d_seq);
    ret = READ_ONCE(dentry->d_parent);
    gotref = dget_not_dead(ret);
    rcu_read_unlock();
    if (likely(gotref)) {
            if (!read_seqcount_retry(&dentry->d_seq, seq))
                    return ret;
            dput(ret);
    }
    repeat:
    rcu_read_lock();
    ret = dentry->d_parent;
    spin_lock(&ret->d_lock);
    if (unlikely(ret != dentry->d_parent)) {
            spin_unlock(&ret->d_lock);
            rcu_read_unlock();
            goto repeat;
    }

The second half is reached when the check of d_seq failed, which is
when a rename of the dentry has started. With the lockref it is only
reached when that rename is over. `__d_move()` holds d_lock of the old
parent from before write_seqcount_begin() until after everything is
changed, and both the lockref_get_not_zero() and the dput() of the first
half wait for that lock when it is held. So `ret = dentry->d_parent`
reads the new parent, and the comparison under the lock only fails when
a second rename comes in between. With the atomic count neither the get
nor the dput() waits. The second half reads d_parent while `__d_move()`
is between write_seqcount_begin() and the store to d_parent, waits for
d_lock of the old parent, and then holds the lock of a dentry that
isn't the parent anymore. The comparison under the lock catches it.

With that comparison taken out one rename is enough with the atomic
count (`at_no_parent_recheck`):

    traces/at_no_parent_recheck.txt: T1 renames A from P to Q, T2 holds
    A and calls dget_parent(A)

     1-6   T1  rename_lock, d_lock of Q, of P, of A and of B
     7     T2  reads d_seq of A: 0
     8     T1  write_seqcount_begin(): d_seq of A is 1
     9-10  T2  reads d_parent, P, and takes a reference to P while T1
               holds d_lock of P
    11     T2  d_seq has changed
    12     T2  dput(P), while T1 still holds d_lock of P
    13     T2  the second half: reads d_parent, which is still P
    14-19  T1  d_parent of A is Q, A leaves the list of P and goes on
               the one of Q, the rest of __d_move(), the four unlocks
    20     T2  has d_lock of P
    21-22  T2  no second look: takes a reference to P and returns it.
               The parent of A is Q

With the lockref the same configuration passes
(`lr_no_parent_recheck`, 697 states): the stale parent is
never read (`lr_witness_parent_stale` passes as well). It takes a rename
and a rename back (`lr_no_parent_recheck_twice`):

    traces/lr_no_parent_recheck_twice.txt: T1 exchanges A and B and
    exchanges them back, T2 holds A and calls dget_parent(A)

     2     T2  reads d_seq of A: 0
     3-5   T1  rename_lock, d_lock of Q and of P
     6     T2  reads d_parent, P. Its lockref_get_not_zero() of P waits
               for d_lock
     7-18  T1  the first exchange, to its end: A is under Q
    19-20  T2  takes its reference to P; d_seq has changed
    21-24  T1  starts the second exchange. The dput(P) of T2 goes
               through before T1 has d_lock of P (22)
    25     T2  the second half: reads d_parent, which is Q now
    26-36  T1  the second exchange: A is back under P
    37-39  T2  has d_lock of Q, no second look, takes a reference to Q
               and returns it. The parent of A is P

With the comparison in place both counts pass everything. So the
series needs nothing new here. What changes is how often the comparison
does something: after every rename that a dget_parent() runs into, where
it used to take two.

## What is modelled

One module, [`tla/DentryTree.tla`](tla/DentryTree.tla). `COUNT` picks
the count: `"lockref"` has lockref_get_not_dead(),
lockref_get_not_zero() and lockref_put_return() as a cmpxchg that only
goes through while d_lock is free and that otherwise waits for the lock,
and every count that is read or changed with d_lock held as it is.
`"atomic"` has dget_not_dead() with its slowpath, the release decrement
of fast_dput() with fast_dput_slowpath(), which only takes d_lock for a
frozen count that the decrement took to zero, d_count_freeze_if_zero()
in lock_for_kill(), d_count_freeze() in dentry_lru_isolate(), and the
plain increments and decrements of dget(), dget_dlock(), d_add_child()
and d_del_child().

The dentries: a root R that somebody holds for good, the directories P
and Q under it, A under P, B under Q or under P, and C, which is a child
of A in some layouts. A dentry has its count, d_lock, d_parent, the list
of children it is on (apart from d_parent, so that the middle of
`__d_move()` is there), a name, its state in the hash (in it, off its
chain in the middle of `__d_move()`, or d_unhashed()), d_seq,
DCACHE_LRU_LIST, DCACHE_SHRINK_LIST and DCACHE_REFERENCED, an inode,
DCACHE_DENTRY_KILLED, DCACHE_PAR_LOOKUP, whether it is worth keeping,
and its memory with the tasks a grace period waits for. There is the
i_lock of one directory inode and rename_lock.

The layouts: A and B in two directories or in one, B positive or
negative, P or A (with C) not worth keeping so that the last dput()
kills and goes up, and for d_splice_alias() B as the new dentry of a
lookup, in the in-lookup hash or not, with A as an alias that is
attached under P, attached in the directory of the lookup, a root that
isn't connected, or no alias.

Up to six tasks, each one of:

- d_move(), d_exchange(), or the exchange and the exchange back, by a
  holder of both dentries and both directories, who drops the four
  references afterwards.
- d_splice_alias() by a lookup that holds its directory and its new
  dentry: `__d_find_dir_alias()` under i_lock, dget() of the old parent,
  `__d_unalias()` whose trylocks go through or don't, `__d_move()`, the
  root that is moved as it is, and `__d_add()` without an alias. Then
  the dput() of the old parent, of the dentry of the lookup and of the
  alias.
- The RCU path walk of a name in a directory it stands in without a
  reference: `__d_lookup_rcu()` with its reads of d_seq, of d_parent and
  of the name and the hash as three steps, the check of the directory's
  d_seq, and then try_to_unlazy_next() with the get of the directory,
  the get of the child and the check of the child's d_seq, or a step
  into the child and try_to_unlazy() later.
- dget_parent(), both halves.
- `__d_lookup()` by a holder of the directory.
- `__d_alloc_parallel()` as a second lookup of the name: the lookup in
  the hash with its get and its check of d_seq, the dentry of the first
  lookup in the in-lookup hash, d_dead(), dget_dlock(), d_wait_lookup()
  and the second look.
- d_invalidate() by a holder.
- dput() by a holder: fast_dput(), the lockless retain_dentry(),
  fast_dput_slowpath(), finish_dput() and dentry_kill() with
  lock_for_kill() and its dance around i_lock, d_mark_dead(),
  `__d_drop()`, dentry_unlink_inode(), the lock of the parent,
  dentry_unlist() with d_del_child(), dentry_free(), the look at the
  parent, and the parent that is kept or killed in turn.
- The LRU walk on one dentry, twice: dentry_lru_isolate(), the shrink
  list, shrink_dentry_list() and shrink_kill(), which goes up through
  the parents without asking what they are worth.

What becomes of the target of a rename is in the scenarios with a second
holder of it (`move_put`, `move_kill*`, `move4_*`): `__d_move()` leaves
it unhashed, and the task that renamed or the other holder drops the
last reference and kills it, in either order. Its parent is handed up
when that was the last child.

## What is left out, and why

- What the single-dentry models have and this one doesn't need again:
  the 64 bits of the count with its zones and limits, DCACHE_NORCU, the
  stashed dentry, afs_unlink(), d_delete(), d_make_discardable(),
  select_collect(), the alias walks, a store buffer and the early looks
  of a relaxed get and put. Memory is sequentially consistent here. The
  ordering that a rename needs from the atomics is in the litmus tests
  of group M in [`../atomic-count/litmus/`](../atomic-count/litmus/).
- The hash chains as lists. A lookup sees what is in the hash under its
  directory and name at each of its steps. So the false negative of a
  walk along a chain that a rename takes it off, and the retry on
  rename_lock in d_lookup() that catches it, aren't there. Neither
  involves the count.
- i_rwsem and s_vfs_rename_mutex. At most one task moves dentries in a
  configuration, which is what those locks give for one directory. The
  trylocks of `__d_unalias()` are a choice.
- d_delete() of the target next to a rename. i_rwsem keeps the two
  apart. What it leaves behind is a layout, the negative target.
- d_walk() with shrink_dcache_parent() and its rename_lock retry, and
  with it the part of d_invalidate() that shrinks the children.
  select_collect() itself is in the single-dentry models.
- i_dir_seq and a second in-lookup dentry for one name. There is one
  lookup with a dentry in the in-lookup hash, and others wait for it.
- The d_seq of the directory in lookup_fast() is checked, but nothing in
  this model depends on it: it protects the path that the walk has taken
  so far, not a dentry. So it is no switch.
- More than one rename at a time, and a tree deeper than three levels.

## Properties

| Property | Means | What in the code it stands for |
|---|---|---|
| `NoUAF` | nobody touches the memory of a dentry after it was freed, unless it was freed by call_rcu() while they were inside a read-side section | the RCU walk, the first half of dget_parent(), the parent in dentry_kill(), fast_dput() behind its decrement |
| `NoRefOnDead` | nobody holds a reference to a dead dentry, and none is given out | dget_not_dead(), dget_dlock() under d_lock of a dentry that is hashed or somebody's parent |
| `KillOnce` | a dentry is killed once | lock_for_kill() |
| `Ledger` | the count is the number of references, plus one for a parent that has children, plus the increments that wait on a frozen count | d_add_child(), d_del_child(), and every get and put |
| `ParentAlive` | the parent of a dentry that is on its list of children is neither dead nor freed | the reference a parent holds for its children: dentry_kill() locks the parent of a dead dentry, the second half of dget_parent() takes a reference to the parent with dget_dlock() |
| `Attached` | a dentry is on the list of the dentry that d_parent points to, but in the middle of `__d_move()` | the d_lock of both parents in `__d_move()` |
| `MoveHeld` | a dentry whose d_lock `__d_move()` holds is held by somebody | the references of whoever renames, and the dget() of the old parent in d_splice_alias(): no last dput() lands in a move |
| `FreezeHeld` | a count is only frozen by whoever holds d_lock, and unfrozen before the lock is dropped | d_count_freeze_if_zero(), d_count_freeze() |
| `WalkRight` | a walk that leaves RCU mode with a dentry, and a lookup that returns one, hold the dentry that is in the hash under the directory and the name they looked for | read_seqcount_retry() behind the gets, the second look of `__d_alloc_parallel()` |
| `ParentRight` | dget_parent() returns the parent, and its BUG_ON() doesn't fire | its check of d_seq, its second look under the lock |
| `AliasGet` | i_lock keeps an alias alive: dget_alias_ilocked() doesn't fail | `__d_find_dir_alias()`, which takes "no reference" for "no alias" |
| `NoWarn` | none of the warnings fires | WARN_ON(!d_count(old_parent)) in `__d_move()`, the underflow in dput(), a count that is frozen without the lock in dget_not_dead_slowpath() |
| `Unique` | no two dentries are in the hash under one parent and one name | `__d_move()` unhashes the target in the step that gives the dentry its name |
| `NotLost`, `Reaped` | when everything is quiet an idle dentry is on the LRU, hashed and worth keeping: one that isn't was killed | the last dput(), and dentry_kill() handing an idle parent up |
| `ListsEmpty` | no shrink list keeps a dentry, and nothing is left locked | shrink_dentry_list() |
| `DeadFreed`, `FreedDead` | a dead dentry gets freed, and only a dead one that is off every list | dentry_free() |
| `Balanced` | when everything is quiet no task is inside a read-side section or holds a reference | the model itself |
| deadlock | in every layout all tasks end | the order of the locks: parents before children, i_lock before d_lock, rename_lock outside |
| `Terminates` | every task gets through under weak fairness of every task | the retries of dget_parent(), of `__d_alloc_parallel()` and of the walk |

## Results

Every configuration comes out as expected, see
[`tla/RESULTS.txt`](tla/RESULTS.txt) and the traces in
[`tla/traces/`](tla/traces/). The tables are in
[`tla/README.md`](tla/README.md). In short:

- With every protection on all properties hold for both counts in every
  scenario, and every task gets through. Four of the scenarios have
  five and six tasks (`kill5`, `dir5_move`, `move5_lru`, `kill6`).
- The model found no bug in the series and none in the code as it is.
- A dput() of the atomic count only waits for a frozen count that it
  took to zero. With a reference left in the count it is done, and all
  properties hold in every scenario. That reference can be the one a
  directory holds for its children (`at_witness_put_left_lru`) or what
  a walk added that still waits for d_lock
  (`at_witness_put_pend_lru`, `at_witness_put_pend_kill`). The walk
  then gets its reference from the unfreeze, and its dput() puts the
  dentry back on the LRU (`at_witness_pend_add`). A dput() that doesn't
  wait either when it takes a frozen count to zero leaves a dentry
  around that isn't worth keeping (`at_no_put_wait`: `Reaped`).
- The two counts differ in four places, and each has a check in the
  code. The second half of dget_parent() runs into a stale d_parent
  after one rename (above). Gets and puts go through in the middle of
  `__d_move()` (the table above). dentry_kill() has to look at the count
  of the parent after d_del_child() and not before: in front of the
  decrement another dput() goes in between, both see a count that isn't
  zero, and the parent ends idle with nobody to put it on the LRU or to
  kill it (`at_no_parent_look`: `NotLost`). With the lockref the look
  can be anywhere under the lock (`lr_no_parent_look` passes). And
  lock_for_kill() has to freeze, also for a parent that dentry_kill()
  handed up: a walk takes a reference between the look and
  d_mark_dead() (`at_no_kill_freeze_up`: `NoRefOnDead`).
- Every other protection is needed by both counts, and TLC finds the
  same kind of trace for both: the reference of a parent for its
  children (`no_child_ref`: `ParentAlive`) and d_del_child() dropping it
  (`no_child_put`: `Ledger`), dentry_kill() handing up a parent that it
  left idle (`no_kill_up`: `NotLost`), the reference of d_splice_alias()
  to the old parent (`no_move_pin`: `NoWarn`, `MoveHeld`, `NotLost`) and
  to the alias (`no_splice_ref`: `NoUAF`, `NoRefOnDead`), d_seq written
  by `__d_move()` and checked by the walk and by dget_parent(), d_lock
  of the parents in `__d_move()` (`no_move_locks`: `ParentRight`), and
  in `__d_alloc_parallel()` d_dead() and the second look after
  d_wait_lookup().

## Running it

    ln -s "$(git rev-parse --show-toplevel)/tools/tla2tools.jar" tla/
    cd tla && ./gen-cfgs.py && JOBS=2 ./check-all.sh 4
    ./collect-traces.sh

See [`tla/README.md`](tla/README.md).
