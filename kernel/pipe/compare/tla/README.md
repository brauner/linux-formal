# The pipe in mainline, in the series and in the design, side by side

Three models at one level, to see where the series and the design change
what userspace sees, and where they break something mainline guarantees:

- `PipeBase.tla`: mainline 55b53566aca7 (fs/pipe.c, fs/splice.c and
  include/linux/pipe_fs_i.h of v7.4-rc5). The pipe mutex is held across
  the page faults of read() and write(), the read of a splice()'s source,
  ->write_iter() of a splice() out of the pipe and getting vmsplice()'s
  pages, as the code holds it. Line numbers in its comments are those of
  55b53566aca7.
- `PipeSeries.tla`: the series, df92a697492d now (see "The single
  series" below), the actions of
  [`../../unlocked-io/tla/Pipe.tla`](../../unlocked-io/tla/README.md).
- `PipeDesign.tla`: the spinlock design on top of it, the actions of
  [`../../spinlock/tla/PipeSpin.tla`](../../spinlock/tla/README.md).

All three EXTEND `PipeCommon.tla`: the state (the ring of buffers with
units that carry who made them, the wait queues, the marks, claims and
reservations where a model uses them), the wakeups, the projection and
the properties. They differ in their actions only, so `diff
PipeSeries.tla PipeDesign.tla` is their difference at the model's level.

## The locks

The pipe mutex of base and series is held by whoever is at one of
`HeldPcs`: a section that contains a step that may sleep keeps the lock
across it, and `LockFree(t)` is what a step that takes the lock waits for.
In the series no section keeps it across a step. The spinlock of the
design is never held across a step either, and there `CommitA` asserts
that every locked section ends with the unlock.

How the lock is handed on is an abstraction, in three variants:

- weak fairness (`LiveSpec`): a task that waits for the mutex may be
  overtaken for ever, an unfair mutex;
- strong fairness (`LiveSpecSF`): a task that can take the lock
  infinitely often takes it, which is what the handoff of a mutex to a
  waiter that has waited too long makes sure of;
- `LOCK_FIFO`: tasks take the lock in the order they got to it (`mq`).

Optimistic spinning, the handoff after a millisecond and the order of a
qspinlock lie between these and are not modelled as such. The comparison
of who can be kept from ending (`_alone_`, `_done_`) uses strong
fairness, so that only a holder that never lets go keeps someone out, not
an unlucky schedule of an unfair mutex. kernel/pipe/mainline's
configurations run with all three.

## Watch queues

A task of kind `y` posts notifications into the pipe the way
post_one_notification() does: in mainline and the series with the
spinlock of rd_wait and not the pipe mutex, so also while a reader holds
the mutex, in the design under the pipe lock, which is that spinlock. A
notification is a buffer of Role.n units that a read takes whole (`wh`)
or not at all: -ENOBUFS if it doesn't fit, and the read gives up then.
With the ring full the notification is lost and the last buffer gets the
mark `ls`; whoever takes that buffer out sets note_loss (`p.nl`), and a
read that finds note_loss at the top of its loop returns a loss record
(`LossUnit`) first. The copy of the loss record may fault like the copy
of a buffer: in mainline with the mutex held, in the series without the
lock once the copy with page faults disabled came up short
(anon_pipe_read_loss_fault()), in the design always without the lock;
then the record counts unless someone else reported the loss meanwhile.
The batch of a read that faults is one notification, and the read isn't
cut to what was in the pipe at its first fault (pipe_tail_bytes()). The
poster holds the write end. write() (-EXDEV), splice() (which doesn't
take the pipe of a watch queue) and the notes running out (another way
to lose a notification) aren't modelled. `wq`, `wqnb`, `lwq`; `wqen`
is small enough for the check of CanStep() and CanEnv() against ENABLED
and reaches the new paths too (its witnesses).

## Failed confirms and allocations

A splice source whose role has `ce` may hand out a page cache buffer
whose ->confirm() fails (`CBuf`): a read() that gets to it returns -EIO,
or what it read before, and the buffer stays; the batch of a read that
faults stops before it. A writer whose role has `nm` may not get the
first new page of a call (`NmState`): only a write that needs one, after
the merge of its first len % PAGE_SIZE units into the last buffer, which
needs no page in mainline; it returns what the merge wrote or -ENOMEM.
In the series' fault path and in the design the merge units go into a
page of their own first, which may not be had either (`W_FCopy`). A
writer gives up on -ENOMEM, a reader on -EIO. Later allocations of a
call aren't modelled. `cerr`, `nomem`, `nomemm`.

## Packets and empty buffers

A write() of a task whose role has `pkt` (a write end opened O_DIRECT)
makes one packet per page (`PBuf`, never merged into); a read() takes
the packet at the tail whole, what didn't fit is gone (`drop`, counted
as taken out for `Integrity` but not as read), and ends; the batch of a
read that faults is a packet alone, and stops at a packet or an empty
buffer behind its first one (`Batch`, pipe_copy_tail_fault()). A splice
source whose role has `zb` may hand out an empty buffer as well, which a
read takes out without a byte and goes on; nothing faults on it. `pkt`,
`pktf`, `zb`, `lzb`.

## open() of a FIFO

A task of kind `o` opens the end `oe` (rd, wr, rdwr) of a FIFO it
doesn't hold yet (fifo_open(), fs/pipe.c:1979-2104 at 0d883480335a,
mainline's takes the mutex uninterruptibly, the series' lock is
killable): its counter and the users go up, wake_up_partner() wakes
rd_wait, a blocking O_RDONLY open with no writer or O_WRONLY open with no
reader waits for the other counter to change and takes the lock again,
O_WRONLY|O_NONBLOCK with no reader gets -ENXIO, O_RDWR never waits. The
task holds its end until it closes. `fifo` (two opens that meet),
`fifonb` (-ENXIO) and `lfifo` (an open next to a write that faults).

## Sleeps with the pipe mutex held

The series takes page faults and I/O out from under the pipe mutex, but
allocations, ->confirm() of page cache buffers and ->release() of
buffers (lock_sock() of an SMC socket) still sleep with it held, as in
mainline; mainline's cond_resched() calls under the mutex
(__splice_from_pipe(), vmsplice_to_user()) are gone from the series
since ad60165a48a3, and the sleeps the layouts stand for don't need
them. With `SLEEPLOCK` (mainline and the series; the
design has nothing that sleeps under its lock), a task whose role has
`hs` may end any locked section by sleeping with the mutex held, at `hs`,
until the environment ends the sleep (`MSleepEnd`, which may never come
where page faults may never end). Everybody else's lock steps wait for
it (`LockFree`). The sleep sits at the end of the section, before the
unlock, so lockless looks (poll(), the wait conditions) see the section's
work a little early. `hsw`, `lhsw` and `lhsr` have a writer and a reader
that sleep so. With `R6` (r6, see below) the series has no such sleeps
left: `hs` makes none, and a writer with `hs` may find the pool dry
instead, which it fills without the lock.

## Signals that aren't fatal

A task whose role has `sig` takes signals whose handler doesn't ask for
SA_RESTART (`SigEnv`, an environment step that may or may not happen).
The signal wakes the task from a wait in the kernel, and the call ends
where the code looks at it:

- read(), and splice() out of the pipe, in the wait for data
  (wait_event_interruptible*(), splice_from_pipe_next()): -EINTR, as a
  read that waits has read nothing yet;
- write(), splice() and vmsplice() into the pipe, and tee(), with the pipe
  locked before they wait for room (anon_pipe_write(), wait_for_space(),
  opipe_prep()): what they have done, or -EINTR;
- the waits for a claim or a reservation to go
  (pipe_wait_unclaimed(), pipe_wait_unreserved(), the series and the
  design): -ERESTARTNOINTR, the call is restarted and goes on waiting;
- the pipe mutex of mainline (mutex_lock()) and the killable lock of the
  series: not at all.

A task that got -EINTR calls again. With SA_RESTART userspace would see
nothing but the counts of calls that had done something, so the models
show the case that tells the waits apart. The layouts `sigrd`, `sigwr`,
`sigsp` and `sigfl` have `_safe` and `_obs` configurations.

## /dev/fuse as a consumer

A task of kind `x` is splice() out of the pipe to /dev/fuse,
fuse_dev_splice_write() (fs/fuse/dev.c:1889-1975 at 55b53566aca7,
1889-1982 at 0d883480335a): with the pipe locked it takes len bytes out,
or fails with -EINVAL if there are fewer, and it wakes nobody, in
mainline and in the series. The series waits for a claim at the tail to
go first. `fusew` (a writer that waits for room next to it) shows whether
the writer is told about the room it made; that is draft 2 of the
pre-existing bugs, which says it isn't. `fusec` puts it next to a read
that faults.

## F_GETPIPE_SZ and FIONREAD

Tasks of kind `g` and `n` only look at the pipe, with it locked:
F_GETPIPE_SZ returns the size in slots, in mainline ->max_usage and in the
series pipe_slots(), ->max_usage plus what is reserved; FIONREAD returns
what is in the buffers from the tail to the head, claimed buffers
included. `getsz` asks for the size while a splice() from a socket holds
all the room, `fionrd` asks how much there is while a read that faults
has claimed it, and `lquery_alone_*` whether either can be kept waiting
by a splice whose source never delivers.

## Covered by other roles

- IOCB_NOWAIT (io_uring and friends): anon_pipe_read() and
  anon_pipe_write() treat it like O_NONBLOCK, `(filp->f_flags &
  O_NONBLOCK) || (iocb->ki_flags & IOCB_NOWAIT)`, in mainline and in the
  series, and neither the mutex nor the series' lock looks at it: the
  O_NONBLOCK roles (`nb`) are it.
- splice() from a pipe to a pipe: on the pipe it fills, it is tee(),
  opipe_prep() and the double lock, with the buffers moved instead of
  shared; the `t` role is it for that pipe. On the pipe it empties it is
  the `k` role (see below).
- vmsplice() from a pipe to memory: splice_from_pipe_next() for the data
  and a copy that may fault, with the mutex held in mainline and a claim
  in the series (pipe_feed_user()); the `d` role, whose I/O may take some
  or nothing, is it.

## The fixes of E1 and C1

`series/` is the series as folded on work.pipe.mutex.legible 0c469572ef00
(code 36f8696c1656), with the fixes: the turn handed over when the
claimer's call ends (`"g2"`), asking in the wait, E1 as implemented
(`"i"`). `seriespre/` keeps the series before the fixes for the record.
The variants below explored the fixes before they were folded.

Variants of the series model the planned fixes of E1 (a read() gets
-EINTR next to a claimed tail) and C1 (a reader starves next to a
splice() that keeps failing and is retried at once). gen-cfgs.py writes
every configuration of the series for each, with the switches below and
two more invariants (`TurnHeld`, `HandoffSane`) wherever `TypeOK` is
checked; `diff.py` compares each with mainline and with the series.

| variant | `CLAIM_TURN` | `ASK_IN_WAIT` | `E1_MODE` | layouts |
|---|---|---|---|---|
| `seriesg1/` | `"g1"` | FALSE | `"empty"` | all |
| `seriesg2/` | `"g2"` | FALSE | `"empty"` | all |
| `seriesg1a/` | `"g1"` | TRUE | `"empty"` | all |
| `seriesg2a/` | `"g2"` | TRUE | `"empty"` | all |
| `seriesg1ax/`, `seriesg2ax/` | `"g1"`, `"g2"` | TRUE | `"x"` | with signals |
| `seriesg2ac/` | `"g2"` | TRUE | `"claimed"` | with signals |
| `seriesg1ai/`, `seriesg2ai/` | `"g1"`, `"g2"` | TRUE | `"i"` | with signals |

- E1 (`E1_MODE`, `R_Wait`, `REmpty`, `R_Intr`): a read() whose wait for
  claimed data a signal ends restarts the call (-ERESTARTNOINTR: the
  handler runs, the read waits on) instead of -ERESTARTSYS, decided on:
  the pipe holding data after the wait (`"empty"`), pipe_claimed() after
  the wait (`"claimed"`), what the last look of the wait found (`"x"`,
  `wcl`), or, as implemented (`"i"`), a pending signal and data end the
  wait, the read looks again under the lock and restarts if the tail is
  claimed there, before it would ask. `hr` and `hrc` record a restart in
  the call and one by a claimed tail. A role with `rs` gets stops or
  freezes instead of signals: -ERESTARTSYS restarts the call too (in all
  three models).
- C1, the turn at a claimed tail: `p.cnext` is the task that gets the
  tail next (pipe->claim_next) and `p.ho` keeps the tail for it
  (pipe->claimed == PIPE_CLAIM_HANDOFF, no buffers). `ClaimedFor()` is
  pipe_claimed() as a task sees it: a claim, or a tail kept for someone
  else.
  - Ask (`Ask()`): right before the unlock of a sleep for a claimed tail
    (read(), splice() out of the pipe, the claim waits of F_SETPIPE_SZ
    and /dev/fuse), if nobody has the turn. Non-blocking callers and
    poll() never ask; they get -EAGAIN or no EPOLLIN for a kept tail.
  - Grant (`Grant()`): if the turn is taken, nothing is claimed and the
    pipe has data, the tail is kept for its owner and rd_wait woken, no
    SIGIO. With `"g1"` in pipe_unclaim() (`Unclaim()`), so a claimer
    whose call would take another batch returns after the first. With
    `"g2"` when a claimer's call ends (pipe_hand_over()): every exit of
    a splice() out of the pipe after the lock, and a read() that claimed
    in the call.
  - End (`EndTurn()`): the owner, with the lock back after its wait,
    gives the turn up and unclaims a kept tail, which wakes and sends
    SIGIO to whoever left the mark.
  - Drop (`T_Drop`, pc `tdrop`): an owner that leaves its wait without
    the lock (a signal, a fatal signal) takes the lock uninterruptibly
    and ends the turn.
- `ASK_IN_WAIT`: the wait of a task that may ask also ends when the tail
  is claimed and nobody has the turn, so that it takes the lock and
  asks. Without it a task only asks if the tail is claimed when it goes
  to sleep (see the results).
- Not modelled: the wait for claims of tee() and of a splice() from a
  pipe to a pipe on the pipe they empty (what happens to the pipe such a
  splice empties isn't modelled, see above); a reader killed in the
  relock after the copy of a loss record, which leaves the call without
  a hand-over (`"g2"` ends claims without one in the middle of every
  call, which covers what that leaves behind); the kernel users of
  -ERESTARTNOINTR (io_uring, aio).

Results (every configuration of the series in the first four variants,
the layouts with signals in the others; the classes are T1 and T2 in
classify.md):

- C1: with `ASK_IN_WAIT` `lclaim_alone_d1` passes, as in mainline.
  Without it, it fails in G1 and G2 alike: a reader that went to sleep
  on an empty pipe never asks, and every retry of the splice claims the
  tail before the reader looks again
  (evidence/turn/lclaim_alone_d1-seriesg2.txt). No other verdict changes
  against the series: no `_alone_`, `_done_` or F5 run fails that passed
  there, and `TurnHeld` and `HandoffSane` hold in every layout, with
  signals, fatal signals, non-blocking callers and the resize.
- G1 and G2 give the same outcomes as the series in every layout: a
  claimer that returns after a batch gives an outcome the series reaches
  by another schedule, so what userspace sees doesn't tell them apart.
- E1: `EintrOnlyEmpty` fails in the series and the design and holds in
  every variant but `"claimed"`, which gets -EINTR with data once a
  claim ended after the wait's last look. What the fix leaves is a
  property, not an outcome (T1). With `"i"` the layouts with signals
  have no outcome or verdict difference to mainline, and a stop or
  freeze of a reader is served (`lsigfrz_served`), as in the series and
  the design, where mainline can wait for a stalled holder of the mutex.

## ->confirm() without the pipe lock (r5)

The series is work.pipe.mutex.legible eb98cefcc584 now: with `R5` only
pipe_buf_try_confirm() runs with the pipe lock held. Buffers carry `cs`
(a page cache buffer whose folio isn't uptodate: its confirm waits for
the folio lock; a `ce` one then fails), from a splice source whose role
has `cs` or `ce`. Mainline and the series before r5 (`seriesr4/`)
confirm with the lock held: a read waits at `r_conf`, a splice() out of
the pipe at `d_conf` with the mutex held, and a failed confirm drops the
whole splice batch. With `R5` a read takes the fault path for such a
buffer (claimed, confirmed and copied without the lock, -EIO where it
fails), and a splice() batch ends in front of it or takes it first and
confirms it after the unlock (`d_conf2`, "first"). Not modelled:
splice_from_pipe_feed() (/dev/null, virtio_console), whose actor runs
with the lock as before.

Results: invariants, `TurnHeld`, `HandoffSane` and no deadlock hold in
`csrd`, `csdir`, `sigcs`, `aiocs`; `lcsw_alone_w1` (a writer next to a
read whose confirm stalls) fails in mainline and before r5 and passes
with it (M4-type); `csdir_first` fails in mainline and before r5 and
holds with it; E1 holds with a confirm claim (`sigcs_e1`), E2 comes
with it as documented (`aiocs_e1`); no outcome changes.

## Scheduling points

With `SCHED` every task counts its rounds since the last scheduling
point (`rnd`): a round is work done without the pipe lock and the lock
taken again (`RndUp`: a fault round of a write or a read, a batch of a
splice() out of the pipe). A call starts after a return to userspace, a
sleep resets the count (`Wait()`), and so does the series' cond_resched()
right after the unlock of a write's fault round (`COND_RESCHED`, r4,
ad60165a48a3). A free lock is no sleep, and ->write_iter() is taken as
no scheduling point. Mainline holds the mutex across page faults and
I/O, so it has no rounds. `WriteSched`: a write never does two rounds
without scheduling; `ReadSched`, `SpliceSched`: a read or a splice()
takes at most a ring per scheduling point. `seriesr3/` is the series
without the cond_resched() of r4.

Results: `lockw_sched` fails before r4 and holds in mainline and the
series (S1, fixed by r4); `lockr_sched` holds everywhere
(pipe_tail_bytes() caps a read); `lockd_sched` fails in the series
before and after r4 and holds in mainline (S2, open).

## Nothing sleeps with the pipe mutex held (r6)

The series is r6 now (`R6`), work.pipe.mutex.legible at 8edfb2003359, a
candidate, with the switches at their values for it. `seriesr6a/` is r6
at 102d49454d35, the first candidate, on the layouts that show what
changed since, `seriesr6c/` keeps the pages of a write as 1d8ea2b824be
had them, and `seriesr5/` is the series before r6 (eb98cefcc584). What
r6 changes, as the model has it:

- A write takes no page with the pipe locked but from the pool and from
  an allocation that doesn't sleep (anon_pipe_get_page()). A writer
  whose role has `pd`, `nm` or `hs` may not get one (another writer
  used up the pool and the allocation failed). At 8edfb2003359
  (`POOL_DRY` "fault") that can happen at any page (`DryChoices`): what
  the lock hold added is taken back, the merged units too, and the write
  goes on as after a fault of the copy (`WDry`). At 1d8ea2b824be
  ("check") the write allocated pages of its own before the lock and
  looked before the first buffer of a hold whether those and the pool's
  covered it: if not, nothing went in under that hold and the same
  happened. At 102d49454d35 ("publish") it found out at the page that
  wasn't there: the head was stored for what the hold had added, the
  merged units stayed, and the rest went in by a reservation without the
  lock. A writer whose memory never needs a fault copies without the
  lock in a step of its own (`W_FCopyTask`): its allocation comes back,
  with `nm` the first page of it may fail (-ENOMEM).
- A buffer whose ->release() may sleep (`sl`, made by a splice() into
  the pipe whose role has `sm`: an SMC socket, lock_sock()) is taken out
  of the ring and released with the lock dropped: by a read under the
  lock (`RRelease`, `r_rel`), by a read that copied a claimed batch
  (`RFRel`, `r_frel`) and by a splice() out of the pipe after
  ->write_iter() (`DRel`, `d_rel`). The release is an environment step
  of kind "msleep". A read takes no more than the pipe holds at the
  drop; the one under the lock goes on with the head it read before the
  release (`RRelock`, `sv`: the buffers behind the released one, counted
  down by the steps of the others in `Commit()`). Inside a batch the
  rest of it stays claimed and the count stays, so that it counts from a
  tail that moved on (`Claims` allows that with `R6`).
  pipe_shrink_wait() takes no more of the count than the pipe holds
  (`CLAIM_DROP` "clamp", `ZShrink`); 102d49454d35 ("keep") computed
  usage - claimed unsigned. `seriesr6f/` ("fit") sets the count to what
  is left of the batch before the drop instead, which ends the claim
  when nothing is left, and the pipe_unclaim() after the relock then
  writes 0 over whatever is there (another claim, or a tail kept for
  someone).
- An empty pipe without writers is EOF for read() whatever the claim
  count says, a signal ends a wait on an empty pipe with -ERESTARTSYS,
  and pipe_poll() looks at the claim, and leaves its mark, only for a
  pipe that isn't empty (`EMPTY_EOF`, `REmpty`, `PollOK`, `PollMark`;
  102d49454d35 looked at the claim of an empty pipe too). A release that
  leaves the pipe empty without writers wakes rd_wait and sends SIGIO
  after the unlock, before the release (`DROP_WAKE` "eof",
  `DropWakeEof`). `seriesr6g/` does that only for a mark (claim_waiters)
  and with the lock held, as pipe_unclaim() does ("gated"). A reader
  whose role has `pt` does the pipe_poll() of epoll_wait() in two steps:
  head and tail, then the claim and the writers (`E_RPoll`; layout
  `lrelt`).
- F_SETPIPE_SZ allocates its ring without the lock on its first pass
  (`z_alloc`) and decides again after a killable relock (`ZSetSize`).
- /dev/fuse allocates its array before the lock for what the pipe holds
  then (`xa`) and again without the lock if it holds more once the claim
  is gone (`x_alloc`, `XTake`).
- A splice() out of the pipe sizes its vector without the lock before it
  starts and grows it only after ->write_iter() (`nb`, `NbGrow`), from
  ->ring_size (`VEC` "ring"; 102d49454d35: ->max_usage, "maxu"); the
  first time it finds data it takes no more than the pipe holds then
  (`DHas`).
- `hs` makes no sleep with the mutex held.

New checks: `WholeWrite`, a write that fits goes in whole: nothing of
another writer ends up inside it (`write-split`, as before) and nobody
takes a part of it before the rest is in (`write-seen`, checked in
`Commit()`; mainline's write now marks a wait for room as `split`, as
the series always did); `eof-with-data` for a splice() out of the pipe
that returns 0 with data in it; `busy-shrink` for a blocking
F_SETPIPE_SZ that gets -EBUSY while the buffers nobody claims fit;
`read-spin` for a read that gets no EOF from an empty pipe without
writers because of a claim while its wait is over at once for it;
`ClaimOwned` (series) for a snapshot of claimed buffers whose claim
somebody else ended; `NeverWriteTorn` (series), the witness of a write
that drops the lock with a part of itself in the pipe. `NoOtherBad` is
`NoBad` but for `eof-with-data`. Layouts `dry`, `ldry`, `rel`, `lrel`,
`lrelt`, `reld`, `relz`, `rel2`, `relsig`, `lrelsig`, and `relen`,
`dryen` for CanStep() and CanEnv(). Before r6 the release of an `sl`
buffer is no step of its own in these layouts: its sleep with the mutex
held is what `hs` stands for (`lhsr`).

Not modelled: the page array of a write, pipe_fasync() under the inode
lock, virtio_console and watch_queue_set_size() (they allocate before
the lock and drop nothing), vmsplice() to memory and splice_to_socket(),
and an empty buffer whose ->release() may sleep (SMC makes none).

Results: against the series before r6 the series moves five verdicts,
`lhsw_alone_w2`, `lhsw_alone_r1`, `lhsr_alone_w1` and `lhsr_alone_r2`
(M5 is gone, R6 in classify.md) and `lockd_sched` (S2 is fixed), all
from violation to pass, and no other; the state counts change in the
layouts with a splice() out of the pipe, F_SETPIPE_SZ, /dev/fuse, a
write whose pool may run dry or a buffer whose ->release() may sleep.
The new checks hold in the series: `WholeWrite` (`dry_whole`,
`nomem_whole`, `hsw_whole`), eof-with-data, `ClaimOwned`, busy-shrink
and read-spin (`reld`, `relz`, `rel`, `rel2`, `relsig`, `mix_rel`),
`NoLostWakeup` (`ldry`, `lrel`, `lrelt`, `lrelsig`), `SigServed` and E1
next to a release (`lrelsig_served`, `relsig_e1`); CanStep() and
CanEnv() hold for the new steps (`relen_enabled`, `dryen_enabled`) and
for those r6 changes (`eturn`, `eturnz`, `killd`, `resizec`).
`lrel_alone_r1`, `lrel_alone_r2` and `lrelsig_alone_r2` fail in every
model: the socket's data may never come, and a read until EOF waits for
it. At 102d49454d35 (`seriesr6a/`) the checks find P6, V6 and K6 of
classify.md, all fixed since; the alternatives for the claim count and
the wakeup of the readers fail as K6 says (`seriesr6f/`, `seriesr6g/`).
The pages of a write at 1d8ea2b824be (`seriesr6c/`) give the same states
as at 8edfb2003359: what a hold adds before a page fails is taken back
in the same step, so it comes to the same as finding out before the
first buffer. Mainline moves no verdict; its state counts grow where a
write waits for room, which carries the split mark now. The design moves
none either.

## tee() and splice() between pipes, aio, io_uring

- Role `k`: tee() (link_pipe()) or, with `mv`, splice() from the pipe to
  another pipe (splice_pipe_to_pipe()), as consumers of the modelled
  pipe, their input. ipipe_prep() waits for data on an empty pipe
  (interruptibly, -ERESTARTSYS; before the fixes the series also waited
  for data nobody claimed), then the double lock and the link or the
  move; the series takes its locks killably and, with the fixes, waits
  for a claimed input in opipe_prep() with pipe_double_wait_unclaimed()
  (the turn, asking in the wait, -ERESTARTNOINTR); a non-blocking caller
  gets -EAGAIN for a claimed or kept tail. The output pipe always has
  room and a reader, and its lock blocks nobody: there is one such task
  per layout, and only they take both locks, in the order of the
  addresses of the pipes (pipe_double_lock()), so the two locks can't
  deadlock in what is modelled.
- `rx`: an aio read (io_submit(), synchronous in the submitting task) or
  io_uring's blocking read in an io-wq worker. Every restart code ends
  the call with -EINTR (aio_rw_done(), io_fixup_restart_res(), the same
  at 55b53566aca7 and 0c469572ef00). For io-wq the signals are the
  cancellations.
- io_uring's default path is an `nb` read that waits with `poll`: pipes
  set FMODE_NOWAIT (create_pipe_files()), so io_uring reads with
  IOCB_NOWAIT, arms a poll on -EAGAIN and retries when woken. Mainline's
  anon_pipe_read() takes the pipe mutex with mutex_lock() for
  IOCB_NOWAIT too (fs/pipe.c:301-437 at 55b53566aca7), as for
  O_NONBLOCK. The wakeups of the claims and the turn carry no key
  (pipe_unclaim(), pipe_hand_over() at 0c469572ef00: wake_up_all()), so
  the poll mask filters none of them.
- `rs` (stops, freezes): see the fixes of E1 and C1.

Results (the classes are in classify.md):

- tee() and splice() between pipes: C1 (`teec_c1`, `p2pc_c1`) and E1
  (`teesig_e1`, `teefrz_e1`) hold in mainline and the series and fail in
  the series before the fixes and in the design. Invariants, deadlock,
  `TurnHeld` and `HandoffSane` hold with signals and fatal signals;
  `lteefrz_served`: a stop or freeze of the splice is served in the
  series and the design, in mainline it waits behind a stalled holder of
  the mutex (M4).
- aio and io-wq (`aiord`): E1 stays (E2): the restart codes become
  -EINTR; it shows in `aiord_e1`, not in the outcomes.
- io_uring (`iourc`): no lost wakeup (`iourc_live`) in any model; C2: the
  read can starve next to a splice() that keeps failing and is retried
  at once, in the series before and after the fixes and in the design,
  not in mainline (`iourc_c1`, evidence/turn/iourc_c1-series.txt).
  io_uring bounds its retries, see "io_uring's retries" below.

## The single series

The series is one series now, df92a697492d: the claims and the rest of
the series as above, the wakeups after the unlock, turns in arrival
order, the head a call remembers, and the pipe lock as a spinlock on top
of all of that. `series/` is that series without the spinlock (the
pipe mutex), `seriesspin/`, `seriesspinf/` and `seriesspinb/` add the
spinlock. What changed since r6, as the model has it, follows. The
switches stay, so the variants of the steps in between can still be
made, and those that ran keep their results in RESULTS-<variant>.txt.

pipe_release() takes the pipe lock to drop the counts and to wake and
signal both sides, as mainline does. The model's `Release` was always
one step, so nothing changes there. A release has no place in the order
of arrival of a lock that keeps it (`LOCK_FIFO`): it can go ahead of a
task that queued for the lock first, which only adds interleavings.

### Wakeups after the unlock

- `DEFER`: the wakeups of claims, turns and reservations are owed until
  the unlock (pipe->wake_pending). The step of the hold records them,
  the task does them in its step after the unlock (`post`), and the
  others may run in between. SIGIO to the readers is decided when the
  claim ends (`UnclW`), not at the end of the hold: a hand-over or a
  claim later in the same hold doesn't take it back.
- `COALESCE`: an owed wakeup of rd_wait goes if the hold claimed the
  tail again, and the mark (claim_waiters) stays.
- `QUIET`: the same if the hold handed the tail over and wakes the next
  turn by name. `QUIET_SIG` drops the SIGIO with it, as a prototype did
  (Q7 in classify.md). With turns in arrival order the tail is handed
  over at the unlock, which wakes the next turn by name in place of the
  owed wakeup itself, so `QUIET` has nothing to do there
  (`eturn_witness_quiet` passes).
- `TARGET`: a hand-over wakes only the task it names, by
  wake_up_process() ("turn" in `Post`). `RDSIG` FALSE sends no SIGIO
  with the wakeup an unclaim owes, as a control (`seriesspinx/`).
- `END_DEFER`: the wakeups of pipe_end_reserve() are owed until the
  unlock too. The keyed wakeup of the writers and their SIGIO come after
  it (PIPE_WAKE_SPACE, PIPE_WAKE_SPACE_SIGIO; `wr1D`, `sigwD`). Whether
  to wake is still decided in the same hold.

`seriesw/` added these to the series at c0d1a8d852ea, and no verdict
differed from the series' (RESULTS-seriesw.txt). So `seriesw3/` (`DEFER`
alone) and `seriesw4/` (with `COALESCE` and `QUIET`), made to tell which
of them a difference came from, never ran.

### Turns in arrival order

A task that has to sleep because the tail is claimed queues one entry
(`tq`, `Ask`, pipe_ask_turn()). The entry stays where it is while the
task sleeps and wakes up for a tail claimed again, and goes when its
task stops sleeping for a claimed tail (`LineWait`, `Leave`): the tail
was free, the pipe was empty (a read then waits for data in mainline's
exclusive wait, without an entry, `RdWaitOK`), or a signal or a fatal
signal ended the wait. Every look of a task in line marks the claim
(claim_waiters), on an empty pipe too, as pipe_claimed() does
(`LineMark`). Nobody asks for a free turn any more (`TurnFree`).

At the unlock, when a claim or a turn ended in that lock hold with a
mark, the tail isn't claimed again and data is left, the first in line
gets the tail (pipe_hand_over() in __pipe_unlock_wake()). The grant
marks its wait entry done (WQ_FLAG_DONE) and takes it out of the line,
the tail is kept for it (`ho`, PIPE_CLAIM_HANDOFF) and it is woken by
name after the unlock. The other waiters stay asleep, the mark stays and
so does SIGIO. Otherwise the whole line is woken as before.

An entry in line has a wake function of its own (pipe_turn_wake()). It
does nothing for a wakeup with a poll key, the ones for data or room.
Only the wakeups without a key wake it: a claim or a turn that ended
without a hand-over, and a reader or writer count that changed. A task
whose entry was taken out of the line only gets the wakeup by name
(`Asleep2`).

`TURN_ENTRY`: whose turn it is lives in the waiter's own wait entry
(`gd`, `Owns`), there is no pipe->claim_next. A waiter looks at its own
entry first: done means the turn is its (it doesn't call pipe_claimed()
then, so it leaves no mark), then not claimed means a free tail, then a
signal means it drops out (`LineOK`, `LineLook`). HANDOFF is a claim for
everybody (`ClaimedFor`). Its relock ends the turn with pipe_unclaim()
(`EndTurn`), and a task that drops out decides on its own entry too: not
done, the entry goes; done, it takes the lock and ends the turn, and its
unlock hands the tail on. Without `TURN_ENTRY` the turn is
pipe->claim_next (`cnext`) and pipe_claimed() makes an exception for the
task it names. The two describe the same states (How the results
were made).

`seriesfifo/` was that with claim_next, on the series at c0d1a8d852ea
with the wakeups after the unlock. `seriesfifos/` handed the tail over
where the single slot did (`FIFO_TURN` "site"): at the end of a
claimer's call (`Grant`) and when a task that got the tail drops out
(`T_Drop`), F9 in classify.md. `seriesfifon/` was `seriesfifo/` without
the pass-on of an exclusive wakeup that isn't used (`FIX_PASS_ON`), as a
control. Without it a reader that was woken alone and leaves data behind
doesn't wake the next sleeper for data, which stays asleep: `lrd_live`,
`lrd_fixed`, `lpass2_live` and `lpass2_fixed` failed there
(evidence/turn/lrd_live-seriesfifon.txt) and held in `seriesfifo/`.
`lpass_live` and `lpass_fixed` held in both, and so did `lpass31_live`
and `lpass31_data`: with one slot the writer wakes the sleeper after
every write, so they don't need the pass-on. With two slots
`lpass3_live` failed in `seriesfifon/` as well (70301732 distinct
states, with claim_next) and held in `seriesfifo/`, a task at a time
(`lpass3_live_<task>`, 67860964 distinct states each, with the turn in
the waiter's entry).

New checks: `TurnQueued` (a queued task is in its call, once, and isn't
the one whose turn it is), `TurnOrder` (the tail goes to the first in
line), turn-overtake in `NoBad` (after a claim or turn ended with data
left and the whole line was woken, a task in line takes the tail ahead
of one before it), `NeverTurnRace` (the whole line woken with data
left), `GrantSane` (one waiter at most has the turn, only while the tail
is kept for it), `HandoffBacked` (a tail kept for someone has a waiter
whose entry is done, and that waiter is awake or its wakeup by name is
still owed), `TurnServed` with `TW` (every sleeper for a claimed tail
gets through or gets its turn) and `DataServed` (every sleeper for data
is woken). `TurnHeld` and `HandoffSane` look at the waiters whose entry
is done. `NoLostWakeup` looks at a sleeper in line as waiting for its
turn and at a sleeper for data as waiting for data (`WaitFor`). Layouts:

- `lturnk`: a read that may be killed, one that takes signals.
- `lturnn`, `lturnt`, `lturnz`, `lturnx`, `lturnn2`, `lturnt2`: the
  first turn goes to a task that claims nothing: a read into memory that
  is there, tee(), F_SETPIPE_SZ, /dev/fuse.
- `lturn1` (a write, a splice() out of the pipe and two reads, for ever)
  and `lpass31` (two reads that may fault, so claim, and a read that
  sleeps for data, for ever), with one slot and writes of 1 unit. A
  write that loops for ever without `Track` counts no units (`nx` in
  `W_Begin`): the count grew without a bound, and with it these layouts.

The liveness configurations check the temporal properties once, at the
end (`-lncheck final` in check.sh). TLC otherwise checks them again and
again while it explores, each time on the whole graph so far.

### Why a sleeper in line gets its turn

What `TurnServed` checks, with claimers that come back for ever
(`lturn1`), follows from three things:

- A task sleeps for a claimed tail only in line, and its entry keeps its
  place until the task gets the tail, gives up, or the pipe has nothing
  left for it.
- Every end of a claim or a turn with data left and someone in line ends
  in a grant at the unlock: the first in line gets the tail, its entry
  is marked done and taken out of the line, and it is woken by name.
  Nobody can take the tail in between, HANDOFF is a claim for everybody
  but the waiter whose entry is done. A claim ends when its copy is done
  and a turn when its task takes the tail or gives up, and faults and
  I/O end.
- A claimer that comes back finds the tail claimed or kept for someone,
  so it queues behind those that are in line already. So the task at
  place k in line gets the tail after at most k grants.

If a claim or a turn ends with nothing left in the pipe nobody is
granted. Everyone in line is woken, they wait for data in mainline's
exclusive wait, and who gets the data that comes next is a race, as in
mainline (`DataServed` checks that such a sleeper is woken).
`NeverTurnRace` checks that the whole line is never woken while data is
left. That is by design: the turns stay as they are, and an empty pipe
is the race for new data, as in mainline, with a fair lock or without
(N9 in classify.md).

### The head a call remembers

A consumer remembers the head and takes nothing past it for the rest of
the call (`RHEAD`). A read remembers it the first time it lets go of the
pipe lock: a fault or a confirm on the way to the batch path, a release
of a buffer whose ->release() may sleep, the copy of a loss record. It
goes on through the batch path after that. A splice() out of the pipe,
the generic splice and vmsplice() to memory remember it at their first
take (splice_from_pipe_next()). That replaces pipe_tail_bytes() and its
byte caps (`TailBytes`), the merge into the last buffer included.
F_SETPIPE_SZ keeps head and tail, so the head a call remembers stays
good across a resize, and so does the one a read had before a release
(`SvNext`).

The model counts the buffers up to the remembered head (`rh`). Every
step that takes buffers out counts them down (`Removed()`), and the
calls stop there in `RLoop` (the claim batch too), `DHas` and `SFeed`
(`RhLeft()`). A call that stops at its head with data behind it is
"capstop" (`NeverCapStop`).

The check: with `Track` every buffer gets an id when it comes in
(`NewIds()` in `Commit()`, a merge keeps it), and a call remembers the
id of the last buffer with its head (`rmax`). cap-overrun (in `NoBad`):
a capped call takes something from a buffer with a larger id, or a step
makes it claim one. A claim the call already holds may count from a
tail that moved on while it releases a buffer without the lock
(`CLAIM_DROP` "clamp", see r6). That covers buffers it doesn't take, so
it doesn't count. A read that ignores its head fails the check in 16
steps (evidence/head/rhm_safe-mutation.txt), and a splice() out of the
pipe next to it passes.

Layouts `rhm` (writes that merge into the last buffer next to a read
that may fault), `rhd` (a splice() out of the pipe), `rhu` (vmsplice()
to memory next to an SMC socket's splice()s), `rhz1` and `rhz2`
(F_SETPIPE_SZ to more and to fewer slots next to a read that may fault).
`seriesrh/` was `seriesfifo/` with the head.

### The feed

Role `s`: splice() to /dev/null, which stands for the actors of
__splice_from_pipe() (splice_from_pipe_feed()), and vmsplice() to memory
whose copies don't fault (`um`, pipe_feed_user()). With the lock held it
takes the buffers at the tail one at a time. A used-up buffer whose
->release() may sleep (`sl`) leaves the ring and is released with the
lock dropped (splice_release_tail(), `SRelTail`, `s_rel`). After that
the feed goes back to splice_from_pipe_next(), which looks at the claim
first, or ends the call if it is done (`FEED_HANDBACK`). 3db2cd439e7e
went on with whatever buffer was at the tail, claimed or not (F8 in
classify.md). Layouts `feedrel`, `feedrelu` (`um`) and `lfeedrel`.

### No release that sleeps

`REL_SLEEP` FALSE: no ->release() sleeps. SMC's was the only one that
did (lock_sock()). It puts its pages at release time now and leaves the
rest to a work item, so a splice() from an SMC socket (`sm`) makes
buffers like any other and nobody drops the pipe lock to release a
buffer. The steps of the sleeping release (`r_rel`, `r_frel`, `d_rel`,
`s_rel` and their relocks) stay for the variants before. read() and
poll() don't treat an empty pipe with a claim on it apart any more
(`EMPTY_EOF` FALSE): read() returns EOF only without a claim and without
writers, and poll() looks at the claim first. That also makes
`rhu_witness_capstop` pass in `series/`. The cap stop needs a lock drop
in the middle of a feed, and `series/` has none without the sleeping
release and with `HOLD_REL` 0. It is still reached in `seriesspin/` and
`seriesspinb/` (`HOLD_REL` 1, the kernel's PIPE_HOLD_RELEASE break), and
in `rhm`, `rhd` and `rhz1`.

`EmptyNoClaim`: whenever nobody holds the pipe lock, an empty pipe has
no claim on it and no tail kept for anyone. Every configuration of the
series checks it, and a layout that only has liveness configurations
gets a safety-only `<layout>_noclaim` for it. `rel_relsleep` turns
`REL_SLEEP` and `EMPTY_EOF` back on and has to fail it: a release that
sleeps under a claim leaves the pipe empty with the claim on.

## The pipe lock as a spinlock

`seriesspin/`, `seriesspinf/` and `seriesspinb/` are the series with the
pipe lock as a spinlock_t, the end of the single series (4908b6f93d66 on
b4fe70083e45, and df92a697492d). The switches:

- `SLEEPLOCK` FALSE and `SPIN`: nothing sleeps with the lock held, and
  the watch queue posts with the pipe lock held, `y_post` is a lock
  step.
- The lock is taken in any order, as the configuration says
  (`LOCK_FIFO`): a test-and-set lock and the pv qspinlock may do that,
  and for the safety checks it covers the order of arrival too.
  `seriesspinf/` takes it in the order of arrival, as the native
  qspinlock does, and runs the liveness configurations only.
- `HOLD_BYTES`: a read copies at most that much with the lock held and
  the rest through claims, as after a fault (`RLoop`). A read whose
  memory doesn't fault then copies without the lock in a step of its own
  (`R_FCopyTask`). A hold that has room for more of a write than that
  copies none of it with the lock held: the write takes the way of a
  fault at the first page of the hold, a reservation round (`WBound`,
  `WFault`).
- `HOLD_BUFS` (`seriesspinb/`): a hold walks at most that many buffers.
  That bounds every reservation (a write's round, splice() and
  vmsplice() into the pipe), the batch of a splice() out of the pipe,
  and tee() and splice() between pipes per call (`BufsCap`). A consumer
  that lets go of the lock still ends at the head it remembered.
- `HOLD_REL`: past that many released buffers in a hold the feed lets go
  of the lock once and goes back to splice_from_pipe_next()
  (`s_hrelock`), as a splice() out of the pipe does after
  PIPE_HOLD_RELEASE. A splice() out of the pipe to a file or a socket
  does the same in __pipe_consume_claimed() if more of what
  ->write_iter() took is left, with the claim still on (`d_hrelock`).
- `KILLABLE` FALSE: nothing waits for the lock killably.

The kernel's bounds are 64 KiB, 256 buffers and 32 releases. The model
has `HOLD_BYTES` 1, `HOLD_REL` 1 and, in `seriesspinb/`, `HOLD_BUFS` 1,
so that they bite in pipes of two slots. Witnesses (`SAW`):
`NeverCoalesce` and `NeverRewake` (`lclaim`), `NeverTurnWake` (`eturn`),
`NeverBoundSplit` and `NeverBoundSeen` (`dry`, `seriesspinb/`). A write
that fits but that `HOLD_BUFS` keeps from going in in one round is
marked (`bs`) and split, so `WholeWrite` looks only at the writes that
need at most `HOLD_BUFS` slots (B7 in classify.md).

New layouts and checks for SIGIO:
- `lasync`: a reader that may fault next to an O_NONBLOCK reader with
  O_ASYNC that waits for SIGIO, `NoLostWakeup`.
- `asyncho`: an O_ASYNC reader turned away by a claim that is handed
  over. sigio-lost (in `NoBad`): a hold that ends a claim with data left
  at the unclaim, and doesn't end with the tail claimed again, sends
  SIGIO to such a reader, at once or after the unlock.

## io_uring's retries

io_uring reads a pipe with IOCB_NOWAIT, arms a poll on -EAGAIN and
issues the read again when woken. It bounds that: after APOLL_MAX_RETRY
arms the read goes to io-wq, where it blocks and asks for its turn like
any read. Role `rb`: a read that doesn't block blocks after that many
-EAGAIN in a call (0: never), `iou`: woken, an EPOLLET wait issues the
read again without looking at the mask (io_uring's oneshot poll). Layout
`iourcb` is `iourc` with `rb` 2 and `iou`. `iourc` stays for a file that
is O_NONBLOCK or a read with RWF_NOWAIT, which io_uring ends with
-EAGAIN after the retries (C2 in classify.md).

## Performance changes

`seriesb2/` was the series (with `R6`) and `B2`, a performance prototype
for vmsplice() on 5b05601c80d9: after wait_for_space(), want =
min(pages, pipe_room()); if get_user_pages_fast_only() gets all of them
(a free choice of the model) they are linked in the same lock hold,
without a reservation, and only a short call leaves the nospace mark and
calls pipe_end_reserve(); otherwise the call reserves want slots and goes
on as before (`VFast`, `VReserveF` in PipeSeries.tla). It ran every
configuration of the series whose layout has a vmsplice() (vms, vmsf,
short, lshort, lvms, lvmsr, starvev, calmv, calmwv, lepoll and lpoll),
and `diff.py series seriesb2` compared them. No outcome or verdict
differed (RESULTS-seriesb2.txt). B2 is part of the single series now
(`B2` in `SERIES` in gen-cfgs.py).

`lepoll_fixed` and `lpoll_fixed` (`NoLostWakeup` with a write() that
waits for room with EPOLLET or poll(), next to reservations and a
vmsplice()) ran on `seriesb2/` only, because no task in them was one
that r6 changed. They run on `series/`, `seriesspin/`, `seriesspinf/`
and `seriesspinb/` now (`BIGOK`), every variant of the single series but
the SIGIO control. The wakeups after the unlock, coalesced and handed
over quietly, and the bounded holds of the spinlock change when such a
waiter is woken, and a waiter with EPOLLET that misses a wakeup sleeps
although there is room. A prototype before B2 lost such an edge. On the
final series both hold in all four. `lepoll_fixed` has 6044521 distinct
states on `series/`, as on `seriesb2/`, 13498568 on `seriesspin/`,
14535037 on `seriesspinf/` and 9882802 on `seriesspinb/`, and
`lpoll_fixed` has 7373823, again as on `seriesb2/`, 14090470, 15183881
and 9781605.

pf-A2 (a task whose last copy faulted skips the copy with page faults
disabled) needs no switch: the series model already lets every copy of a
task that may fault take the fault path at once (`FaultChoices`, fk = 0,
in `RLoop` and `WLoop`), so A2's runs are runs of the series model.

## The projection

`obs[t].s`: every call of t that returns a count to userspace, with the
count and the data, the units a read or a splice out of the pipe got or
the units a write, vmsplice() or splice into the pipe put in.
`obs[t].f`: the set of the errors t's calls returned and of what
epoll_wait(), poll() and SIGIO told it; a set, because a task may retry
for as long as the others take. A call that is restarted or ended by a
fatal signal returns nothing. With `OBS` the model prints `obs` and which
tasks are done in every state in which no task can take a step
(`Report`), and `outcomes.py` turns that into one line per outcome:

    r1: r=1{f1.1} r=1{w1.1} r=1{w1.2} r=0 done | w1: w=2{w1.1 w1.2} [epoll:out w!EAGAIN] done

A task that is not done at the end waits for good (`BLOCKED`).

## The configurations

`gen-cfgs.py` writes `base/`, `series/` and `design/`, the same
configuration under the same name in each, from the layouts of
`../../unlocked-io/tla/gen-cfgs.py` (but the FIFO copies and the two
layouts of three slots for poll(), whose liveness runs take an hour),
those of `../../spinlock/tla/gen-cfgs.py` for the design, and the six
layouts of kernel/pipe/mainline that unlocked-io doesn't have:

- `<layout>_safe`: the shared invariants, and no deadlock in a layout
  whose tasks all end;
- `<layout>_obs`: the outcomes of a layout whose tasks all end;
- `<layout>_live`: `NoLostWakeup` where page faults, I/O and the start of
  a call may never happen: nobody who could take the lock sleeps on room
  or data that is there;
- `<layout>_live_<task>`: `NoLostWakeup` for that task alone
  (`NoLostWakeupOf`), so the liveness check of a big layout can be split
  over several runs (`lpass3`);
- `<layout>_alone_<task>`: `Done_<task>` where the task's own page
  faults, I/O and calls all happen and the others' may not: can a stall
  of someone else keep it from ending;
- `<layout>_done_<task>`: `Done_<task>` where nobody's have to;
- kernel/pipe/mainline's configurations under their names there
  (`starve_wf`, `calmw_fifo`, ...): F5 and its controls with the three
  locks, the invariants, `NoLostWakeup`, the fairness checks, and in the
  base model the witnesses that need none of PipeMain's places;
- in `series/`, its variants and `design/`, every configuration of the
  focused model with every protection on, under its name there; those of
  the two layouts for poll() only in `series/`, `seriesspin/`,
  `seriesspinf/` and `seriesspinb/` (`BIGOK`, see Performance changes).

## Checks of the models

- When this directory was made (7066ff4), `series/` gave every
  configuration of unlocked-io the same verdict and every pass the same
  number of states, and `design/` those of the spinlock model: the
  shared module changed nothing. From r5 on `series/` has `R5`, from r6
  on `R6` too, and both change counts. What `series/` gives now is in
  RESULTS-series.txt (How the results were made).
- `base/` gives kernel/pipe/mainline's configurations the verdicts they
  have there, 91 of its 97; the other six are witnesses of its own
  bookkeeping of wakeups.

## How the results were made

- `base/` and `design/` ran again in full, on the spec as it is now,
  from 2026-12-15 to 2026-12-17. Every verdict is the one before, and so
  is the number of distinct states of every configuration that holds,
  but for `starvea_enabled` and `starvea_enabledfifo` of `base/`: they
  have 11472 and 12597 now, as `starvea_safe` and `starvea_safefifo`
  have in the same layout, and had 10640 and 11741 from a run on an
  older spec. Where a configuration fails, the count depends on where
  TLC finds the error, so it isn't compared. New, with their first
  results: `eturn_enabled`, `eturnz_enabled` and `lasync_live` in both,
  and `tee_enabled`, `vmsf_enabled`, `lturn1_reads`, `lturn1_readssf`,
  `lturn_reads` and `lturn_readssf` in `base/`.
- `series/` and the spinlock variants ran with claim_next (`TURN_ENTRY`
  FALSE), but for the configurations of the next three points. The turn
  in the waiter's entry describes the same states: a waiter whose entry
  is done is the task claim_next names, and no step looks at one without
  the other. The two give the same verdict and the same number of
  distinct states in 510 configurations: all 257 safety configurations
  of `seriesfifo/` against the same with the entry, and 128 on each of
  the series and `seriesspin/`, one per layout (the safety configuration
  where a layout has one, else a liveness one; every layout but the four
  that loop for ever and the three made for the self-checks).
- The configurations that check `TurnServed` (`TW`) ran again with the
  entry and `te`. `te` (a claim or turn ended with nothing left while a
  task waited in line) is a history variable: it splits states the
  others don't tell apart, so the counts grow. The earlier runs checked
  what is `TurnServedAll` now. `lturnn_served` and `lturnk_served` held
  then as they do now: `lturnn_served` had 588215 distinct states on the
  series (RESULTS-seriesrh.txt), 661364 on `seriesspin/` and
  `seriesspinb/` and 736516 on `seriesspinf/`, where it has 633495,
  706644 and 784868 now, and `lturnk_served` had 8443761 on
  `seriesspin/` and `seriesspinb/` and 9598982 on `seriesspinf/`, where
  it has 8903837 and 10112778. `lturn1_served` failed then, as
  `lturn1_servedall` does now (N9 in classify.md).
- `lturn1` and `lpass31` (`_live`, `_data`, `_reads`, `_readssf`),
  `lepoll` and `lpoll`, and the self-checks ran with the entry only.
- `lturn_live`, `lturn_reads`, `lturn_readssf`, `lpass3_live` and
  `lpass3_data`, with two slots, take many hours each and didn't run on
  the series and the spinlock: their one-slot forms did (`lturn1_live`,
  `lpass31_live`, `lpass31_data`, and `lturn1_reads` and
  `lturn1_readssf` on the series). `lpass3_live` ran on `seriesfifo/`
  and `seriesfifon/` (Turns in arrival order).
- `CommitE` binds the argument of `Commit()` once (`\E s0 \in {x}`): TLC
  evaluated it again at every use inside `Commit()` when it computed
  ENABLED, which made the self-checks take hours to days. It changes how
  TLC evaluates, not what the spec means. 30 configurations on the
  series, `seriesspin/` and `seriesspinb/` give the same verdicts and
  counts as their runs with `Commit()` and claim_next, and so does
  `lturn1_served` with the entry and `te` (9679580 distinct states with
  `seriesfifo/`'s switches, 10270572 with the series'). `CommitA` in
  PipeDesign.tla binds its argument the same way. The six
  `starve*_enabled` configurations of `design/` ran with it: without it
  they were about 30 times slower than the runs before.
- The self-checks ran again with `CommitE`: every `_enabled` and
  `_enabledfifo` configuration, and CanStep() split by the kind of step
  (`_enk`: the waits, post, leaving and the rest, with CanEnv(); `_enl`:
  the steps that take the lock) for ten layouts, 42 per model, on the
  series, `seriesspin/` and `seriesspinb/`. All hold. `TaskStep(t)` is
  the disjunction of `TaskStepK(t, k)` over the kinds and `CanStep(t)`
  that of `CanStepK(t, k)` by construction (`KindOf`), so the split
  checks are the whole check.
- check.sh gives every run a fingerprint function (`-fp`) and writes it
  into the log, and a run that resumes from a checkpoint takes the one
  its log records. Before that, TLC drew a new one for each resumed run,
  so the states it recovered didn't match the ones it found: those runs
  were made again from the start. Two results come from resumed runs,
  `lturn_served` of the series and of `seriesspinb/`, each with the
  fingerprint function of the run it resumed. Each search ends at the
  number of distinct states the run it resumed had found, and the
  liveness check goes over as many states as that run's did: 35155100
  and 140620400 for the series, 47323292 and 189293168 for
  `seriesspinb/`, as in the run of `seriesspin/`, which wasn't resumed.

## Running

    python3 gen-cfgs.py                    # base/, series/, design/
    ./run.sh base; ./run.sh series; ./run.sh design
    ./diff.sh                              # base-series, series-design, base-design
    ./outcomes.py base rw                  # the outcomes of one layout
    ./blame.py base lclaim_alone_w1        # who sits where over a lasso

`run.sh` runs a model's configurations `MAXJOBS` at a time with 2 workers
each and writes `<model>/logs/summary.txt`; on jens pin it with `taskset`.
`diff.py a b` prints per layout the outcomes only one model has and the
verdicts that differ. Every difference has a line in
[`classify.md`](classify.md): intended (with the commit), unintended
(with the trace and the code), or an artifact of the model; one that
hasn't is marked NEW.

## The code map

codemap.tsv names the C code behind every step of PipeSeries.tla and
PipeBase.tla, and behind the operators of PipeCommon.tla they share: the
file, the function, the part of it that the step does and its lines, for
the series at 8a729b4eefec and for mainline at 55b53566aca7. The bounds
of a lock hold (`HOLD_BYTES`, `HOLD_BUFS`, `HOLD_REL`) map to their
macros. Every row has a hash of the whole function, from the comment
right above it to its closing brace. The lines are for people, the hash
decides. A step that no kernel code does has `-`: a signal, a fatal
signal, a sleep with the pipe lock held in the series and the claim wait
in mainline. The functions were looked up with semcode at those commits,
and the file and the lines of each one agree with what semcode says.
semcode doesn't index `PIPE_HOLD_BUFS` and `PIPE_HOLD_RELEASE`, which
are plain numbers.

Run it on every new state of the series, and on mainline when the base
model moves to it:

    ./codemap.py --repo <kernel tree> <new state>
    ./codemap.py --repo <kernel tree> --from <old state> <new state>
    ./codemap.py --repo <kernel tree> --model base <mainline>

It prints every function that changed, is gone or was renamed, with the
steps that model it, and exits with 1 then. Every step it prints gets
checked against its code, and the model or the map changes where it has
to. Then `--update <new state>` moves the rows there: new hashes, and
the lines move with their function. In a function that changed the lines
of the parts need a look.

From a2f51d7a56f0 to 258a2ff8aaf4 it flags `PIPE_HOLD_BYTES` alone, 64
KiB on every page size now, which the model's bound of one unit doesn't
see. Against v7.4-rc7 nothing of mainline's map changed.

## Adding a layout

Add it to `LAYOUTS` in `../../unlocked-io/tla/gen-cfgs.py`, or for a
layout only the comparison needs to `MLAYOUTS` here, run `python3
gen-cfgs.py`, the three models and `./diff.sh`, and classify what it
prints.
