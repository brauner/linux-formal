# The pipe without the lock across blocking I/O

Status: proposed, as modelled. The series "pipe, splice: stop holding
the pipe lock across blocking I/O" isn't sent yet; the model follows
the branch work.pipe.mutex.legible.

Tree: work.pipe.mutex.legible at 0d5958ff9f4f (code tip 94f149e4e501) on
vfs/master 55b53566aca7. The model was first written for work.pipe.mutex
at 1410865e2680 (code tip 47ca7faf87c7); what changed since is in
[`tla/README.md`](tla/README.md).

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/README.md) | read(), write(), splice() into and out of the pipe, vmsplice(), tee(), F_SETPIPE_SZ, pipe_release() and callers that wait with EPOLLET, poll() or SIGIO: the data, the claims, the reservations and who is told; every protection a switch; the starvation layouts also with a pipe lock taken in order (`PipeFifo.tla`) |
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
  pipe, reserves the room the rest needs, copies into pages of its own
  without the lock and adds them in one go; vmsplice() reserves its
  room, pins its pages without the lock and links them in one go;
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

All 126 TLC configurations on 55 layouts and all 15 litmus tests come
out as expected (`tla/RESULTS.txt`, `litmus/RESULTS-lkmm.txt`):

- 24 safety configurations with every protection on pass: the
  invariants, and no task waiting for good in layouts that close
  their ends when done.
- 13 liveness configurations with every protection on pass
  `NoLostWakeup` while page faults, splice I/O and the start of a call
  may never happen.
- 3 liveness configurations with every protection on fail
  `NoLostWakeup`: a writer sleeps on room that is there for as long as
  a reservation is held (F8). With the proposal `WRITABLE_MAX_FIRST`
  the two of them that were run with it pass, and the room check at the
  end of a reservation stays load-bearing with it.
- 30 configurations with one protection off fail with the trace that
  protection prevents, in [`tla/traces/`](tla/traces/).
- 2 configurations with opipe_prep()'s look able to come out either way
  pass (F6).
- 18 liveness configurations show that a task that sleeps for room has
  no progress guarantee next to a splice loop (F5), 12 of them with a
  pipe lock taken in order (`PipeFifo.tla`), which passes its own
  invariants.
- 21 witnesses show that the passing layouts reach what they are about:
  a write copying into pages of its own, its merge units finding no
  room, a writer waiting behind another one's fault, vmsplice() getting
  its pages with room reserved, a batch copied without the lock, a write
  merging into a claimed buffer, a claim turning a reader away, a
  reservation leaving a slot, waits for claims and reservations, EPOLLET
  waits, the marks, tasks queued at the lock, every task getting to the
  end.
- 7 configurations check that the fairness of the liveness runs is
  weak fairness of the model's steps.
- 4 configurations hold the series against properties the spinlock
  design of [`../spinlock/`](../spinlock/README.md) adds: a write copies
  with page faults disabled and the lock held (`rw_copylocked`), and an
  O_NONBLOCK read() gets -EAGAIN with data in the pipe while another
  read's copy faults (`nbrd_data`); both layouts pass everything else
  (`nbrd_fixed`, `lnbrd_fixed`).
- The barriers of the three lockless mark protocols hold under LKMM and
  each one is needed.

One lost wakeup showed up, F8. It isn't new: the same layout with a
splice() fails at 1410865e2680 too, the layouts of that model just
didn't reach it. Every other property that held at 1410865e2680 holds.
Two configurations with a protection off no longer failed in their old
layouts, both because of the reworked write path, and moved to layouts
where the protection bites: a reader's wakeup before its page fault
(`lrw_no_pay` is now `lpay_no_pay`) and the pass-on of a writer's
wakeup (`lpass_no_pass_on` is now `lpass2_no_pass_on`, F7).

## Findings

| Finding | Shown by | Outcome |
|---|---|---|
| **F1** The series holds in every layout. With every protection of 0d5958ff9f4f on, what was taken out of the pipe followed by what is in it is what went in, in order; write() and vmsplice() return how much they added, and that is the first part of what they were given; a write() that didn't stop for room and every vmsplice() call go in as one piece; a reservation always fits what its read, its write or its pages bring; the owner of a claim takes out exactly what it copied and nobody else touches it; read() never reports EOF with data in the pipe; max_usage plus what is reserved is the ring; room_waiters is the tasks counted in it, also when they are killed. No task waits for good in a closed layout, and with page faults, splice I/O and the start of calls allowed to take forever nobody sleeps on room or data that is there, in the kernel, in epoll_wait() with EPOLLET, in poll() or for SIGIO, except for F8. | the `*_fixed` safety configurations (pass), the `l*_fixed` liveness configurations but `ltorn`, `lspl` and `lvmsr` (`NoLostWakeup`, pass) | as modelled |
| **F2** The rules of the data path are load-bearing. Without the reservation another writer takes the room while the splice reads and what a socket or /dev/fuse handed out is lost, and vmsplice() hits the WARN of vmsplice_link_pages(). Without its reservation a write that faults puts its pages into a full pipe, and so do the merge units of such a write if they take the last slot when the last buffer can't take them anymore. A resize that doesn't count the reserved slots leaves max_usage bigger than the ring. Without the claim a second consumer takes the buffers the first one copies or writes out without the lock. With EOF reported while the tail is claimed, read() returns EOF with data in the pipe. | `fill_no_reserve`, `sock_no_reserve` (staged-lost), `vms_no_reserve` (link-warn), `rw_no_write_reserve`, `rw_no_merge_room`, `resizenb_no_resize_rsv` (Accounting), `two_no_claim`, `drain_no_claim` (claim-mismatch), `eof_no_claim_eof` (eof-with-data) | as modelled |
| **F3** Every rule of who is told is load-bearing, and each switched off brings back a lost wakeup: the mark a claim leaves for those it turns away (a reader, a resize), the room_nospace mark of a refusal for EPOLLET, poll(), SIGIO and a resize with O_NONBLOCK, poll()'s second look after its mark, the mark of a short count for lack of room (vmsplice(), splice()), the wakeups owed before a fault drops the lock, passing on an exclusive wakeup that isn't used, was_empty looked at anew after the relock of a write that faulted, and the wakeup of a resize that waits for a reservation. The barriers the marks rely on hold under LKMM and each is needed. | `two_no_claim_mark`, `resizec_no_claim_mark`, `lclaim_no_claim_mark`, `edge_no_nospace`, `poll_no_nospace`, `sigio_no_nospace`, `resizenb_no_nospace`, `ledge_no_nospace`, `edge_no_recheck`, `pollfirst_no_recheck`, `short_no_short_mark`, `fshort_no_short_mark`, `big_no_pay`, `lpay_no_pay`, `lpass2_no_pass_on`, `lrd_no_pass_on`, `rw_no_was_empty`, `big_no_was_empty`, `resize_no_unreserve_wake`; the litmus tests | as modelled |
| **F4** The end of a reservation has to tell whoever waits for room whenever the pipe has room, and not only when slots were left over. pipe_writable() loads ->head_tail and ->max_usage without ordering between them, and the end of a reservation stores ->max_usage in pipe_unreserve() before ->head when it links. A writer that is counted, gets the ->max_usage from before the unreserve and the head from after the link sees a full pipe and sleeps, while the reservation was cut by a slot left for it and used up. TSO doesn't let pipe_writable() put those two together; arm64 and POWER do. The same rule tells a vmsplice() caller that got a short count from a pipe that a reader made room in meanwhile, which 1410865e2680 did with a wakeup of its own. pipe_end_reserve() checks for room, so the code is right. | `room_no_room_check`, `vms_no_room_check` (deadlock), `room_fixed`, `vms_fixed` (pass) | as modelled |
| **F5** There is no progress guarantee for a task that sleeps for room next to a splice loop. The slot a reservation leaves for whoever waits is left while that reservation is held. Once it ends the slot is free room like any other, and with a single slot free pipe_reserve() takes it, as half of one is nothing. A blocking write(), a write() that faults, vmsplice() and tee() are woken up every time and the splice's next reservation can be first every time, in a fair schedule. A pipe lock taken in the order the tasks get to it changes nothing: the sleeper isn't at the lock when the room goes. Mainline has the same exposure, see [`../mainline/`](../mainline/README.md). | `starve*_fixed`, `starve*fifo_fixed`, `starve*fifo_nofifo` (violations of `Done_*`), `starver_witness_slotleft` | the design; documentation |
| **F6** opipe_prep()'s look without the lock may say anything: with head and tail read separately, as the code did before pipe_is_full_lockless(), it can describe a pipe that never was, and link_pipe() looks again with both pipes locked. Nothing breaks either way. | `tee_no_snapshot`, `ltee_no_snapshot` (pass) | harmless; the code reads them in one go now |
| **F8** A writer can sleep on room that is there for as long as someone else holds a reservation. pipe_writable() loads ->head_tail and then ->max_usage (fs/pipe.c:943-950 at 0d5958ff9f4f). A writer queues (anon_pipe_write() p:1310-1315, pipe_wait_writable() p:1929-1936) and loads the head of a pipe with one buffer in it. A reader takes that buffer out; the pipe wasn't full, so the reader wakes nobody (anon_pipe_consume() p:666-670). A reservation starts and lowers ->max_usage (__pipe_reserve() p:321-326, from splice_file_to_pipe() s:1413 and vmsplice_to_pipe() s:1830 through pipe_reserve() p:329-337, and from anon_pipe_write_fault() p:1053). The writer loads ->max_usage, puts it together with the old head and sees a full pipe. The pipe never was full, nobody makes room, and only the end of the reservation wakes the writer (pipe_end_reserve() p:398-408): with a page fault on FUSE-backed memory or a splice from a socket that has no data, never. This is the other way round from F4, and the room check of the end of a reservation can't help, as the writer sleeps while the reservation is held. The series has it since 1410865e2680 through splice() into the pipe; at 0d5958ff9f4f a write that faults and vmsplice() are two more ways in. Mainline doesn't have it: there ->max_usage only changes with F_SETPIPE_SZ, and pipe_resize_ring() wakes up the writers. Loading ->max_usage first, with smp_rmb() between the two loads, leaves only the mixes that come with a full pipe getting room, and a read from a full pipe, the end of a reservation and a resize wake up the writers then. poll()'s second look in pipe_poll_room() p:1433-1434 has the same order and, by reading, the same exposure. | `ltorn_fixed`, `lspl_fixed`, `lvmsr_fixed` (violations of `NoLostWakeup`), `ltorn_maxfirst`, `lspl_maxfirst` (pass), `room_maxfirst_no_room_check` (deadlock); the same layout as lspl at 1410865e2680 also fails | **open**: a lost wakeup while a reservation is held; fix proposed, not in the code |
| **F7** A write that faults holds the room it reserved for as long as its copy takes. Another writer that wants that room sleeps until the copy is done, interruptibly, and isn't woken in between, which isn't a lost wakeup as the room isn't there for it. At 1410865e2680 the room stayed free while the write copied aside. Passing on a writer's wakeup matters where the reservation leaves room over. | `lpass_witness_waitsbehindfault` (reached), `lpass_fixed` (pass), `lpass2_no_pass_on` | the design of 0d5958ff9f4f |
