# The pipe without the lock across blocking I/O

Status: proposed, as modelled. The series "pipe, splice: stop holding
the pipe lock across blocking I/O" isn't sent yet; the model follows
the branch work.pipe.mutex.

Tree: work.pipe.mutex at 1410865e2680 (code tip 47ca7faf87c7) on vfs/master
55b53566aca7.

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/README.md) | read(), write(), splice() into and out of the pipe, vmsplice(), tee(), F_SETPIPE_SZ, pipe_release() and callers that wait with EPOLLET, poll() or SIGIO: the data, the claims, the reservations and who is told; every protection a switch |
| LKMM litmus (herd7) | [`litmus/`](litmus/README.md) | the three lockless mark protocols: the claim mark, poll()'s race breaker against the end of a reservation, the count of those who wait for room |

Since 8924feff66f3 (v4.9) the pipe lock is the outermost lock of
splice and is held while ->splice_read() waits for a socket, a tty,
/dev/fuse or a file, while ->write_iter() or sendmsg() waits for the
sink, and while read() or write() takes a page fault. Everyone else who
touches the pipe sleeps uninterruptibly on the lock meanwhile, close()
and exit included. The series drops the lock across all of that:

- a consumer claims the buffers at the tail, drops the lock for
  ->write_iter(), sendmsg() or the copy to faulting memory, and takes
  out what it used when it has the lock again; whoever else wants data
  sees a claimed tail as no data and leaves a mark, and only then does
  the end of the claim wake anyone up;
- a splice into the pipe reserves the room its read can fill, reads
  into the private pipe of its task without the lock and moves the
  buffers over; whoever waits for room in the kernel is counted and
  left a slot, whoever is told that there is no room and doesn't sleep
  leaves a mark like SOCK_NOSPACE, with a SIGIO twin, and poll() has
  tcp_poll()'s race breaker;
- a write that faults takes back what it added since it locked the
  pipe, copies aside and adds everything in one go; vmsplice() pins its
  pages without the lock and links them in one go;
- pipe_release() doesn't take the pipe lock, and waiting for it is
  killable;
- whoever lets go of the lock in the middle owes the wakeups first: the
  writers for room a reader made, the readers for data a writer added,
  the next exclusive waiter for a wakeup it doesn't use.

The TLA+ model checks every interleaving of these paths for small
layouts of two to four tasks on a pipe of one to three slots: the data
that goes through, what every call returns, the accounting of claims and
reservations, and that nobody sleeps on room or data that is there, also
while another task is in a page fault or in splice I/O that never ends.
The litmus tests check the barriers that the lockless marks rely on.

## Results

All 91 TLC configurations on 42 layouts and all 15 litmus tests come
out as expected (`tla/RESULTS.txt`, `litmus/RESULTS-lkmm.txt`):

- 24 safety configurations with every protection on pass: the
  invariants, and no task waiting for good in layouts that close
  their ends when done. The biggest has half a million states.
- 11 liveness configurations with every protection on pass
  `NoLostWakeup` while page faults, splice I/O and the start of a call
  may never happen; the biggest has 1.3 million states.
- 27 configurations with one protection off fail with the trace that
  protection prevents, in [`tla/traces/`](tla/traces/).
- 6 liveness configurations show that a task that sleeps for room has
  no progress guarantee next to a splice loop (F5).
- 16 witnesses show that the passing layouts reach what they are about:
  a write copying aside, a batch copied without the lock, a write merging
  into a claimed buffer, a claim turning a reader away, a reservation
  leaving a slot, waits for claims and reservations, EPOLLET waits, the
  marks, every task getting to the end.
- 7 configurations check that the fairness of the liveness runs is
  weak fairness of the model's steps.
- The barriers of the three lockless mark protocols hold under LKMM and
  each one is needed.

No defect in 1410865e2680 showed up. Everything that failed with every
protection on while the model was built was a mistake of the model: a
file splice that read less than the file had, an epoll registration that
started with a stale event, the bookkeeping of the units of a killed
write and of the call counters. All of them are fixed.

## Findings

| Finding | Shown by | Outcome |
|---|---|---|
| **F1** The series holds in every layout. With every protection of 1410865e2680 on, what was taken out of the pipe followed by what is in it is what went in, in order; write() and vmsplice() return how much they added, and that is the first part of what they were given; a write() that didn't stop for room and every vmsplice() go in as one piece; a reservation always fits what its read brings; the owner of a claim takes out exactly what it copied and nobody else touches it; read() never reports EOF with data in the pipe; max_usage plus what is reserved is the ring; room_waiters is the tasks counted in it, also when they are killed. No task waits for good in a closed layout, and with page faults, splice I/O and the start of calls allowed to take forever nobody sleeps on room or data that is there: in the kernel, in epoll_wait() with EPOLLET, in poll() or for SIGIO. | the `*_fixed` safety configurations (pass), the `l*_fixed` liveness configurations (`NoLostWakeup`, pass) | as modelled |
| **F2** The rules of the data path are load-bearing. Without the reservation another writer takes the room while the splice reads and what a socket or /dev/fuse handed out is lost. A resize that doesn't count the reserved slots leaves max_usage bigger than the ring. Without the claim a second consumer takes the buffers the first one copies or writes out without the lock. With EOF reported while the tail is claimed, read() returns EOF with data in the pipe. | `fill_no_reserve`, `sock_no_reserve` (staged-lost), `resizenb_no_resize_rsv` (Accounting), `two_no_claim`, `drain_no_claim` (claim-mismatch), `eof_no_claim_eof` (eof-with-data) | as modelled |
| **F3** Every rule of who is told is load-bearing, and each switched off brings back a lost wakeup: the mark a claim leaves for those it turns away (a reader, a resize), the room_nospace mark of a refusal for EPOLLET, poll(), SIGIO and a resize with O_NONBLOCK, poll()'s second look after its mark, the mark of a short count for lack of room (vmsplice(), splice()), vmsplice()'s wakeup after a short count from a pipe that has room, the wakeups owed before a fault drops the lock, passing on an exclusive wakeup that isn't used, was_empty looked at anew after an aside copy, and the wakeup of a resize that waits for a reservation. Among them are the defects the reviews of the series found and that it fixes: the lost reader wakeup of the reworked write path, the short counts that left no mark, the vmsplice() short count from a pipe with room. The barriers the marks rely on hold under LKMM and each is needed. | `two_no_claim_mark`, `resizec_no_claim_mark`, `lclaim_no_claim_mark`, `edge_no_nospace`, `poll_no_nospace`, `sigio_no_nospace`, `resizenb_no_nospace`, `ledge_no_nospace`, `edge_no_recheck`, `pollfirst_no_recheck`, `short_no_short_mark`, `fshort_no_short_mark`, `vms_no_vms_wake`, `big_no_pay`, `lrw_no_pay`, `lpass_no_pass_on`, `lrd_no_pass_on`, `rw_no_was_empty`, `big_no_was_empty`, `resize_no_unreserve_wake`; the litmus tests | as modelled |
| **F4** The end of a reservation has to tell whoever waits for room whenever the pipe has room, and not only when slots were left over. pipe_writable() loads ->head_tail and ->max_usage without ordering between them, and the end of a reservation stores ->max_usage in pipe_unreserve() before ->head when it links. A writer that is counted, gets the ->max_usage from before the unreserve and the head from after the link sees a full pipe and sleeps, while the reservation was cut by a slot left for it and used up, so the pipe has room and no slot was left over. TSO doesn't let pipe_writable() put those two together; arm64 and POWER do. pipe_end_reserve() checks for room, so the code is right; its comment says why. | `room_no_room_check` (deadlock, with the two loads of pipe_writable() as separate steps), `room_fixed` (pass) | as modelled |
| **F5** There is no progress guarantee for a task that sleeps for room next to a splice loop. The slot a reservation leaves for whoever waits is left while that reservation is held. Once it ends the slot is free room like any other, and with a single slot free pipe_reserve() takes it, as half of one is nothing. A blocking write(), a write() that copies aside, vmsplice() and tee() are woken up every time and the splice's next reservation can be first every time, in a fair schedule. The cover letter says that a single free slot goes to whoever is first; the model shows that whoever is first can be the splice for ever. FIX_SLOT and the counting of the aside copy, vmsplice() and tee() change who is first in practice but none of them is load-bearing for a property the model can check: switched off the lasso is the same. Not modelled, by reading only: mainline has the same exposure, as the woken writer has to take the pipe lock before the splice takes it again, and the splice fills the pipe under it. | `starve*_fixed` (violations of `Done_*`), `starver_witness_slotleft` | the design; documentation |
