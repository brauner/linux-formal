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
  cache buffer, ->release() (lock_sock() of an SMC socket) or
  cond_resched() keeps every other task that wants the mutex waiting, in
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
