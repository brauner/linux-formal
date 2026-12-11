# Classified differences between the models

Every difference `diff.py` reports between two models has a line here,
keyed `<layout>:<model a>-<model b>`; one that hasn't is marked NEW.

- (a) intended: a behaviour the series or the design changes on purpose,
  with the commit (subject at work.pipe.mutex.legible a5847e22f0ed) or the
  step of the design;
- (b) unintended: a behavioural change nobody asked for, with the trace
  and the code path; this is what the comparison is for;
- (c) model artifact: a difference the code doesn't have, with why.

The evidence of an outcome that only one model has is in
[`evidence/`](evidence/): the trace to it in the model that has it (a
configuration whose invariant the outcome breaks, `witness.py`), and the
run of the other model, which checks every state and doesn't reach it.
Line numbers are those of mainline 55b53566aca7 (base) and of
0d883480335a (series code, the same lines at a5847e22f0ed for these
functions, semcode).

## The mechanisms

- **M1, reservations.** A splice() into the pipe reserves room, reads its
  source into the task's private pipe without the pipe lock and moves the
  buffers over (splice_file_to_pipe() fs/splice.c:1392-1443). A file read
  reserves one slot per page it touches plus two
  (splice_read_slots() fs/splice.c:1321-1329), a source that hands out
  fragments, a socket, all the room. Reserved room counts as used: an
  O_NONBLOCK write(), tee() or vmsplice() gets -EAGAIN or a short count
  while it is held, even next to an empty pipe, an O_NONBLOCK F_SETPIPE_SZ
  that would have to wait for it gets -EBUSY, and the end of the
  reservation tells them (EPOLLOUT, poll(), SIGIO). In mainline the same
  calls sleep on the pipe mutex while the splice reads its source
  (do_splice_read() under the lock, fs/splice.c:1242-1246), O_NONBLOCK or
  not. "pipe: let a splice reserve room in a pipe", "splice: read into the
  private pipe when filling a pipe from a file", "pipe: tell whoever was
  refused room when a reservation ends".
- **M2, a write that faults.** A write() whose copy needs a page fault
  reserves room, copies without the lock and links the pages
  (anon_pipe_write_fault()). Others' data can land before its pages, and
  inside a write of more than a page (PIPE_BUF): POSIX allows that, a
  write of at most PIPE_BUF stays in one piece (`write-split` holds). In
  mainline the fault is taken with the mutex held (anon_pipe_write(),
  fs/pipe.c:534-611). "pipe: don't take page faults with the pipe locked
  when writing".
- **M3, a read that faults.** A read() whose copy needs a page fault
  claims the tail buffers and copies them without the lock; writers and
  splices go on meanwhile (in mainline copy_page_to_iter() runs with the
  mutex held, fs/pipe.c:376, taken at 315). "pipe: don't take page faults
  with the pipe locked when reading", "pipe: let a consumer claim the
  buffers at the tail".
- **M4, nobody waits for a stalled holder.** In mainline whoever wants
  the mutex waits for a holder that sits in a page fault, in
  ->write_iter() (iter_file_splice_write() fs/splice.c:661, locked
  607-699), in the read of a splice's source, or in getting vmsplice()'s
  pages (vmsplice_to_pipe() fs/splice.c:1505-1511, iter_to_pipe() 1413),
  and so does close() (pipe_release() fs/pipe.c:770). The series holds
  the lock across none of them and close() doesn't take it. "pipe: don't
  take page faults with the pipe locked when reading/writing", "splice:
  don't hold the pipe lock across ->write_iter()", "splice: don't hold the
  pipe lock across sock_sendmsg()", "splice: get the pages for vmsplice()
  without the pipe lock", "pipe: don't take the pipe lock in
  pipe_release()".
- **D1, the design's writes.** Every write() reserves its room, copies
  into pages of its own without the lock and links them
  (IMPLEMENTATION.md W1-W3; PipeSpin.tla `W_Lock`, `W_FCopy`, `W_FLock`):
  its buffers land at other points relative to reads and splices than in
  the series, whose writes copy under the lock unless they fault.

## Unintended changes

- **C1, a reader starves next to a splice() out of the pipe that keeps
  failing.** `lclaim_alone_d1` passes in mainline and fails in the series
  and the design (evidence/alone/lclaim_alone_d1-series.txt). A splice()
  out of the pipe claims the tail and calls ->write_iter() without the
  lock (iter_file_splice_write() in the series); when that fails and the
  caller retries at once, the claim ends, the reader that waits for it is
  woken (pipe_unclaim() fs/pipe.c:466-480 at a5847e22f0ed wakes rd_wait
  for claim waiters), and the retry claims the tail again before the
  reader looks, every time: the reader sees a claimed tail, no data, and
  sleeps again (pipe_readable() and pipe_claimed() fs/pipe.c:441-450). In
  mainline the splice holds the mutex across ->write_iter() and the
  reader waits for the mutex, whose handoff gives it a turn between the
  retries. By reading, the same would hold for splice_to_socket() and a
  caller that retries on -EAGAIN without waiting (not modelled). Like F5
  a lack of a progress guarantee, but new in the series: (b).
- **D2, the design's writes merge less.** See `lrw:series-design`: a
  write can need one slot more in the design than in the series, and
  wait for a reader the series' write never needs; with O_NONBLOCK that
  is an -EAGAIN or a short count the series wouldn't give. (b) for the
  design, a consequence of reserving before the copy (IMPLEMENTATION.md
  W1, D1).

## Differences found by diff.py

| Key | Class | What and why |
|---|---|---|
| `edge:base-series` | (a) M1 | an O_NONBLOCK write() gets -EAGAIN next to an empty pipe while splice() from a socket holds all the room, and EPOLLOUT when it ends (evidence/base-series/edge-1.txt) |
| `poll:base-series` | (a) M1 | the same with poll() (poll-1) |
| `pollfirst:base-series` | (a) M1 | the same with poll() before every write() (pollfirst-1) |
| `sigio:base-series` | (a) M1 | the same with SIGIO (sigio-1) |
| `tee:base-series` | (a) M1 | tee() with SPLICE_F_NONBLOCK gets -EAGAIN or a short count while splice() holds a reservation, and EPOLLOUT when it ends (tee-1, tee-2) |
| `short:base-series` | (a) M1 | an O_NONBLOCK vmsplice() gets a short count while a splice() from a file at its end holds a reservation, and EPOLLOUT when it ends (short-1) |
| `fshort:base-series` | (a) M1 | a splice() with SPLICE_F_NONBLOCK gets short counts while another splice() holds a reservation, and EPOLLOUT (fshort-1, fshort-2) |
| `resizenb:base-series` | (a) M1 | an O_NONBLOCK F_SETPIPE_SZ gets -EBUSY while a splice() holds the room it would take away (pipe_shrink_wait()), then EPOLLOUT when the reservation ends, and succeeds (resizenb-1) |
| `fill:base-series` | (a) M1 | the data of a splice() from a file lands after a read that mainline's lock would have kept out (fill-*) |
| `big:base-series` | (a) M2 | a write() of 1 unit that faults reserves a slot; a write() of two pages fills the rest, and the 1 unit lands between its pages (big-1) |
| `rw:base-series` | (a) M2, M3 | a write() of 1 unit that faults reserves a slot, a write() of 3 units (more than PIPE_BUF) merges into a buffer a faulting read() has claimed and waits, and the 1 unit lands between its parts (rw-1) |
| `kill:base-series` | (a) M3 | a write() adds a page while a read() copies a claimed buffer without the lock; the reader is killed and the writer gets its count and then -EPIPE (kill-1) |
| `efault:base-series` | (a) M2, M3 | the same interleavings as `rw` with memory that may not be there: a write's or a read's copy that faults runs without the lock, so the other writer's unit lands inside a write of 3 units (more than PIPE_BUF) and a partial count from -EFAULT comes with other orders of the data; the -EFAULT results themselves are mainline's too (evidence/base-series/efault-1.txt if present, else by the mechanism: PLAUSIBLE) |
| `big:base-design` | (a) M2, as `big:base-series` | the design keeps the series' change |
| `edge:base-design` | (a) M1, as `edge:base-series` | the design keeps the series' change |
| `efault:base-design` | (a) M2, M3, as `efault:base-series` | the design keeps the series' change |
| `fill:base-design` | (a) M1 and D1, as `fill:base-series` and `fill:series-design` | the design keeps the series' change |
| `fshort:base-design` | (a) M1, as `fshort:base-series` | the design keeps the series' change |
| `kill:base-design` | (a) M3, as `kill:base-series` | the design keeps the series' change |
| `poll:base-design` | (a) M1, as `poll:base-series` | the design keeps the series' change |
| `pollfirst:base-design` | (a) M1, as `pollfirst:base-series` | the design keeps the series' change |
| `resizenb:base-design` | (a) M1, as `resizenb:base-series` | the design keeps the series' change |
| `room:base-design` | (a) D1, as `room:series-design` | the design keeps the series' change |
| `rw:base-design` | (a) M2, M3, as `rw:base-series` | the design keeps the series' change |
| `short:base-design` | (a) M1, as `short:base-series` | the design keeps the series' change |
| `sigio:base-design` | (a) M1, as `sigio:base-series` | the design keeps the series' change |
| `tee:base-design` | (a) M1, as `tee:base-series` | the design keeps the series' change |
| `vms:base-design` | (a) D1, as `vms:series-design` | the design keeps the series' change |
| `lclaim:base-series` | (a) M4; and (b) C1 below for `lclaim_alone_d1` | `lclaim_alone_w1`: close() of the writer waits for the mutex in mainline while a splice() out of the pipe sits in ->write_iter() (evidence/alone/lclaim_alone_w1-base.txt) |
| `lclaim:base-design` | (a) M4; and (b) C1 below for `lclaim_alone_d1` | as `lclaim:base-series` |
| `lfill:base-series` | (a) M4 | `lfill_alone_f1`: the splice() waits for the mutex while a write() sits in its page fault |
| `lfill:base-design` | (a) M4 | as `lfill:base-series` |
| `lmix:base-series` | (a) M4 | `lmix_alone_f1`: the same |
| `lmix:base-design` | (a) M4 | as `lmix:base-series` |
| `lnbrd:base-series` | (a) M4 | `lnbrd_alone_w1`: close() of the writer waits for the mutex while a read() sits in its page fault |
| `lnbrd:base-design` | (a) M4 | as `lnbrd:base-series` |
| `lrd:base-series` | (a) M4 | `lrd_alone_w1`: the same |
| `lrd:base-design` | (a) M4 | as `lrd:base-series` |
| `lrw:base-series` | (a) M4 | `lrw_alone_w1`: close() of the writer waits for the mutex while a read() sits in its page fault |
| `lrw:base-design` | (a) M4 | as `lrw:base-series` |
| `lshort:base-series` | (a) M4 | `lshort_alone_f1`, `lshort_alone_v1`: the splice() and vmsplice() wait for the mutex while the other one's source read or page pinning never ends |
| `lshort:base-design` | (a) M4 | as `lshort:base-series` |
| `ltorn:base-series` | (a) M4 | `ltorn_alone_w1`: a write() waits for the mutex while another write() sits in its page fault |
| `ltorn:base-design` | (a) M4 | as `ltorn:base-series` |
| `lpass2:base-series` | (a) M4 | a write() waits for the mutex while another write() sits in its page fault (if the runs still going at the commit differ) |
| `lpass2:base-design` | (a) M4 | as `lpass2:base-series` |
| `lclaim:series-design` | - | (no difference: C1 is in both) |
| `lrw:series-design` | (b) D2 | `lrw_alone_w1`: the series passes, the design fails. Two writes that start on an empty pipe both reserve in the design (W1); the write of 3 units can't merge its first unit into the buffer of the write of 1 unit, which wasn't there when it reserved, so it needs one slot more than in the series, and a read() that claimed the other slot and sits in its page fault keeps it waiting (trace: the design's lasso, w1 at `w_wait`, r1 at `r_fcopy`). In the series the 3-unit write merges and is done without the reader |
| `fill:series-design` | (a) D1 | the order of a splice's and a write's data relative to the reads (fill-1, fill-2 of evidence/series-design) |
| `room:series-design` | (a) D1 | a write() of 5 units links its pages one batch per reservation, the reads see them in other groups (room-1, room-2) |
| `vms:series-design` | (a) D1 | a write() of 1 unit reserves before vmsplice() and links after it (vms-1, vms-2) |

## Intended changes outside the models

The series changes these on purpose where no model looks; they are here so
that the list of intended changes is complete.

| Key | Class | What and why |
|---|---|---|
| `outside:private-pipe-charge` | (a) | "pipe: don't charge the private pipe of a task to its user": sendfile() and copy_file_range() through the private pipe no longer fail with -ENOMEM once the user is at fs.pipe-user-pages-hard |
| `outside:private-pipe-splice-read` | (a) | "splice: read into the private pipe when filling a pipe from a file": splice() from a file or a socket into a pipe reads into the task's private pipe first and moves the buffers over, so ->splice_read() never runs with the user pipe locked; modelled as such in the series (`F_*`), listed here for its effect on the private pipe's users |
