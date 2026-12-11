# The pipe in mainline, in the series and in the design, side by side

Status: mainline, proposed, proposed as a design.

Trees: mainline vfs/master 55b53566aca7 (fs/pipe.c, fs/splice.c and
include/linux/pipe_fs_i.h of v7.4-rc5); work.pipe.mutex.legible
a5847e22f0ed; the spinlock design on top of it.

The models of [`../mainline/`](../mainline/README.md),
[`../unlocked-io/`](../unlocked-io/README.md) and
[`../spinlock/`](../spinlock/README.md) each ask their own questions. Here
the three are at one level and run the same layouts, so that a change of
what userspace sees shows up as a difference between them, and a property
that one of them breaks shows up as a bug: in mainline a pre-existing one,
in the series alone a regression.

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/README.md) | write(), read(), splice() into and out of the pipe, vmsplice(), tee(), F_SETPIPE_SZ, close(), fatal signals, O_NONBLOCK with epoll_wait(), poll() and SIGIO, page faults and I/O that may never end, in three models that share their state, properties and the projection of what userspace sees |

## Results

See [`tla/RESULTS-base.txt`](tla/RESULTS-base.txt),
[`tla/RESULTS-series.txt`](tla/RESULTS-series.txt),
[`tla/RESULTS-design.txt`](tla/RESULTS-design.txt), the outcomes in
[`tla/OUTCOMES.txt`](tla/OUTCOMES.txt), the differences in
[`tla/DIFF.txt`](tla/DIFF.txt) and their classification in
[`tla/classify.md`](tla/classify.md).

- The models are the ones they replace: the series model gives every
  configuration of unlocked-io the same verdict and every pass the same
  number of states, and so does the design model for the spinlock model.
  The base model gives kernel/pipe/mainline's configurations the verdicts
  they have there, 91 of its 97 under the same names; the other six are
  witnesses of that model's own bookkeeping of wakeups.
- No model breaks an invariant, deadlocks in a layout whose tasks all end
  or loses a wakeup: `NoLostWakeup` holds in all three in every layout,
  counting in mainline only those who could take the mutex if woken.
- Every outcome of mainline is an outcome of the series and of the
  design: in the 26 layouts whose tasks all end, the series and the
  design only add outcomes: 110 in 13 layouts for the series, 7 more in
  3 layouts for the design. Every difference is in
  [`tla/classify.md`](tla/classify.md) with what userspace sees, a
  witness and the commit that causes it.
- Who can be kept from ending by a page fault, I/O or a splice source of
  someone else that never ends (`_alone_`, strong fairness, every task's calls start): in
  mainline 52 of 61 tasks, 46 of them behind a holder of the mutex that
  sits in a page fault, a splice's source, vmsplice()'s page pinning or
  ->write_iter(), and the 6 of F5. In the series 40 of 61, and in the
  design 32 of the 51 that have run with this fairness (10 are queued),
  none behind a lock: behind a reservation or a claim whose holder
  stalls in the same places, which keeps out only those who need that
  room or that data, F5 (6 in the series), C1 and, in the design, D2.
  Thirteen tasks that mainline keeps waiting end in the series.
- F5 is in all three models: a task that sleeps for room next to a splice
  loop has no progress guarantee, with any of the three locks.
- Rows 28 (signals), 11 and 14 (/dev/fuse), 21 and 23 (F_GETPIPE_SZ,
  FIONREAD) add: a write() that waits for the room of a splice() from a
  socket can be ended by a signal in the series, where mainline's mutex
  isn't interruptible; F_GETPIPE_SZ and FIONREAD no longer wait behind a
  splice whose source never delivers; a read() can get -EINTR with data
  in the pipe next to a claimed tail (E1, an action property, no outcome
  shows it); and /dev/fuse leaves a writer asleep on room it made, in all
  three models.
- pf-B2 (performance) changes no outcome and no verdict in the 57
  configurations of the series with a vmsplice(), only how many states
  there are; pf-A2 is a subset of the series model's runs.

## Findings

| Finding | Shown by | Outcome |
|---|---|---|
| **C1** A read() can sleep for ever next to a splice() out of the pipe whose ->write_iter() keeps failing and that is retried at once: the claim ends, the reader is woken, the retry claims the tail again before the reader looks, every time. In mainline the mutex handoff gave the reader its turn between the retries. | `lclaim_alone_d1` (pass in base, violation in series and design), [`tla/evidence/alone/`](tla/evidence/alone/) | open: no commit message says that the lock's handoff is gone for readers who wait for a claim |
| **D2** In the design a write() can need one slot more than in the series and wait for a reader, or get -EAGAIN, where the series' write merges its first bytes and is done: two writes that start on an empty pipe both reserve, and the bigger one can't merge into the buffer of the other one, which wasn't there when it reserved. | `lrw_alone_w1` (pass in series, violation in design) | open, for the design |
| **M5, D3** A task that sleeps with the pipe mutex held in an allocation, ->confirm(), ->release() (lock_sock() of an SMC socket) or cond_resched() keeps everybody who wants the mutex waiting, in mainline and the series alike; in the design nothing sleeps under the lock and they end. | `lhsw`, `lhsr` (`_alone_`) | by design: the series' scope, and the design's write-up for the design |
| **E1** With a non-fatal signal and no SA_RESTART, a read() in the series gets -EINTR while the pipe holds data: the tail is claimed by a read whose copy faults and an unclaimed buffer sits behind it. Mainline's reader waits for the mutex there, where a signal doesn't reach it. | `sigrd`, an action property ([`tla/evidence/row28/`](tla/evidence/row28/)) | open |
| **Pre-existing** /dev/fuse (fuse_dev_splice_write()) takes buffers out of the pipe and wakes no writer: a write() sleeps on room that is there, in mainline, the series and the design. Draft 2 of the pre-existing bug reports. | `fusew_live` (violation in all three) | not the series' |
| **Performance** pf-B2 (vmsplice() links pages it got with get_user_pages_fast_only() in the same lock hold) adds states but no outcome and changes no verdict in the 57 configurations with a vmsplice(), the EPOLLET waits after short counts of `short`, `lshort` and `vms` included. pf-A2 (skip the copy without faults after a faulting copy) only takes a choice the series model already has. | `seriesb2/`, `diff.py series seriesb2` | no change seen |
| **Intended changes** Reservations (M1), a write (M2) or read (M3) that faults without the lock, nobody waiting for a stalled holder (M4) and the design's writes (D1) change what userspace sees in the ways [`tla/classify.md`](tla/classify.md) lists, each with a witness and the commit; all but M2 are what the commit messages say userspace will see. | `tla/classify.md`, [`tla/evidence/`](tla/evidence/) | for his call where the message doesn't say it (M2) |
