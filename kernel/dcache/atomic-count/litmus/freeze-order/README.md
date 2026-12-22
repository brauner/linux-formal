# The ordering of the freeze and of the unfreeze

The series freezes the count of a dentry with atomic_long_fetch_or()
and unfreezes it with atomic_long_fetch_andnot(). Both are fully
ordered. These are the tests of [`..`](../) with other orderings for
the two, to see what each ordering is there for and what the series
would lose with a weaker one:

| | freeze | unfreeze |
|---|---|---|
| A | atomic_long_fetch_or_acquire() | atomic_long_fetch_andnot_release() |
| B | atomic_long_fetch_or_relaxed() | atomic_long_fetch_andnot_release() |
| C | fully ordered, as it is | atomic_long_fetch_andnot_release() |
| D | atomic_long_fetch_or_acquire() | fully ordered, as it is |

Everything else is as the series has it at 9939985545d4: the relaxed
get, the release put, the smp_rmb() of retain_dentry() and the one of
read_seqcount_retry(). Note that 9939985545d4 isn't part of the series
as it was sent and will be folded into the patch that switches to the
atomic count so its id will change.

## The files

75 of the 119 tests in `..` have a freeze or an unfreeze in
one of their processes. A variant has the programs of its test with
`atomic_fetch_or()` and `atomic_fetch_andnot()` replaced, and it is
named after the orderings its programs end up with:
`<test>+<freeze>+<unfreeze>`. The freeze is `mb` (fully ordered), `acq`
or `rlx`, the unfreeze `mb`, `rel`, `rlx` or `none`. So A is `+acq+rel`,
B is `+rlx+rel`, C is `+mb+rel` and D is `+acq+mb`.

A freeze or an unfreeze that a test already has with another ordering
stays as the test has it, and a variant whose programs are those of its
test or of another variant isn't written. So:

- A test without an unfreeze has `+acq+none`, which is A and D, and
  `+rlx+none`, which is B. C is the test.
- `A3r` and `U1r` are C of `A3` and `U1`. They have `+acq+rel` and
  `+rlx+rel`: A and B again, under another name.
- A test with a relaxed unfreeze has `+acq+rlx` and `+rlx+rlx`. Those
  are none of A to D. They say what the ordering of the unfreeze has to
  carry once the freeze isn't fully ordered.
- `A1r` has a relaxed freeze and no unfreeze, and no variant.

That makes 256 files. The header of each says what it changes, and
why where its result isn't the one of its test.

## Running

    cd .. && DIR=freeze-order JOBS=8 ./run-lkmm.sh

writes a `.out` next to each test and `RESULTS-lkmm.txt` here. The four
variants of `F4` take a few minutes each.

## Results

`RESULTS-lkmm.txt` has the result of every variant. Every one comes out
as its `Expected:` line says. In the tables a result in bold isn't the
one of the test.

The tests with the fully ordered freeze of the series. For a test
without an unfreeze C is the test and D is A. `A3r` and `U1r` have no
D.

| Test | today | A | B | C | D |
|---|---|---|---|---|---|
| `A1-shrink-list-freeze` | Never | Never | Never | Never | Never |
| `A1a-shrink-list-freeze-acquire` | Never | Never | Never | Never | Never |
| `A1f-shrink-list-freeze-full` | Never | Never | Never | Never | Never |
| `A1n-shrink-list-freeze-no-rmb` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `A3-lru-isolate-unfreeze` | Never | Never | Never | Never | Never |
| `A3a-lru-isolate-acquire` | Never | Never | Never | Never | Never |
| `A3f-lru-isolate-full` | Never | Never | Never | Never | Never |
| `A3fn-lru-isolate-full-no-rmb` | Never | Never | Never | Never | Never |
| `A3n-lru-isolate-no-rmb` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `A3r-lru-isolate-unfreeze-release` | Never | Never | Never | Never |  |
| `A4-tree-work-freeze` | Never | Never | Never | Never | Never |
| `A4y-tree-work-store-freeze` | Never | Never | Never | Never | Never |
| `B1-put-load-buffering` | Never | Never | Never | Never | Never |
| `B1a-put-load-buffering-acquire` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `B1f-put-load-buffering-full` | Never | Never | Never | Never | Never |
| `B1x-put-load-buffering-relaxed` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `D2o-discard-flags-freeze` | Never | Never | Never | Never | Never |
| `F1-freeze-handover` | Never | Never | **Sometimes** | Never | Never |
| `F1l-freeze-handover-locked` | Never | Never | Never | Never | Never |
| `F1x-freeze-handover-relaxed` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `F2-delete-busy-dput` | Never | Never | Never | Never | Never |
| `F3-freeze-busy-get` | Never | Never | Never | Never | Never |
| `F4-kill-dance-get` | Never | Never | Never | Never | Never |
| `F5-lru-isolate-chain` | Never | Never | Never | Never | Never |
| `F6-freeze-store-buffering` | Never | **Sometimes** | **Sometimes** | Never | **Sometimes** |
| `F7-frozen-old-flags` | Never | **Sometimes** | **Sometimes** | Never | **Sometimes** |
| `F8-dead-old-count` | Never | **Sometimes** | **Sometimes** | Never | **Sometimes** |
| `F9-unfreeze-store-buffering` | Never | **Sometimes** | **Sometimes** | **Sometimes** | Never |
| `H1-dead-unhashed` | Never | Never | Never | Never | Never |
| `H1m-dead-lockless` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `K1-kill-get` | Never | Never | Never | Never | Never |
| `K1f-kill-get-full` | Never | Never | Never | Never | Never |
| `K2-kill-cas-get` | Never | Never | Never | Never | Never |
| `K2f-kill-cas-get-full` | Never | Never | Never | Never | Never |
| `L2-locked-dec-freeze` | Never | Never | Never | Never | Never |
| `P1-put-rcu-free` | Never | Never | Never | Never | Never |
| `P1m-put-outside-rcu` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `P2-put-handover` | Never | Never | Never | Never | Never |
| `P2m-put-handover-gap` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `S1y-drop-freeze-walk` | Never | Never | Never | Never | Never |
| `S1z-freeze-drop-walk` | Never | Never | Never | Never | Never |
| `S2z-block-freeze-open` | Never | Never | Never | Never | Never |
| `U1-unfreeze-walk` | Never | Never | Never | Never | Never |
| `U1a-unfreeze-walk-acquire` | Never | Never | Never | Never | Never |
| `U1f-unfreeze-walk-full` | Never | Never | Never | Never | Never |
| `U1n-unfreeze-walk-no-rmb` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `U1r-unfreeze-release-walk` | Never | Never | Never | Never |  |
| `U3-unfrozen-meantime` | Never | Never | Never | Never | Never |
| `U3a-unfrozen-meantime-acquire` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `U3aa-unfrozen-meantime-acquire-look` | Never | Never | Never | Never | Never |
| `U3f-unfrozen-meantime-full` | Never | Never | Never | Never | Never |
| `U3n-unfrozen-meantime-no-rmb` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `U4-unfreeze-cas-walk` | Never | Never | Never | Never | Never |
| `U4a-unfreeze-cas-walk-acquire` | Never | Never | Never | Never | Never |
| `U4f-unfreeze-cas-walk-full` | Never | Never | Never | Never | Never |
| `U4n-unfreeze-cas-walk-no-rmb` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `U5-delete-busy-walk` | Never | Never | Never | Never | Never |
| `U5o-delete-busy-walk-unfrozen` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `U6-unlink-block-walk` | Never | Never | Never | Never | Never |
| `U6n-unlink-block-walk-no-rmb` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `W1-lru-isolate-waiter` | Never | Never | Never | Never | Never |
| `W1n-lru-isolate-waiter-no-rmb` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |
| `W2-shrink-list-waiter` | Never | Never | Never | Never | Never |
| `W3-tree-work-waiter` | Never | Never | Never | Never | Never |
| `W4-lru-isolate-no-wait` | Sometimes | Sometimes | Sometimes | Sometimes | Sometimes |

The tests with a relaxed unfreeze:

| Test | fully ordered freeze (the test) | `_acquire` freeze | relaxed freeze |
|---|---|---|---|
| `A2-shrink-list-unfreeze-relaxed` | Never | **Sometimes** | **Sometimes** |
| `A3m-lru-isolate-unfreeze-relaxed` | Sometimes | Sometimes | Sometimes |
| `F2m-delete-busy-dput-relaxed` | Never | Never | Never |
| `F5m-lru-isolate-chain-relaxed` | Sometimes | Sometimes | Sometimes |
| `S1ym-drop-freeze-walk-relaxed` | Never | **Sometimes** | **Sometimes** |
| `S1zm-freeze-drop-walk-relaxed` | Sometimes | Sometimes | Sometimes |
| `U1m-unfreeze-relaxed-walk` | Sometimes | Sometimes | Sometimes |
| `U2-unfreeze-relaxed-waiter` | Never | Never | Never |
| `W1m-lru-isolate-waiter-relaxed` | Sometimes | Sometimes | Sometimes |

## What follows

- Every test that is Never today and stands for a place in the code is
  Never with A, with C and with D. With B one of them isn't: `F1`.
- The unfreeze needs release ordering and nothing more. C is today in
  every test but `F9`, which is store buffering behind the unfreeze, a
  shape that no code has. A get or a put that reads the count that the
  unfreeze wrote, and then something else behind an smp_rmb(), sees
  what the holder of d_lock stored before the unfreeze (`A3`, `U1`,
  `U3`, `F5`, `S1z`). A relaxed unfreeze doesn't give that (`A3m`,
  `U1m`, `F5m`, `S1zm`).
- "Before the unfreeze" includes what was stored in front of the
  freeze in the same critical section. shrink_dentry_list() does that:
  d_shrink_del() and then lock_for_kill(). Today the fully ordered
  freeze orders such a store, which is why `A2` and `S1ym` are Never
  with a relaxed unfreeze. With an acquire or a relaxed freeze only the
  unfreeze orders it (`A2+acq+rlx`, `A2+rlx+rlx`, `S1ym+acq+rlx`,
  `S1ym+rlx+rlx`: Sometimes), and a release unfreeze does:
  `A1+acq+rel`, `A1+rlx+rel`, `D2o+acq+rel`, `S1y+acq+rel` are Never. A
  release orders everything in front of it.
- Of the freeze almost everything needs only that it is one
  read-modify-write of the count: a get or a put can't be missed by it
  and miss it (`K1`, `K2`, `L2`, `H1`, `F3`, `F4`). Where the freezer
  stores something because of what the freeze returned, the store
  depends on that read whatever the ordering is (`B1`).
- An acquire freeze adds one thing: what the freezer reads behind the
  freeze is ordered behind its read of the count. That matters for
  something that a holder changed without d_lock before it dropped its
  reference with the release decrement and without taking d_lock
  (`F1`: Never today and with `+acq+none`, Sometimes with `+rlx+none`).
  fs/dcache.c reads nothing like that behind a freeze: all it reads
  there is stored under d_lock (`F1l`). What a filesystem keeps in a
  dentry and looks at in ->d_prune(), ->d_iput() or ->d_release() may
  be. Mainline doesn't order it on arm64 either, where the put is a
  relaxed cmpxchg (`F1x`).
- The full ordering of the freeze adds three things beyond that, and no
  code has any of them. Store buffering at the freeze (`F6`): nobody
  stores something that a freezer reads and then looks at the count
  without d_lock. The stores in front of the freeze for somebody who
  sees the frozen count (`F7`, and one more final state in the variants
  of `A1` and `D2o`): a get that sees a frozen count takes d_lock, and
  so does a put that took it to zero, as the puts of these tests do.
  The frozen count for somebody who saw a store behind the freeze and
  then reads the count with a plain load (`F8`, and one more final
  state in the variants of `U4`): a get is a read-modify-write.
- The freeze of afs_rename() holds in both orders under all four
  (`S1z`, which is the order that the series has, and `S1y`). Freeze
  first leans on the unfreeze alone.
