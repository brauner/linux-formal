# Classified differences between the models

Every difference `diff.py` reports between two models has a line here,
keyed `<layout>:<model a>-<model b>`; one that hasn't is marked NEW.

- by design: the change is what the message of the commit that causes it
  says userspace will see (quoted); the commits are those of
  work.pipe.mutex.legible a5847e22f0ed, the design's steps those of
  its write-up;
- open: the change is in no commit message or design step; whether it is
  intended is his call, these go to him;
- artifact: a difference the code doesn't have, with why (none so far).

The evidence of an outcome that only one model has is in
[`evidence/`](evidence/): the trace to it in the model that has it (a
configuration whose invariant the outcome breaks, `witness.py`), and the
run of the other model, which checks every state and doesn't reach it.
For a verdict that differs, `evidence/alone/` has the lasso and
`blame.py`'s summary of who sits where over its loop. Line numbers are
those of mainline 55b53566aca7 (base) and of 0d883480335a (series code,
the same lines at a5847e22f0ed for these functions, semcode).

## The classes

Each one: what userspace sees, where the models show it, and what causes
it.

- **M1, reservations.** A non-blocking write(), tee() or vmsplice() gets
  -EAGAIN or a short count, and poll() and epoll report the pipe as not
  writable, while a splice() into the pipe holds the room it set aside
  for reading its source (all the free slots if the source is a socket,
  so even next to an empty pipe), where mainline made the caller sleep on
  the pipe mutex until the splice had read its source and then let it
  write; the refused caller gets EPOLLOUT, POLLOUT or SIGIO when the
  reservation ends. Layouts `edge`, `poll`, `pollfirst`, `sigio`, `tee`,
  `short`, `fshort`; witness evidence/base-series/edge-1.txt. Caused by
  "pipe: let a splice reserve room in a pipe" and "splice: read into the
  private pipe when filling a pipe from a file"
  (splice_read_slots() fs/splice.c:1321-1329: a socket reserves
  everything). By design per their messages: "They wait for that like
  for any other full pipe or get -EAGAIN and poll() doesn't report the
  pipe as writable", and for sockets "that is all the room there is";
  the wakeup per "pipe: tell whoever was refused room when a reservation
  ends".
- **M1, the resize.** A non-blocking F_SETPIPE_SZ that shrinks the pipe
  gets -EBUSY while a splice() holds the room it would remove, and
  EPOLLOUT when the reservation ends, where mainline slept on the mutex
  and then resized. Layout `resizenb`; witness resizenb-1. By design per
  the message of "splice: read into the private pipe when filling a pipe
  from a file": "F_SETPIPE_SZ that makes the pipe smaller waits for as
  long as the socket has nothing, or fails with -EBUSY if it doesn't
  block".
- **M1, readers go on.** A reader takes data while a splice() reads its
  source, so the splice's data can land after data that came later in
  mainline's order. Layout `fill`; witnesses fill-1, fill-2. By design
  per the same message: "Readers, open() and close() aren't affected.
  Before all of them slept on the pipe lock."
- **M2, a write that faults.** A write() whose memory needs a page fault
  sets its room aside and puts its data in later, so a write that comes
  after it can land first, and a write of more than the room that is
  left can have another writer's data between its parts. Layouts `big`,
  `rw`, `efault`; witnesses big-1, rw-1, rw-2, efault-1. Caused by "pipe:
  don't take page faults with the pipe locked when writing". Open: the
  message promises that "a write that fits into the pipe has always gone
  in as a whole ... So that has to stay as it is", which holds
  (`write-split`); it doesn't say that the room another writer set aside
  is what can keep a write from fitting.
- **M3, a read that faults.** While a read() copies into memory that
  needs a page fault, writers add to the pipe; a reader that is killed
  then leaves a writer that wrote meanwhile with its count and the next
  write with -EPIPE. Layout `kill` (also `rw`); witnesses kill-1, kill-2.
  By design per the message of "pipe: don't take page faults with the
  pipe locked when reading": "Writers can add to the pipe while the read
  copies."
- **M4, nobody waits for a stalled holder.** A task never waits for
  someone else's page fault, ->write_iter(), sendmsg(), splice source or
  vmsplice() page pinning, and close() doesn't take the lock, where in
  mainline it slept on the mutex for as long as that took, for ever if
  it never ended. Layouts `lclaim`, `lfill`, `lmix`, `lnbrd`, `lrd`,
  `lrw`, `lshort`, `ltorn` (`_alone_`); witness
  evidence/alone/lclaim_alone_w1-base.txt. By design per the messages of
  "pipe: don't take page faults with the pipe locked when reading" and
  "... when writing", "splice: don't hold the pipe lock across
  ->write_iter()" ("What changes is that the pipe can be written to and
  opened while the write is going on"), "splice: don't hold the pipe
  lock across sock_sendmsg()", "splice: get the pages for vmsplice()
  without the pipe lock" and "pipe: don't take the pipe lock in
  pipe_release()".
- **M5, sleeps with the mutex held that the series keeps.** A task that
  sleeps with the pipe mutex held in an allocation, ->confirm() of a page
  cache buffer or ->release() (lock_sock() of an SMC socket), and in
  mainline also in cond_resched(), keeps every other task that wants the mutex waiting, in
  mainline and in the series alike (`lhsw`, `lhsr`: the same `_alone_`
  verdicts in both, evidence by blame.py: the others at their lock steps,
  the sleeper at `hs`). Not a difference between mainline and the series:
  the series moves page faults and I/O out from under the mutex, not
  these.
- **D3, nothing sleeps under the design's lock.** In the design those
  tasks end (`lhsw`, `lhsr`). By design per the design's write-up:
  allocations, ->confirm(), the release of buffers that may sleep,
  capable() and fasync move out from under the lock.
- **C1, a reader starves next to a splice() out of the pipe that keeps
  failing.** A read() can sleep for ever next to a splice() out of the
  pipe whose ->write_iter() keeps failing and that the caller retries at
  once, where in mainline the mutex handoff gave the reader its turn
  between the retries and it got the data. Layout `lclaim`
  (`lclaim_alone_d1` passes in base, fails in series and design);
  witness evidence/alone/lclaim_alone_d1-series.txt: the claim ends, the
  reader is woken (pipe_unclaim() fs/pipe.c:466-480), the retry claims
  the tail again before the reader looks (pipe_claimed() 441-450) and
  the reader sleeps again, every time. Caused by "pipe: let a consumer
  claim the buffers at the tail" with "splice: don't hold the pipe lock
  across ->write_iter()". Open: the claim message says those who want
  data treat a claimed tail like an empty pipe, "That's what they get
  today as well, only that today they all sleep on the pipe lock", and
  doesn't say that the lock's handoff is gone. By reading, the same
  would hold for splice_to_socket() and a caller that retries on
  -EAGAIN without waiting (not modelled).
- **D1, the design's writes.** A write()'s data lands in the pipe at
  other points relative to reads and splices than in the series. Layouts
  `fill`, `room`, `vms`; witnesses evidence/series-design/. By design per
  the design's write steps W1-W3: every write reserves its room, copies
  into pages of its own without the lock and links them.
- **D2, the design's writes merge less.** A write() can need one slot
  more in the design than in the series and wait for a reader (or, with
  O_NONBLOCK, get -EAGAIN or a short count) where the series' write
  merges its first bytes and is done. Layout `lrw` (`lrw_alone_w1`
  passes in the series, fails in the design); witness
  evidence/alone/lrw_alone_w1-design.txt: two writes start on an empty
  pipe and both reserve, the write of 3 units can't merge into the
  buffer of the write of 1 unit, which wasn't there when it reserved,
  and the slot it needs is held by a read() that sits in its page fault.
  Open: the design's write steps W1-W3 don't say that writes merge
  less.

## Differences that no outcome shows

- **E1, -EINTR next to a claimed tail (row 28).** In `sigrd` a signal
  ends the wait of a read() with -EINTR while the pipe holds data: the
  tail is claimed by a read whose copy faults, and an unclaimed buffer
  sits behind it. The action property "a signal ends the wait of the
  reader with signals only on an empty pipe" holds in every state of
  mainline and fails in the series and the design
  (evidence/row28/sigrd-eintr-series.txt). The final outcomes don't tell
  them apart, as mainline's reader can get -EINTR on an empty pipe in
  other runs. Caused by "pipe: let a consumer claim the buffers at the
  tail". Open: the message says readers treat a claimed tail like an
  empty pipe, which they may wait on interruptibly, but not that a signal
  now gets them -EINTR with data in the pipe.

- **A1, a page for the merge bytes (row 29).** In the series a write()
  whose merge into the last buffer faults copies those bytes into a page
  of their own first (alloc_page() in anon_pipe_write_fault(),
  fs/pipe.c:1025-1145 at 0d883480335a), and the design does that for
  every merge. Mainline copies them into the last buffer and needs no
  page for them (anon_pipe_write(), fs/pipe.c:516-522). So when the page
  can't be had (a memory cgroup at its limit), a write() that only
  merges gets -ENOMEM in the series and the design and not in mainline.
  Layout `nomemm` (one task writes a unit twice next to FIONREAD, which
  takes nothing); evidence/base-series/nomemm-1.txt,
  evidence/base-design/nomemm-1.txt. Open: the message of "pipe: don't
  take page faults with the pipe locked when writing" says the write is
  copied "into new pages with page faults enabled" and that the merge
  bytes go into the last buffer "if it takes them", not that a write can
  fail there.

- **T1, the fix of E1 (variants `seriesg*`).** A read() whose wait for
  claimed data a signal ends no longer gets -EINTR with data in the
  pipe: `*_e1` (`EintrOnlyEmpty`) fails in the series and the design and
  holds in every variant. What it leaves, a property only, no outcome:
  the handler runs while the read waits for a claim, the claim takes all
  the data and the read waits on where mainline returned -EINTR
  (`NeverHandlerWait`, evidence/turn/sighand_witness_handler-seriesg2ai.txt).
  Decided on the pipe holding data after the wait (`"empty"`), the read
  also restarts on data that came after its wait ended on an empty pipe
  (`NeverRestartUnclaimed`, evidence/turn/sighand_witness_unclaimed-seriesg2a.txt);
  decided on pipe_claimed() after the wait (`"claimed"`), it gets -EINTR
  with data once the claim ended (`*_e1claim`,
  evidence/turn/sigrd_e1claim-seriesg2ac.txt). The rule as implemented
  (`"i"`) and the last look of the wait (`"x"`) have neither. Intended by
  the fix.
- **T2, the fix of C1 (variants `seriesg*`).** With the turn at a claimed
  tail and a waiter that leaves its wait to ask for it (`ASK_IN_WAIT`),
  `lclaim_alone_d1` passes as in mainline; without that, a reader that
  went to sleep on an empty pipe never asks and C1 stays
  (evidence/turn/lclaim_alone_d1-seriesg2.txt, -seriesg1.txt).
  Intended by the fix; no other verdict and no outcome changes.

The series under check is now the folded series (`series/`, with the
fixes of T1 and T2); rows keyed `base-series` or `series-design` that
were written before it describe the series before the fixes, whose runs
are now `seriespre/` (`base-seriespre`, `series-seriespre`).

- **C2, an io_uring read starves next to a claimer that retries at
  once.** io_uring reads a pipe with IOCB_NOWAIT, arms a poll on -EAGAIN
  and retries when woken; a non-blocking reader never asks for a turn,
  so a splice() whose ->write_iter() keeps failing and that is retried
  at once can claim the tail again before every retry. Mainline's read
  takes the mutex with mutex_lock() for IOCB_NOWAIT too and gets a turn
  between the retries. Layout `iourc` (`iourc_c1` passes in mainline,
  fails in the series before and after the fixes and in the design);
  evidence/turn/iourc_c1-series.txt. By design, documented: the message
  of "pipe: let a consumer claim the buffers at the tail" says "Only
  those who sleep ask. So a reader that doesn't block, io_uring's
  included, can get -EAGAIN every time next to a consumer that fails and
  tries again at once, where today it sleeps on the pipe lock and gets
  its turn.", and Documentation/filesystems/splice.rst the same in its
  section on turns.
- **E2, E1 stays for aio and io-wq.** aio_rw_done() and
  io_fixup_restart_res() turn every restart code into -EINTR, so an aio
  read (or io_uring's blocking read in io-wq, cancelled) next to a
  claimed tail completes with -EINTR where mainline waited on the mutex.
  Layout `aiord` (`aiord_e1`); a property only, `aiord_obs` has no
  difference; evidence/turn/aiord_e1-series.txt. By design, documented:
  the same message says "aio and io_uring can't restart it and complete
  such a read with -EINTR, as they do on an empty pipe.", and
  Documentation/filesystems/splice.rst "aio and io_uring can't restart a
  call and complete it with -EINTR."

- **R5, ->confirm() without the pipe lock (work.pipe.mutex.legible
  eb98cefcc584).** With the lock held only pipe_buf_try_confirm() runs;
  a buffer it doesn't pass is claimed and confirmed without the lock,
  as for a page fault (read(), vmsplice() to memory) or first in a
  splice batch, which otherwise ends in front of it. Nobody waits behind
  a confirm that waits for a folio anymore (`lcsw_alone_w1`), and a
  splice() to a file writes the buffers in front of one whose confirm
  fails (`csdir_first`, `ConfFailAtTail`); before r5 and in mainline the
  whole batch is dropped and the splice, retried, fails the same way
  forever. Outcomes don't change (`csrd`, `csdir`, `sigcs`, `aiocs`).
  By design per the messages of "pipe: confirm buffers without the pipe
  lock when reading" and "splice: confirm buffers without the pipe
  lock" (quoted in the rows).

- **S1, a write that faults schedules once per round (r4).** With its
  memory faulting next to a fast reader, the series before r4 does fault
  round after fault round, dropping the pipe lock each time, and never
  waits for room, so it never schedules: a soft lockup on a kernel
  without preemption. Mainline holds the mutex across the fault and
  sleeps once per ring; the series has a cond_resched() right after the
  unlock of each round since ad60165a48a3. `lockw_sched` (`WriteSched`)
  fails before r4 (`seriesr3/`) and holds in mainline and the series.
  Fixed by r4.
- **S2, a splice() out of the pipe can take more than a ring per call
  without scheduling.** iter_file_splice_write() drops the pipe lock for
  ->write_iter() every batch and takes what a writer added meanwhile in
  the same call; there is no cond_resched() in its loop, and the model
  counts ->write_iter() as no scheduling point. `lockd_sched`
  (`SpliceSched`) fails in the series before and after r4, holds in
  mainline, where the call holds the mutex and ends once the pipe is
  empty. Open: real only if ->write_iter() can return without
  scheduling; splice_to_socket() has the same loop (not modelled).

## Pre-existing, in all three models

- **/dev/fuse makes room and tells nobody (rows 11, 14).** `fusew_live`
  fails in mainline, the series and the design: a write() sleeps on room
  that fuse_dev_splice_write() made, and nothing wakes it. That is
  draft 2 of the pre-existing bug reports, found by the models.

## Differences found by diff.py

| Key | Class | What and why |
|---|---|---|
| `edge:base-series` | by design (M1) | an O_NONBLOCK write() gets -EAGAIN next to an empty pipe while splice() from a socket holds all the room, and EPOLLOUT when it ends (evidence/base-series/edge-1.txt) |
| `poll:base-series` | by design (M1) | the same with poll() (poll-1) |
| `pollfirst:base-series` | by design (M1) | the same with poll() before every write() (pollfirst-1) |
| `sigio:base-series` | by design (M1) | the same with SIGIO (sigio-1) |
| `tee:base-series` | by design (M1) | tee() with SPLICE_F_NONBLOCK gets -EAGAIN or a short count while splice() holds a reservation, and EPOLLOUT when it ends (tee-1, tee-2) |
| `short:base-series` | by design (M1) | an O_NONBLOCK vmsplice() gets a short count while a splice() from a file at its end holds a reservation, and EPOLLOUT when it ends (short-1) |
| `fshort:base-series` | by design (M1) | a splice() with SPLICE_F_NONBLOCK gets short counts while another splice() holds a reservation, and EPOLLOUT (fshort-1, fshort-2) |
| `resizenb:base-series` | by design (M1) | an O_NONBLOCK F_SETPIPE_SZ gets -EBUSY while a splice() holds the room it would take away (pipe_shrink_wait()), then EPOLLOUT when the reservation ends, and succeeds (resizenb-1) |
| `fill:base-series` | by design (M1) | the data of a splice() from a file lands after a read that mainline's lock would have kept out (fill-*) |
| `big:base-series` | open (M2) | a write() of 1 unit that faults reserves a slot; a write() of two pages fills the rest, and the 1 unit lands between its pages (big-1) |
| `rw:base-series` | open (M2), by design (M3) | a write() of 1 unit that faults reserves a slot, a write() of 3 units (more than PIPE_BUF) merges into a buffer a faulting read() has claimed and waits, and the 1 unit lands between its parts (rw-1) |
| `kill:base-series` | by design (M3) | a write() adds a page while a read() copies a claimed buffer without the lock; the reader is killed and the writer gets its count and then -EPIPE (kill-1) |
| `efault:base-series` | open (M2), by design (M3) | the same interleavings as `rw` with memory that may not be there: a write's or a read's copy that faults runs without the lock, so the other writer's unit lands inside a write of 3 units (more than PIPE_BUF) and a partial count from -EFAULT comes with other orders of the data; the -EFAULT results themselves are mainline's too (evidence/base-series/efault-1.txt if present, else by the mechanism: PLAUSIBLE) |
| `big:base-design` | open (M2), as `big:base-series` | the design keeps the series' change |
| `edge:base-design` | by design (M1), as `edge:base-series` | the design keeps the series' change |
| `efault:base-design` | open (M2), by design (M3), as `efault:base-series` | the design keeps the series' change |
| `fill:base-design` | by design (M1, D1), as `fill:base-series` and `fill:series-design` | the design keeps the series' change |
| `fshort:base-design` | by design (M1), as `fshort:base-series` | the design keeps the series' change |
| `kill:base-design` | by design (M3), as `kill:base-series` | the design keeps the series' change |
| `poll:base-design` | by design (M1), as `poll:base-series` | the design keeps the series' change |
| `pollfirst:base-design` | by design (M1), as `pollfirst:base-series` | the design keeps the series' change |
| `resizenb:base-design` | by design (M1), as `resizenb:base-series` | the design keeps the series' change |
| `room:base-design` | by design (D1), as `room:series-design` | the design keeps the series' change |
| `rw:base-design` | open (M2), by design (M3), as `rw:base-series` | the design keeps the series' change |
| `short:base-design` | by design (M1), as `short:base-series` | the design keeps the series' change |
| `sigio:base-design` | by design (M1), as `sigio:base-series` | the design keeps the series' change |
| `tee:base-design` | by design (M1), as `tee:base-series` | the design keeps the series' change |
| `vms:base-design` | by design (D1), as `vms:series-design` | the design keeps the series' change |
| `lclaim:base-series` | by design (M4); open (C1) for `lclaim_alone_d1` | `lclaim_alone_w1`: close() of the writer waits for the mutex in mainline while a splice() out of the pipe sits in ->write_iter() (evidence/alone/lclaim_alone_w1-base.txt) |
| `lclaim:base-design` | by design (M4); open (C1) for `lclaim_alone_d1` | as `lclaim:base-series` |
| `lfill:base-series` | by design (M4) | `lfill_alone_f1`: the splice() waits for the mutex while a write() sits in its page fault |
| `lfill:base-design` | by design (M4) | as `lfill:base-series` |
| `lmix:base-series` | by design (M4) | `lmix_alone_f1`: the same |
| `lmix:base-design` | by design (M4) | as `lmix:base-series` |
| `lnbrd:base-series` | by design (M4) | `lnbrd_alone_w1`: close() of the writer waits for the mutex while a read() sits in its page fault |
| `lnbrd:base-design` | by design (M4) | as `lnbrd:base-series` |
| `lrd:base-series` | by design (M4) | `lrd_alone_w1`: the same |
| `lrd:base-design` | by design (M4) | as `lrd:base-series` |
| `lrw:base-series` | by design (M4) | `lrw_alone_w1`: close() of the writer waits for the mutex while a read() sits in its page fault |
| `lrw:base-design` | by design (M4) | as `lrw:base-series` |
| `lshort:base-series` | by design (M4) | `lshort_alone_f1`, `lshort_alone_v1`: the splice() and vmsplice() wait for the mutex while the other one's source read or page pinning never ends |
| `lshort:base-design` | by design (M4) | as `lshort:base-series` |
| `ltorn:base-series` | by design (M4) | `ltorn_alone_w1`: a write() waits for the mutex while another write() sits in its page fault |
| `ltorn:base-design` | by design (M4) | as `ltorn:base-series` |
| `lpass2:base-series` | by design (M4) | a write() waits for the mutex while another write() sits in its page fault (if the runs still going at the commit differ) |
| `lpass2:base-design` | by design (M4) | as `lpass2:base-series` |
| `lvmsr:base-series` | by design (M4) | `lvmsr_alone_w0`: a write() waits for the mutex while vmsplice() pins its pages |
| `lvmsr:base-design` | by design (M4) | as `lvmsr:base-series` (the design's run is queued) |
| `lquery:base-series` | by design (M4) | `lquery_alone_g1`, `lquery_alone_n1`: F_GETPIPE_SZ and FIONREAD wait for the mutex in mainline while a splice() into the pipe sits in a source that never delivers; the series takes its lock in one step |
| `lquery:base-design` | by design (M4) | as `lquery:base-series` |
| `sigwr:base-series` | by design (M1, row 28) | a write() that waits for the room a splice() from a socket holds is ended by a signal with -EINTR (and writes all of it on the next call); in mainline it sleeps on the mutex, where a signal doesn't reach it (sigwr-1). Per "splice: read into the private pipe when filling a pipe from a file": "They wait for room, where a signal gets them out" |
| `sigwr:base-design` | by design (M1, row 28) | as `sigwr:base-series` |
| `sigfl:base-series` | open (M2) | a write() that faults sets its slot aside, a splice() from a file that came later fills the rest and lands first (sigfl-1) |
| `sigfl:base-design` | open (M2) | as `sigfl:base-series` |
| `lhsw:series-design` | by design (D3) | `lhsw_alone_w2`, `lhsw_alone_r1`: a write() and a read() wait for the pipe mutex while another write() sleeps with it held (an allocation), in the series; in the design nothing sleeps under the lock |
| `lhsr:series-design` | by design (D3) | `lhsr_alone_w1`, `lhsr_alone_r2`: a write() and a read() wait for the pipe mutex while a read() sleeps with it held (->confirm(), ->release(), lock_sock() of an SMC socket), in the series; in the design nothing sleeps under the lock |
| `lhsw:base-design` | by design (D3) | `lhsw_alone_w2`, `lhsw_alone_r1`: a write() and a read() wait for the pipe mutex while another write() sleeps with it held (an allocation), in mainline; in the design nothing sleeps under the lock |
| `lhsr:base-design` | by design (D3) | `lhsr_alone_w1`, `lhsr_alone_r2`: a write() and a read() wait for the pipe mutex while a read() sleeps with it held (->confirm(), ->release(), lock_sock() of an SMC socket), in mainline; in the design nothing sleeps under the lock |
| `lfifo:base-series` | by design (M4) | `lfifo_alone_o1`: an open() of the FIFO waits for the pipe mutex in mainline (fifo_open() takes it) while a write() sits in its page fault; in the series it doesn't |
| `lfifo:base-design` | by design (M4) | as `lfifo:base-series` |
| `pkt:series-design` | by design (D1) | a write() of two packets gets another writer's packet between them in the design, which links a write's pages per reservation; the series adds both packets in one lock hold (evidence/series-design/pkt-1.txt) |
| `pktf:series-design` | by design (D1) | the same next to a read that faults |
| `pkt:base-design` | by design (D1) | a write() of two packets gets another writer's packet between them in the design, which links a write's pages per reservation; mainline adds both packets in one lock hold (evidence/base-design/pkt-1.txt) |
| `pktf:base-design` | by design (D1) | the same next to a read that faults |
| `nomem:series-design` | by design (D1) | a write() of 3 units gets another writer's unit between its pages in the design, which links them per reservation |
| `nomem:base-design` | by design (D1) | as `nomem:series-design` |
| `nomemm:base-series` | open (A1) | a write() that only merges and whose copy faults gets -ENOMEM in the series (evidence/base-series/nomemm-1.txt) |
| `nomemm:base-design` | open (A1) | the same for any write() that merges (evidence/base-design/nomemm-1.txt) |
| `big:base-seriesg1` | as `big:base-series` | the variant keeps the series' change |
| `big:base-seriesg1a` | as `big:base-series` | the variant keeps the series' change |
| `big:base-seriesg2` | as `big:base-series` | the variant keeps the series' change |
| `big:base-seriesg2a` | as `big:base-series` | the variant keeps the series' change |
| `edge:base-seriesg1` | as `edge:base-series` | the variant keeps the series' change |
| `edge:base-seriesg1a` | as `edge:base-series` | the variant keeps the series' change |
| `edge:base-seriesg2` | as `edge:base-series` | the variant keeps the series' change |
| `edge:base-seriesg2a` | as `edge:base-series` | the variant keeps the series' change |
| `efault:base-seriesg1` | as `efault:base-series` | the variant keeps the series' change |
| `efault:base-seriesg1a` | as `efault:base-series` | the variant keeps the series' change |
| `efault:base-seriesg2` | as `efault:base-series` | the variant keeps the series' change |
| `efault:base-seriesg2a` | as `efault:base-series` | the variant keeps the series' change |
| `eturn:base-design` | open (E1) | the property of E1, `eturn_e1` (-EINTR only from an empty pipe), holds in mainline and fails in the design |
| `eturn:base-series` | open (E1) | the property of E1, `eturn_e1` (-EINTR only from an empty pipe), holds in mainline and fails in the series |
| `eturn:base-seriesg2ac` | as `eturn:base-series` | the variant keeps the series' change |
| `eturn:series-seriesg1` | T1, the fix of E1 | eturn_e1: series violation, seriesg1 pass |
| `eturn:series-seriesg1a` | T1, the fix of E1 | eturn_e1: series violation, seriesg1a pass |
| `eturn:series-seriesg1ai` | T1, the fix of E1 | eturn_e1: series violation, seriesg1ai pass |
| `eturn:series-seriesg1ax` | T1, the fix of E1 | eturn_e1: series violation, seriesg1ax pass |
| `eturn:series-seriesg2` | T1, the fix of E1 | eturn_e1: series violation, seriesg2 pass |
| `eturn:series-seriesg2a` | T1, the fix of E1 | eturn_e1: series violation, seriesg2a pass |
| `eturn:series-seriesg2ai` | T1, the fix of E1 | eturn_e1: series violation, seriesg2ai pass |
| `eturn:series-seriesg2ax` | T1, the fix of E1 | eturn_e1: series violation, seriesg2ax pass |
| `fill:base-seriesg1` | as `fill:base-series` | the variant keeps the series' change |
| `fill:base-seriesg1a` | as `fill:base-series` | the variant keeps the series' change |
| `fill:base-seriesg2` | as `fill:base-series` | the variant keeps the series' change |
| `fill:base-seriesg2a` | as `fill:base-series` | the variant keeps the series' change |
| `fshort:base-seriesg1` | as `fshort:base-series` | the variant keeps the series' change |
| `fshort:base-seriesg1a` | as `fshort:base-series` | the variant keeps the series' change |
| `fshort:base-seriesg2` | as `fshort:base-series` | the variant keeps the series' change |
| `fshort:base-seriesg2a` | as `fshort:base-series` | the variant keeps the series' change |
| `kill:base-seriesg1` | as `kill:base-series` | the variant keeps the series' change |
| `kill:base-seriesg1a` | as `kill:base-series` | the variant keeps the series' change |
| `kill:base-seriesg2` | as `kill:base-series` | the variant keeps the series' change |
| `kill:base-seriesg2a` | as `kill:base-series` | the variant keeps the series' change |
| `lclaim:base-seriesg1` | as `lclaim:base-series` (C1 stays, T2) | the turn without asking in the wait doesn't fix C1: `lclaim_alone_d1` fails (evidence/turn/lclaim_alone_d1-seriesg1.txt) |
| `lclaim:base-seriesg1a` | as `lclaim:base-series` without C1 (T2) | only `lclaim_alone_w1` is left, M4 |
| `lclaim:base-seriesg2` | as `lclaim:base-series` (C1 stays, T2) | the turn without asking in the wait doesn't fix C1: `lclaim_alone_d1` fails (evidence/turn/lclaim_alone_d1-seriesg2.txt) |
| `lclaim:base-seriesg2a` | as `lclaim:base-series` without C1 (T2) | only `lclaim_alone_w1` is left, M4 |
| `lclaim:series-seriesg1a` | T2, the fix of C1 | `lclaim_alone_d1` passes, as in mainline |
| `lclaim:series-seriesg2a` | T2, the fix of C1 | `lclaim_alone_d1` passes, as in mainline |
| `lfifo:base-seriesg1` | as `lfifo:base-series` | the variant keeps the series' change |
| `lfifo:base-seriesg1a` | as `lfifo:base-series` | the variant keeps the series' change |
| `lfifo:base-seriesg2` | as `lfifo:base-series` | the variant keeps the series' change |
| `lfifo:base-seriesg2a` | as `lfifo:base-series` | the variant keeps the series' change |
| `lfill:base-seriesg1` | as `lfill:base-series` | the variant keeps the series' change |
| `lfill:base-seriesg1a` | as `lfill:base-series` | the variant keeps the series' change |
| `lfill:base-seriesg2` | as `lfill:base-series` | the variant keeps the series' change |
| `lfill:base-seriesg2a` | as `lfill:base-series` | the variant keeps the series' change |
| `lmix:base-seriesg1` | as `lmix:base-series` | the variant keeps the series' change |
| `lmix:base-seriesg1a` | as `lmix:base-series` | the variant keeps the series' change |
| `lmix:base-seriesg2` | as `lmix:base-series` | the variant keeps the series' change |
| `lmix:base-seriesg2a` | as `lmix:base-series` | the variant keeps the series' change |
| `lnbrd:base-seriesg1` | as `lnbrd:base-series` | the variant keeps the series' change |
| `lnbrd:base-seriesg1a` | as `lnbrd:base-series` | the variant keeps the series' change |
| `lnbrd:base-seriesg2` | as `lnbrd:base-series` | the variant keeps the series' change |
| `lnbrd:base-seriesg2a` | as `lnbrd:base-series` | the variant keeps the series' change |
| `lpass2:base-seriesg1` | as `lpass2:base-series` | the variant keeps the series' change |
| `lpass2:base-seriesg1a` | as `lpass2:base-series` | the variant keeps the series' change |
| `lpass2:base-seriesg2` | as `lpass2:base-series` | the variant keeps the series' change |
| `lpass2:base-seriesg2a` | as `lpass2:base-series` | the variant keeps the series' change |
| `lquery:base-seriesg1` | as `lquery:base-series` | the variant keeps the series' change |
| `lquery:base-seriesg1a` | as `lquery:base-series` | the variant keeps the series' change |
| `lquery:base-seriesg2` | as `lquery:base-series` | the variant keeps the series' change |
| `lquery:base-seriesg2a` | as `lquery:base-series` | the variant keeps the series' change |
| `lrd:base-seriesg1` | as `lrd:base-series` | the variant keeps the series' change |
| `lrd:base-seriesg1a` | as `lrd:base-series` | the variant keeps the series' change |
| `lrd:base-seriesg2` | as `lrd:base-series` | the variant keeps the series' change |
| `lrd:base-seriesg2a` | as `lrd:base-series` | the variant keeps the series' change |
| `lrw:base-seriesg1` | as `lrw:base-series` | the variant keeps the series' change |
| `lrw:base-seriesg1a` | as `lrw:base-series` | the variant keeps the series' change |
| `lrw:base-seriesg2` | as `lrw:base-series` | the variant keeps the series' change |
| `lrw:base-seriesg2a` | as `lrw:base-series` | the variant keeps the series' change |
| `lshort:base-seriesg1` | as `lshort:base-series` | the variant keeps the series' change |
| `lshort:base-seriesg1a` | as `lshort:base-series` | the variant keeps the series' change |
| `lshort:base-seriesg2` | as `lshort:base-series` | the variant keeps the series' change |
| `lshort:base-seriesg2a` | as `lshort:base-series` | the variant keeps the series' change |
| `lsigfrz:base-design` | by design (M4) | `lsigfrz_served`: a stop or freeze of a reader is served in the design; in mainline it waits behind the holder of the mutex in a page fault that never ends (evidence/turn/lsigfrz_served-base.txt) |
| `lsigfrz:base-series` | by design (M4) | `lsigfrz_served`: a stop or freeze of a reader is served in the series; in mainline it waits behind the holder of the mutex in a page fault that never ends (evidence/turn/lsigfrz_served-base.txt) |
| `lsigfrz:base-seriesg1` | as `lsigfrz:base-series` | the variant keeps the series' change |
| `lsigfrz:base-seriesg1a` | as `lsigfrz:base-series` | the variant keeps the series' change |
| `lsigfrz:base-seriesg1ai` | as `lsigfrz:base-series` | the variant keeps the series' change |
| `lsigfrz:base-seriesg1ax` | as `lsigfrz:base-series` | the variant keeps the series' change |
| `lsigfrz:base-seriesg2` | as `lsigfrz:base-series` | the variant keeps the series' change |
| `lsigfrz:base-seriesg2a` | as `lsigfrz:base-series` | the variant keeps the series' change |
| `lsigfrz:base-seriesg2ac` | as `lsigfrz:base-series` | the variant keeps the series' change |
| `lsigfrz:base-seriesg2ai` | as `lsigfrz:base-series` | the variant keeps the series' change |
| `lsigfrz:base-seriesg2ax` | as `lsigfrz:base-series` | the variant keeps the series' change |
| `ltorn:base-seriesg1` | as `ltorn:base-series` | the variant keeps the series' change |
| `ltorn:base-seriesg1a` | as `ltorn:base-series` | the variant keeps the series' change |
| `ltorn:base-seriesg2` | as `ltorn:base-series` | the variant keeps the series' change |
| `ltorn:base-seriesg2a` | as `ltorn:base-series` | the variant keeps the series' change |
| `lvmsr:base-seriesg1` | as `lvmsr:base-series` | the variant keeps the series' change |
| `lvmsr:base-seriesg1a` | as `lvmsr:base-series` | the variant keeps the series' change |
| `lvmsr:base-seriesg2` | as `lvmsr:base-series` | the variant keeps the series' change |
| `lvmsr:base-seriesg2a` | as `lvmsr:base-series` | the variant keeps the series' change |
| `nomemm:base-seriesg1` | as `nomemm:base-series` | the variant keeps the series' change |
| `nomemm:base-seriesg1a` | as `nomemm:base-series` | the variant keeps the series' change |
| `nomemm:base-seriesg2` | as `nomemm:base-series` | the variant keeps the series' change |
| `nomemm:base-seriesg2a` | as `nomemm:base-series` | the variant keeps the series' change |
| `poll:base-seriesg1` | as `poll:base-series` | the variant keeps the series' change |
| `poll:base-seriesg1a` | as `poll:base-series` | the variant keeps the series' change |
| `poll:base-seriesg2` | as `poll:base-series` | the variant keeps the series' change |
| `poll:base-seriesg2a` | as `poll:base-series` | the variant keeps the series' change |
| `pollfirst:base-seriesg1` | as `pollfirst:base-series` | the variant keeps the series' change |
| `pollfirst:base-seriesg1a` | as `pollfirst:base-series` | the variant keeps the series' change |
| `pollfirst:base-seriesg2` | as `pollfirst:base-series` | the variant keeps the series' change |
| `pollfirst:base-seriesg2a` | as `pollfirst:base-series` | the variant keeps the series' change |
| `resizenb:base-seriesg1` | as `resizenb:base-series` | the variant keeps the series' change |
| `resizenb:base-seriesg1a` | as `resizenb:base-series` | the variant keeps the series' change |
| `resizenb:base-seriesg2` | as `resizenb:base-series` | the variant keeps the series' change |
| `resizenb:base-seriesg2a` | as `resizenb:base-series` | the variant keeps the series' change |
| `rw:base-seriesg1` | as `rw:base-series` | the variant keeps the series' change |
| `rw:base-seriesg1a` | as `rw:base-series` | the variant keeps the series' change |
| `rw:base-seriesg2` | as `rw:base-series` | the variant keeps the series' change |
| `rw:base-seriesg2a` | as `rw:base-series` | the variant keeps the series' change |
| `short:base-seriesg1` | as `short:base-series` | the variant keeps the series' change |
| `short:base-seriesg1a` | as `short:base-series` | the variant keeps the series' change |
| `short:base-seriesg2` | as `short:base-series` | the variant keeps the series' change |
| `short:base-seriesg2a` | as `short:base-series` | the variant keeps the series' change |
| `sigfl:base-seriesg1` | as `sigfl:base-series` | the variant keeps the series' change |
| `sigfl:base-seriesg1a` | as `sigfl:base-series` | the variant keeps the series' change |
| `sigfl:base-seriesg1ai` | as `sigfl:base-series` | the variant keeps the series' change |
| `sigfl:base-seriesg1ax` | as `sigfl:base-series` | the variant keeps the series' change |
| `sigfl:base-seriesg2` | as `sigfl:base-series` | the variant keeps the series' change |
| `sigfl:base-seriesg2a` | as `sigfl:base-series` | the variant keeps the series' change |
| `sigfl:base-seriesg2ac` | as `sigfl:base-series` | the variant keeps the series' change |
| `sigfl:base-seriesg2ai` | as `sigfl:base-series` | the variant keeps the series' change |
| `sigfl:base-seriesg2ax` | as `sigfl:base-series` | the variant keeps the series' change |
| `sigfrz:base-design` | open (E1) | the property of E1, `sigfrz_e1` (-EINTR only from an empty pipe), holds in mainline and fails in the design |
| `sigfrz:base-series` | open (E1) | the property of E1, `sigfrz_e1` (-EINTR only from an empty pipe), holds in mainline and fails in the series |
| `sigfrz:series-seriesg1` | T1, the fix of E1 | sigfrz_e1: series violation, seriesg1 pass |
| `sigfrz:series-seriesg1a` | T1, the fix of E1 | sigfrz_e1: series violation, seriesg1a pass |
| `sigfrz:series-seriesg1ai` | T1, the fix of E1 | sigfrz_e1: series violation, seriesg1ai pass |
| `sigfrz:series-seriesg1ax` | T1, the fix of E1 | sigfrz_e1: series violation, seriesg1ax pass |
| `sigfrz:series-seriesg2` | T1, the fix of E1 | sigfrz_e1: series violation, seriesg2 pass |
| `sigfrz:series-seriesg2a` | T1, the fix of E1 | sigfrz_e1: series violation, seriesg2a pass |
| `sigfrz:series-seriesg2ac` | T1, the rule on pipe_claimed() after the wait | sigfrz_e1: series violation, seriesg2ac pass: -EINTR with data in the pipe after a wait that found the tail claimed (evidence/turn/sigrd_e1claim-seriesg2ac.txt); the rule isn't taken |
| `sigfrz:series-seriesg2ai` | T1, the fix of E1 | sigfrz_e1: series violation, seriesg2ai pass |
| `sigfrz:series-seriesg2ax` | T1, the fix of E1 | sigfrz_e1: series violation, seriesg2ax pass |
| `sighand:base-design` | open (E1) | the property of E1, `sighand_e1` (-EINTR only from an empty pipe), holds in mainline and fails in the design |
| `sighand:base-series` | open (E1) | the property of E1, `sighand_e1` (-EINTR only from an empty pipe), holds in mainline and fails in the series |
| `sighand:base-seriesg1` | T1, what the fix of E1 leaves | sighand_witness_handler: base pass, seriesg1 violation; sighand_witness_unclaimed: base pass, seriesg1 violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt, sighand_witness_unclaimed-seriesg2a.txt) |
| `sighand:base-seriesg1a` | T1, what the fix of E1 leaves | sighand_witness_handler: base pass, seriesg1a violation; sighand_witness_unclaimed: base pass, seriesg1a violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt, sighand_witness_unclaimed-seriesg2a.txt) |
| `sighand:base-seriesg1ai` | T1, what the fix of E1 leaves | sighand_witness_handler: base pass, seriesg1ai violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt) |
| `sighand:base-seriesg1ax` | T1, what the fix of E1 leaves | sighand_witness_handler: base pass, seriesg1ax violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt) |
| `sighand:base-seriesg2` | T1, what the fix of E1 leaves | sighand_witness_handler: base pass, seriesg2 violation; sighand_witness_unclaimed: base pass, seriesg2 violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt, sighand_witness_unclaimed-seriesg2a.txt) |
| `sighand:base-seriesg2a` | T1, what the fix of E1 leaves | sighand_witness_handler: base pass, seriesg2a violation; sighand_witness_unclaimed: base pass, seriesg2a violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt, sighand_witness_unclaimed-seriesg2a.txt) |
| `sighand:base-seriesg2ac` | T1, the rule on pipe_claimed() after the wait | sighand_e1: base pass, seriesg2ac violation; sighand_e1claim: base pass, seriesg2ac violation; sighand_witness_handler: base pass, seriesg2ac violation: -EINTR with data in the pipe after a wait that found the tail claimed (evidence/turn/sigrd_e1claim-seriesg2ac.txt); the rule isn't taken |
| `sighand:base-seriesg2ai` | T1, what the fix of E1 leaves | sighand_witness_handler: base pass, seriesg2ai violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt) |
| `sighand:base-seriesg2ax` | T1, what the fix of E1 leaves | sighand_witness_handler: base pass, seriesg2ax violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt) |
| `sighand:series-seriesg1` | T1, what the fix of E1 leaves | sighand_e1: series violation, seriesg1 pass; sighand_witness_handler: series pass, seriesg1 violation; sighand_witness_unclaimed: series pass, seriesg1 violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt, sighand_witness_unclaimed-seriesg2a.txt) |
| `sighand:series-seriesg1a` | T1, what the fix of E1 leaves | sighand_e1: series violation, seriesg1a pass; sighand_witness_handler: series pass, seriesg1a violation; sighand_witness_unclaimed: series pass, seriesg1a violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt, sighand_witness_unclaimed-seriesg2a.txt) |
| `sighand:series-seriesg1ai` | T1, what the fix of E1 leaves | sighand_e1: series violation, seriesg1ai pass; sighand_witness_handler: series pass, seriesg1ai violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt) |
| `sighand:series-seriesg1ax` | T1, what the fix of E1 leaves | sighand_e1: series violation, seriesg1ax pass; sighand_witness_handler: series pass, seriesg1ax violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt) |
| `sighand:series-seriesg2` | T1, what the fix of E1 leaves | sighand_e1: series violation, seriesg2 pass; sighand_witness_handler: series pass, seriesg2 violation; sighand_witness_unclaimed: series pass, seriesg2 violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt, sighand_witness_unclaimed-seriesg2a.txt) |
| `sighand:series-seriesg2a` | T1, what the fix of E1 leaves | sighand_e1: series violation, seriesg2a pass; sighand_witness_handler: series pass, seriesg2a violation; sighand_witness_unclaimed: series pass, seriesg2a violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt, sighand_witness_unclaimed-seriesg2a.txt) |
| `sighand:series-seriesg2ac` | T1, the rule on pipe_claimed() after the wait | sighand_e1claim: series pass, seriesg2ac violation; sighand_witness_handler: series pass, seriesg2ac violation: -EINTR with data in the pipe after a wait that found the tail claimed (evidence/turn/sigrd_e1claim-seriesg2ac.txt); the rule isn't taken |
| `sighand:series-seriesg2ai` | T1, what the fix of E1 leaves | sighand_e1: series violation, seriesg2ai pass; sighand_witness_handler: series pass, seriesg2ai violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt) |
| `sighand:series-seriesg2ax` | T1, what the fix of E1 leaves | sighand_e1: series violation, seriesg2ax pass; sighand_witness_handler: series pass, seriesg2ax violation (evidence/turn/sighand_witness_handler-seriesg2ai.txt) |
| `sigio:base-seriesg1` | as `sigio:base-series` | the variant keeps the series' change |
| `sigio:base-seriesg1a` | as `sigio:base-series` | the variant keeps the series' change |
| `sigio:base-seriesg2` | as `sigio:base-series` | the variant keeps the series' change |
| `sigio:base-seriesg2a` | as `sigio:base-series` | the variant keeps the series' change |
| `sigrd:base-design` | open (E1) | the property of E1, `sigrd_e1` (-EINTR only from an empty pipe), holds in mainline and fails in the design |
| `sigrd:base-series` | open (E1) | the property of E1, `sigrd_e1` (-EINTR only from an empty pipe), holds in mainline and fails in the series |
| `sigrd:base-seriesg2ac` | T1, the rule on pipe_claimed() after the wait | sigrd_e1: base pass, seriesg2ac violation; sigrd_e1claim: base pass, seriesg2ac violation: -EINTR with data in the pipe after a wait that found the tail claimed (evidence/turn/sigrd_e1claim-seriesg2ac.txt); the rule isn't taken |
| `sigrd:series-seriesg1` | T1, the fix of E1 | sigrd_e1: series violation, seriesg1 pass |
| `sigrd:series-seriesg1a` | T1, the fix of E1 | sigrd_e1: series violation, seriesg1a pass |
| `sigrd:series-seriesg1ai` | T1, the fix of E1 | sigrd_e1: series violation, seriesg1ai pass |
| `sigrd:series-seriesg1ax` | T1, the fix of E1 | sigrd_e1: series violation, seriesg1ax pass |
| `sigrd:series-seriesg2` | T1, the fix of E1 | sigrd_e1: series violation, seriesg2 pass |
| `sigrd:series-seriesg2a` | T1, the fix of E1 | sigrd_e1: series violation, seriesg2a pass |
| `sigrd:series-seriesg2ac` | T1, the rule on pipe_claimed() after the wait | sigrd_e1claim: series pass, seriesg2ac violation: -EINTR with data in the pipe after a wait that found the tail claimed (evidence/turn/sigrd_e1claim-seriesg2ac.txt); the rule isn't taken |
| `sigrd:series-seriesg2ai` | T1, the fix of E1 | sigrd_e1: series violation, seriesg2ai pass |
| `sigrd:series-seriesg2ax` | T1, the fix of E1 | sigrd_e1: series violation, seriesg2ax pass |
| `sigwr:base-seriesg1` | as `sigwr:base-series` | the variant keeps the series' change |
| `sigwr:base-seriesg1a` | as `sigwr:base-series` | the variant keeps the series' change |
| `sigwr:base-seriesg1ai` | as `sigwr:base-series` | the variant keeps the series' change |
| `sigwr:base-seriesg1ax` | as `sigwr:base-series` | the variant keeps the series' change |
| `sigwr:base-seriesg2` | as `sigwr:base-series` | the variant keeps the series' change |
| `sigwr:base-seriesg2a` | as `sigwr:base-series` | the variant keeps the series' change |
| `sigwr:base-seriesg2ac` | as `sigwr:base-series` | the variant keeps the series' change |
| `sigwr:base-seriesg2ai` | as `sigwr:base-series` | the variant keeps the series' change |
| `sigwr:base-seriesg2ax` | as `sigwr:base-series` | the variant keeps the series' change |
| `tee:base-seriesg1` | as `tee:base-series` | the variant keeps the series' change |
| `tee:base-seriesg1a` | as `tee:base-series` | the variant keeps the series' change |
| `tee:base-seriesg2` | as `tee:base-series` | the variant keeps the series' change |
| `tee:base-seriesg2a` | as `tee:base-series` | the variant keeps the series' change |
| `aiord:base-design` | by design (E2, documented) | E1 stays for aio and io-wq: their restart codes complete the read with -EINTR next to a claimed tail; a property only (evidence/turn/aiord_e1-series.txt) |
| `aiord:base-series` | by design (E2, documented) | E1 stays for aio and io-wq: their restart codes complete the read with -EINTR next to a claimed tail; a property only (evidence/turn/aiord_e1-series.txt) |
| `aiord:base-seriesg1` | by design (E2, documented) | E1 stays for aio and io-wq: their restart codes complete the read with -EINTR next to a claimed tail; a property only (evidence/turn/aiord_e1-series.txt) |
| `aiord:base-seriesg1a` | by design (E2, documented) | E1 stays for aio and io-wq: their restart codes complete the read with -EINTR next to a claimed tail; a property only (evidence/turn/aiord_e1-series.txt) |
| `aiord:base-seriesg1ai` | by design (E2, documented) | E1 stays for aio and io-wq: their restart codes complete the read with -EINTR next to a claimed tail; a property only (evidence/turn/aiord_e1-series.txt) |
| `aiord:base-seriesg2` | by design (E2, documented) | E1 stays for aio and io-wq: their restart codes complete the read with -EINTR next to a claimed tail; a property only (evidence/turn/aiord_e1-series.txt) |
| `aiord:base-seriesg2a` | by design (E2, documented) | E1 stays for aio and io-wq: their restart codes complete the read with -EINTR next to a claimed tail; a property only (evidence/turn/aiord_e1-series.txt) |
| `aiord:base-seriesg2ac` | by design (E2, documented) | E1 stays for aio and io-wq: their restart codes complete the read with -EINTR next to a claimed tail; a property only (evidence/turn/aiord_e1-series.txt) |
| `aiord:base-seriesg2ai` | by design (E2, documented) | E1 stays for aio and io-wq: their restart codes complete the read with -EINTR next to a claimed tail; a property only (evidence/turn/aiord_e1-series.txt) |
| `aiord:base-seriespre` | as `aiord:base-series` before the fixes were folded | the series before the fixes |
| `aiord:series-seriesg1ax` | artifact | with `"x"` the property looks at the wait's last look, not at the step that turns the restart of an aio read into -EINTR |
| `aiord:series-seriesg2ax` | artifact | with `"x"` the property looks at the wait's last look, not at the step that turns the restart of an aio read into -EINTR |
| `big:base-seriespre` | as `big:base-series` before the fixes were folded | the series before the fixes |
| `edge:base-seriespre` | as `edge:base-series` before the fixes were folded | the series before the fixes |
| `efault:base-seriespre` | as `efault:base-series` before the fixes were folded | the series before the fixes |
| `eturn:base-seriespre` | as `eturn:base-series` before the fixes were folded | the series before the fixes |
| `eturn:series-design` | T1 | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `eturn:series-seriesg2ac` | T1, the rule on pipe_claimed() after the wait | -EINTR with data once a claim ended (not the folded rule) |
| `eturn:series-seriespre` | T1 | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `fill:base-seriespre` | as `fill:base-series` before the fixes were folded | the series before the fixes |
| `fshort:base-seriespre` | as `fshort:base-series` before the fixes were folded | the series before the fixes |
| `iourc:base-design` | by design (C2, documented) | an io_uring read starves next to a splice() that keeps failing and is retried at once (evidence/turn/iourc_c1-series.txt) |
| `iourc:base-series` | by design (C2, documented) | an io_uring read starves next to a splice() that keeps failing and is retried at once (evidence/turn/iourc_c1-series.txt) |
| `iourc:base-seriespre` | as `iourc:base-series` before the fixes were folded | the series before the fixes |
| `kill:base-seriespre` | as `kill:base-series` before the fixes were folded | the series before the fixes |
| `lclaim:base-seriespre` | as `lclaim:base-series` before the fixes were folded | the series before the fixes |
| `lclaim:series-seriesg1` | T2 | `lclaim_alone_d1`: lclaim_alone_d1: series pass, seriesg1 violation |
| `lclaim:series-seriesg2` | T2 | `lclaim_alone_d1`: lclaim_alone_d1: series pass, seriesg2 violation |
| `lclaim:series-seriespre` | T2 | `lclaim_alone_d1`: lclaim_alone_d1: series pass, seriespre violation |
| `lfifo:base-seriespre` | as `lfifo:base-series` before the fixes were folded | the series before the fixes |
| `lfill:base-seriespre` | as `lfill:base-series` before the fixes were folded | the series before the fixes |
| `lmix:base-seriespre` | as `lmix:base-series` before the fixes were folded | the series before the fixes |
| `lnbrd:base-seriespre` | as `lnbrd:base-series` before the fixes were folded | the series before the fixes |
| `lpass2:base-seriespre` | as `lpass2:base-series` before the fixes were folded | the series before the fixes |
| `lquery:base-seriespre` | as `lquery:base-series` before the fixes were folded | the series before the fixes |
| `lrd:base-seriespre` | as `lrd:base-series` before the fixes were folded | the series before the fixes |
| `lrw:base-seriespre` | as `lrw:base-series` before the fixes were folded | the series before the fixes |
| `lshort:base-seriespre` | as `lshort:base-series` before the fixes were folded | the series before the fixes |
| `lsigfrz:base-seriespre` | as `lsigfrz:base-series` before the fixes were folded | the series before the fixes |
| `lteefrz:base-design` | by design (M4) | a stop or freeze of a splice() to another pipe waits in mainline behind the holder of the mutex in a page fault |
| `lteefrz:base-series` | by design (M4) | a stop or freeze of a splice() to another pipe waits in mainline behind the holder of the mutex in a page fault |
| `lteefrz:base-seriesg1` | by design (M4) | a stop or freeze of a splice() to another pipe waits in mainline behind the holder of the mutex in a page fault |
| `lteefrz:base-seriesg1a` | by design (M4) | a stop or freeze of a splice() to another pipe waits in mainline behind the holder of the mutex in a page fault |
| `lteefrz:base-seriesg1ai` | by design (M4) | a stop or freeze of a splice() to another pipe waits in mainline behind the holder of the mutex in a page fault |
| `lteefrz:base-seriesg1ax` | by design (M4) | a stop or freeze of a splice() to another pipe waits in mainline behind the holder of the mutex in a page fault |
| `lteefrz:base-seriesg2` | by design (M4) | a stop or freeze of a splice() to another pipe waits in mainline behind the holder of the mutex in a page fault |
| `lteefrz:base-seriesg2a` | by design (M4) | a stop or freeze of a splice() to another pipe waits in mainline behind the holder of the mutex in a page fault |
| `lteefrz:base-seriesg2ac` | by design (M4) | a stop or freeze of a splice() to another pipe waits in mainline behind the holder of the mutex in a page fault |
| `lteefrz:base-seriesg2ai` | by design (M4) | a stop or freeze of a splice() to another pipe waits in mainline behind the holder of the mutex in a page fault |
| `lteefrz:base-seriesg2ax` | by design (M4) | a stop or freeze of a splice() to another pipe waits in mainline behind the holder of the mutex in a page fault |
| `lteefrz:base-seriespre` | as `lteefrz:base-series` before the fixes were folded | the series before the fixes |
| `ltorn:base-seriespre` | as `ltorn:base-series` before the fixes were folded | the series before the fixes |
| `lvmsr:base-seriespre` | as `lvmsr:base-series` before the fixes were folded | the series before the fixes |
| `nomemm:base-seriespre` | as `nomemm:base-series` before the fixes were folded | the series before the fixes |
| `p2pc:base-design` | open (C1) | C1 for tee() and splice() between pipes in the design; the folded series fixes it (T2) (evidence/turn/teec_c1-seriespre.txt) |
| `p2pc:base-seriespre` | as `p2pc:base-series` before the fixes were folded | the series before the fixes |
| `p2pc:series-design` | T2 | C1 for tee() and splice() between pipes in the design; the folded series fixes it (T2) (evidence/turn/teec_c1-seriespre.txt) |
| `p2pc:series-seriespre` | T2 | C1 for tee() and splice() between pipes in the series before the fixes; the folded series fixes it (T2) (evidence/turn/teec_c1-seriespre.txt) |
| `poll:base-seriespre` | as `poll:base-series` before the fixes were folded | the series before the fixes |
| `pollfirst:base-seriespre` | as `pollfirst:base-series` before the fixes were folded | the series before the fixes |
| `resizenb:base-seriespre` | as `resizenb:base-series` before the fixes were folded | the series before the fixes |
| `rw:base-seriespre` | as `rw:base-series` before the fixes were folded | the series before the fixes |
| `short:base-seriespre` | as `short:base-series` before the fixes were folded | the series before the fixes |
| `sigfl:base-seriespre` | as `sigfl:base-series` before the fixes were folded | the series before the fixes |
| `sigfrz:base-seriespre` | as `sigfrz:base-series` before the fixes were folded | the series before the fixes |
| `sigfrz:series-design` | T1 | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `sigfrz:series-seriespre` | T1 | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `sighand:base-seriespre` | as `sighand:base-series` before the fixes were folded | the series before the fixes |
| `sighand:series-design` | T1 | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `sighand:series-seriespre` | T1 | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `sigio:base-seriespre` | as `sigio:base-series` before the fixes were folded | the series before the fixes |
| `sigrd:base-seriespre` | as `sigrd:base-series` before the fixes were folded | the series before the fixes |
| `sigrd:series-design` | T1 | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `sigrd:series-seriespre` | T1 | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `sigwr:base-seriespre` | as `sigwr:base-series` before the fixes were folded | the series before the fixes |
| `tee:base-seriespre` | as `tee:base-series` before the fixes were folded | the series before the fixes |
| `teec:base-design` | open (C1) | C1 for tee() and splice() between pipes in the design; the folded series fixes it (T2) (evidence/turn/teec_c1-seriespre.txt) |
| `teec:base-seriespre` | as `teec:base-series` before the fixes were folded | the series before the fixes |
| `teec:series-design` | T2 | C1 for tee() and splice() between pipes in the design; the folded series fixes it (T2) (evidence/turn/teec_c1-seriespre.txt) |
| `teec:series-seriespre` | T2 | C1 for tee() and splice() between pipes in the series before the fixes; the folded series fixes it (T2) (evidence/turn/teec_c1-seriespre.txt) |
| `teefrz:base-design` | open (E1) | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `teefrz:base-seriespre` | as `teefrz:base-series` before the fixes were folded | the series before the fixes |
| `teefrz:series-design` | T1 | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `teefrz:series-seriespre` | T1 | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `teesig:base-design` | open (E1) | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `teesig:base-seriespre` | as `teesig:base-series` before the fixes were folded | the series before the fixes |
| `teesig:series-design` | T1 | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `teesig:series-seriespre` | T1 | E1 (also for tee() and splice() between pipes) without the fix; the folded series has it |
| `aiocs:base-series` | by design (E2, documented) | `aiocs_e1`: an aio read next to a buffer claimed for its confirm completes with -EINTR, as next to a claim for a fault (r5: a buffer that pipe_buf_try_confirm() doesn't pass "is claimed with the buffers behind it") |
| `aiocs:series-seriesr4` | by design (E2, documented) | as `aiocs:base-series`: before r5 the confirm waits with the lock held and the aio read waits on it |
| `csdir:base-series` | by design (R5) | `csdir_first`: a splice() to a file whose confirm fails writes the buffers in front first; per "splice: confirm buffers without the pipe lock": "When a buffer fails to be confirmed a splice to a file now writes the buffers in front of it first and ends at it, as read() and a splice to a socket already do. So far a splice to a file never wrote them." A property only: the splice retries at once and, with the whole batch dropped, never ends, so no outcome shows it |
| `csdir:series-seriesr4` | by design (R5) | as `csdir:base-series` |
| `lcsw:base-series` | by design (R5, M4) | `lcsw_alone_w1`: a write() no longer waits behind a read() whose confirm waits for a folio; per "pipe: confirm buffers without the pipe lock when reading": "Everyone else who wants the pipe waits for that too." `lcsw_alone_f1`: the close() of the splice takes the mutex in mainline (M4) |
| `lcsw:base-seriesr4` | by design (M4) | `lcsw_alone_f1`: the close() of the splice takes the mutex in mainline |
| `lcsw:series-seriesr4` | by design (R5) | `lcsw_alone_w1`, as `lcsw:base-series` |
| `lockd:base-series` | open (S2) | `lockd_sched`: a splice() out of the pipe takes more than a ring in one call without a scheduling point when a writer refills the pipe during its ->write_iter() (evidence/sched/lockd_sched-series.txt) |
| `lockd:base-seriesr3` | open (S2) | as `lockd:base-series` |
| `lockw:base-seriesr3` | by design (S1) | `lockw_sched`: the series before r4 lets a write whose memory keeps faulting do round after round without scheduling (evidence/sched/lockw_sched-seriesr3.txt) |
| `lockw:series-seriesr3` | by design (S1) | as `lockw:base-seriesr3`; the series has the cond_resched() of r4 |
| `lclaim:series-design` | - | (no difference: C1 is in both) |
| `lrw:series-design` | open (D2) | `lrw_alone_w1`: the series passes, the design fails. Two writes that start on an empty pipe both reserve in the design (W1); the write of 3 units can't merge its first unit into the buffer of the write of 1 unit, which wasn't there when it reserved, so it needs one slot more than in the series, and a read() that claimed the other slot and sits in its page fault keeps it waiting (trace: the design's lasso, w1 at `w_wait`, r1 at `r_fcopy`). In the series the 3-unit write merges and is done without the reader |
| `fill:series-design` | by design (D1) | the order of a splice's and a write's data relative to the reads (fill-1, fill-2 of evidence/series-design) |
| `room:series-design` | by design (D1) | a write() of 5 units links its pages one batch per reservation, the reads see them in other groups (room-1, room-2) |
| `vms:series-design` | by design (D1) | a write() of 1 unit reserves before vmsplice() and links after it (vms-1, vms-2) |

## Intended changes outside the models

The series changes these on purpose where no model looks; they are here so
that the list of intended changes is complete.

| Key | Class | What and why |
|---|---|---|
| `outside:private-pipe-charge` | by design | "pipe: don't charge the private pipe of a task to its user": sendfile() and copy_file_range() through the private pipe no longer fail with -ENOMEM once the user is at fs.pipe-user-pages-hard |
| `outside:private-pipe-splice-read` | by design | "splice: read into the private pipe when filling a pipe from a file": splice() from a file or a socket into a pipe reads into the task's private pipe first and moves the buffers over, so ->splice_read() never runs with the user pipe locked; modelled as such in the series (`F_*`), listed here for its effect on the private pipe's users |
