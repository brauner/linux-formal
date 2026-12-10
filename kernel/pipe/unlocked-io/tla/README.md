# TLA+ model of the pipe without the lock across blocking I/O

Tree: work.pipe.mutex at 1410865e2680 (code tip 47ca7faf87c7) on vfs/master
55b53566aca7. Line numbers below are of that tree.

`Pipe.tla` models one pipe and the tasks that use it: read() and
write() with the copies that may need page faults, splice() out of the
pipe through ->write_iter(), splice() into the pipe from a file or a
socket through the private pipe of the task, vmsplice() into the pipe,
tee() into the pipe from an input that always has data, F_SETPIPE_SZ,
and callers that don't block and wait with EPOLLET, poll() or SIGIO.
A buffer holds units of data, PG of them fit into a page, and a write
merges into the last buffer as long as it has room in its page. With
`Track` every unit carries the task that made it and its number, and
the model keeps the order in which units went into the pipe and came
out of it.

Every section of code that runs with the pipe locked is one step.
Nothing in the paths modelled here sleeps with the pipe locked anymore
(the cover letter lists what still does: pipe_buf_confirm() of a page
cache folio, smc's ->release(), allocations), so the mutex is the
atomicity of those steps, and a task that may be killed can always
take the error path of mutex_lock_killable(). What runs without the
pipe lock is a step of its own: the page fault of a copy, the source
read and the sink write of a splice, getting at the pages of
vmsplice(), the looks of a lockless check, a wait, the wakeups after an
unlock, pipe_release().

## Abstractions

* The ring is a sequence of buffers from the tail to the head. Resizing
  it moves nothing, so a claim stays "the first buffers from the tail"
  and nobody can keep a pointer into the ring by construction: the
  consumers keep what the kernel keeps, a snapshot of the units they
  copy (`snap`), and look the buffers up again after the relock.
* A wait (`Wait`) puts the task on the queue and looks at the condition
  in one step, which is what prepare_to_wait_event() before the
  condition guarantees. A wakeup takes the tasks it wakes off the queue
  (autoremove_wake_function()); every non-exclusive waiter and the
  first exclusive one for `wake_up_interruptible{,_sync}_poll()`, all
  of them for `wake_up_all()`. Poll and epoll entries stay on the queue
  and get an event from every wakeup of it. kill_fasync() sets the
  SIGIO flag of every task registered on that end.
* With `Torn` the two loads of pipe_writable() (->head_tail, then
  ->max_usage, 924-931) are steps of their own and may come in either
  order, as nothing orders them; the waiter is on the queue before the
  first. Otherwise a lockless check reads the pipe in one step.
  poll()'s race breaker always has its two looks as separate steps:
  `E_Wait`/`E_Poll` the first, `E_Mark`/`E_PMark` the marks and the
  second.
* The model is sequentially consistent. The ordering the lockless marks
  need, a full barrier on both sides, is checked under the Linux kernel
  memory model by the litmus tests in [`../litmus/`](../litmus/README.md).
* The source of a splice into the pipe hands out one unit per buffer
  and doesn't merge (flags 0 in splice_to_pipe()). A file reads what it
  has up to what fits into the reservation; a socket may return less.
  The sink of a splice out of the pipe takes any part of what was
  claimed or fails. tee()'s input pipe always has data nobody claims.
* A copy with page faults disabled either goes through or comes up
  short with nothing copied, as the callers revert a partial copy. The
  copy without the lock gets the memory (`flt = "slow"`) or may fail at
  any page (`"efault"`).
* A task may get a fatal signal (`kill`): interruptible waits end, the
  killable lock steps fail, and the task closes its end when it is back
  in userspace. Other signals and restarts aren't modelled.
* Callers that don't block wait after -EAGAIN and after a short count,
  epoll(7)'s rule for writes: EPOLLET registered before the first call
  (its first event consumed), poll() around each retry or before every
  call, or SIGIO with O_ASYNC set from the start. A splice from a file
  waits after a short count only while the file has more to give: a
  count that is short because the file ends says nothing about room.
* The ends of the pipe are open from the start and closed by the tasks
  that hold them when they are done. A writer with `aw` closes only
  once the pipe is empty or has no readers, so that a reader that isn't
  told about data hangs the model instead of being saved by the close.

Not modelled: FIFOs and fifo_open(), splice() between two pipes beyond
what tee() into the pipe covers, vmsplice() to memory and
splice_to_socket() (the claim works as in iter_file_splice_write()),
watch queues, packet mode (O_DIRECT), io_uring, -ENOMEM, the user and
memcg limits, pipe_buf_confirm() failures and zero-length buffers.

## Actions

`p:` is fs/pipe.c, `s:` fs/splice.c, `h:` include/linux/pipe_fs_i.h.

| Action | Kernel |
|---|---|
| `W_Begin`, `W_Lock` | anon_pipe_write() p:1274: anon_pipe_prefill_and_lock() p:1306 (killable), the readers p:1321, was_empty p:1342, the merge p:1343-1374 and the loop p:1376-1486 up to the next unlock, as `WStart`/`WLoop`. A copy with page faults disabled that comes up short (`fk`) takes back what this lock hold added with anon_pipe_aside_begin() p:1010, p:1360/1411 |
| `W_Wait`, `W_Wait2` | the wait for room p:1461-1466: room_waiters + 1 with the pipe locked, the readers told after the unlock, wait_event_interruptible_exclusive(wr_wait, pipe_writable()) whose result is ignored |
| `W_Relock` | wake_next_writer = true, __pipe_lock_killable() p:1468, room_waiters - 1, was_empty and the readers looked at again p:1476-1485, then the loop |
| `W_ACopy` | anon_pipe_aside_copy() p:1086 without the lock: the merge page, then pages up to `want` |
| `W_ALock` | the relock in anon_pipe_aside_copy() p:1134 and anon_pipe_write_aside() p:1219 from p:1240 on: room_waiters - 1, was_empty p:1244, anon_pipe_aside_add() p:1141, "It didn't fit" p:1261-1269, or the next copy with anon_pipe_write_unlock() p:1063 |
| `W_Ret` | out: p:1489-1495 (pipe_set_nospace() for a refusal p:1491) and out_unlocked: p:1497-1514 are in `WOut` and `Post`; here the result is checked and the caller retries, waits or goes on |
| `R_Begin`, `R_Lock` | anon_pipe_read() p:658: __pipe_lock_killable() p:671, the loop p:683-863 as `RLoop`: pipe_claimed() p:756, the copy with page faults disabled p:783, pipe_read_made_room() p:828, EOF p:838, -EAGAIN p:842 |
| `R_Wait`, `R_Intr`, `R_Relock` | wait_event_interruptible_exclusive(rd_wait, pipe_readable()) p:856, -ERESTARTSYS p:857, wake_next_reader p:859, __pipe_lock_killable() p:860 |
| `R_FCopy`, `R_FRelock` | the fault path: pipe_tail_bytes() p:793, pipe_copy_tail_fault() p:520 (the batch, the claim p:551, the unlock and the wakeup it owes p:552-556, the copy p:558-565, mutex_lock() p:567, pipe_end_claim() p:568), anon_pipe_read_fault() p:611 takes out what was copied |
| `D_Begin`, `D_Lock` | iter_file_splice_write() s:627: pipe_lock_killable() s:647, splice_from_pipe_next() s:661/446 as `DNext`/`DHas`, the vector s:680-700, splice_claim_and_unlock() s:707/585 |
| `D_Wait`, `D_WRelock` | pipe_wait_readable() s:474, p:2084: the writers told first s:469-472, wait_event_interruptible(rd_wait, pipe_readable()), pipe_lock() |
| `D_IO`, `D_Relock` | ->write_iter() s:708, splice_lock_claimed() s:709, what was written taken out s:728-744, splice_unclaim() s:713/745, splice_from_pipe_end() s:749 |
| `F_Begin`, `F_Lock` | splice_file_to_pipe() s:1452: pipe_lock_killable() s:1465, wait_for_space() s:1468/1301 as `FSpace`, pipe_reserve() s:1473, p:2344 |
| `F_Wait`, `F_Wait2`, `F_WRelock` | pipe_wait_writable() p:2091: room_waiters + 1, wait_event_interruptible(wr_wait, pipe_writable()), pipe_lock(), room_waiters - 1 |
| `F_Read` | do_splice_read() into the private pipe s:1479, its ring sized to the reservation s:1477 |
| `F_Link` | pipe_lock() s:1486, pipe_unreserve() p:2366, splice_private_to_pipe() s:1488, the short count s:1494, pipe_end_reserve() s:1496, p:2393 with pipe_check_space() p:404; pipe_write_space() s:1506, p:2411 and wakeup_pipe_readers() s:1508 after the unlock |
| `V_Begin`, `V_Look`, `V_Lock`, `V_Wait`, `V_Wait2`, `V_WRelock` | vmsplice_to_pipe() s:1928: wait_for_space_unlocked() s:1949/1889, the lockless look s:1896, the locked wait for space and the count s:1900-1910 |
| `V_Get`, `V_Link` | vmsplice_get_pages() s:1962 without the lock, vmsplice_link_pages() s:1968 with the short count's wakeup s:1978-1980 or mark s:1981-1984, the count dropped s:1989-1992, what didn't fit given back and the retry s:1995-2008, the wakeups s:2012-2016 |
| `T_Begin`, `T_Prep`, `T_PLock`, `T_Wait`, `T_Wait2`, `T_WRelock`, `T_Lock` | link_pipe() s:2330: opipe_prep() s:2345/2142 with its lockless look and the count, pipe_double_lock_killable() s:2354, the count dropped s:2355-2358, the loop s:2365-2436 with the marks s:2388/2395 |
| `Z_Lock`, `Z_WCl`, `Z_WRs` | pipe_fcntl() p:2642 F_SETPIPE_SZ: pipe_shrink_wait() p:2611 with pipe_wait_unclaimed() p:356 and pipe_wait_unreserved() p:2426, pipe_set_size() p:2536, pipe_resize_ring() p:2464 |
| `E_Wait`, `E_Mark` | epoll_wait() with EPOLLET: ep_send_events() runs pipe_poll() p:1595 for the item: the first look, then pipe_poll_room() p:1579: the marks and the race breaker p:1587-1591 |
| `E_Poll`, `E_PMark`, `E_PSleep`, `E_PDone` | poll(): poll_wait() p:1622, pipe_poll(), asleep until a wakeup hits the entry, pipe_poll() again |
| `E_Sig` | SIGIO arrives, the handler retries |
| `Post` | the wakeups after an unlock: `"rd1"`/`"wr1"` wake_up_interruptible{,_sync}_poll(), `"rdA"`/`"wrA"` wake_up_all(), `"sigr"`/`"sigw"` kill_fasync(), `"uncl"` pipe_wake_unclaimed() p:324 |
| `Fin`, `Die` | close: pipe_fasync() off, eventpoll_release(), pipe_release() p:1703 without the pipe lock: the counts under i_lock, both queues woken and SIGIO for the last reader or writer p:1715-1723 |
| `Kill` | a fatal signal; it wakes the task out of an interruptible sleep |

The lockless marks: pipe_claimed() h:278 in `ClaimedMark`,
pipe_end_claim() p:305 in `EndClaim`, pipe_set_nospace() h:461 in
`SetNospace`, pipe_check_space() p:404 in `CheckSpace`,
pipe_read_made_room() p:432 in `MadeRoom`.

## Switches

Each `FIX_*` is a protection the series has. TRUE is the code at
1410865e2680.

| Switch | Off means |
|---|---|
| `FIX_RESERVE` | splice_file_to_pipe() reads without reserving room first; what doesn't fit afterwards is dropped (the WARN in splice_private_to_pipe()) |
| `FIX_RESIZE_RSV` | pipe_resize_ring() doesn't count the reserved slots: `nr_slots < n` and `max_usage = nr_slots` |
| `FIX_CLAIM` | consumers don't claim the buffers they copy or write out without the lock |
| `FIX_CLAIM_EOF` | read() reports EOF when the writers are gone although the tail is claimed |
| `FIX_CLAIM_MARK` | pipe_claimed() leaves no mark and the end of a claim wakes nobody |
| `FIX_NOSPACE` | nobody leaves room_nospace/room_async: not a refusal, not poll(), not a resize with O_NONBLOCK |
| `FIX_POLL_RECHECK` | pipe_poll_room() decides on its first look and doesn't look again after the marks |
| `FIX_SHORT_MARK` | a short count for lack of room (splice into the pipe, vmsplice(), tee()) leaves no mark |
| `FIX_VMS_WAKE` | vmsplice() doesn't wake the writers after a short count from a pipe that has room |
| `FIX_SLOT` | pipe_reserve() takes all the room even when someone waits for it |
| `FIX_COUNT_ASIDE` | a write that copies aside isn't counted in room_waiters |
| `FIX_COUNT_VMS` | vmsplice() isn't counted between its look and its link |
| `FIX_COUNT_TEE` | tee() isn't counted between opipe_prep() and the two locks |
| `FIX_PAY` | a reader that faults doesn't tell the writers about the room it made before it drops the lock, and a write that copies aside doesn't tell the readers about what it added |
| `FIX_PASS_ON` | an exclusive wakeup that isn't used isn't passed on: wake_next_writer, wake_next_reader |
| `FIX_WAS_EMPTY` | after the relock of an aside copy the write takes the pipe for not empty, as an earlier version did |
| `FIX_ROOM_CHECK` | the end of a reservation tells only if slots were left over (nr < reserved), not if the pipe has room |
| `FIX_UNRESERVE_WAKE` | pipe_unreserve() doesn't wake a resize that waits for the reservation |

## Properties

* `Integrity`: what was taken out of the pipe followed by what is in
  it is what went in, in order. Nothing is lost, duplicated or
  reordered.
* `Accounting`: max_usage plus what is reserved is the size of the
  ring, the ring never holds more than max_usage, and what is reserved
  is the sum of the reservations of the tasks.
* `RoomWaiters`: room_waiters is the number of tasks counted in it.
* `Claims`: a claim has an owner, covers buffers that are in the ring,
  and its snapshot is what those buffers hold.
* `NoBad`: no check inside a step failed. `staged-lost`: what a splice
  read didn't fit into the pipe; `claim-mismatch`, `claim-gone`: the
  owner of a claim took out units it didn't copy; `batch-left`: a
  buffer of a batch other than the last kept data; `eof-with-data`: a
  read() returned EOF with data in the pipe; `write-count`: what a
  write() or vmsplice() added isn't the first units of what it was
  given, as many as it returned; `write-split`: a write() that never
  stopped for room or vmsplice() didn't go in as one piece.
* Deadlock: the safety configurations end in a stuttering state once
  every task is done. Every other state without a successor is a task
  that waits for good, which in these closed layouts means a lost
  wakeup.
* `NoLostWakeup` (under `LiveSpec`): whoever sleeps, in the kernel or
  in epoll_wait(), poll() or for SIGIO, while what it sleeps for is
  there, is woken up or what it sleeps for goes away. Page faults,
  splice I/O and starting a call may take forever (`Unfair`), so this
  is "nobody sleeps on room or on data that is there for as long as
  someone else's page fault or I/O takes".
* `Done_<task>` (under `LiveSpec`): the task gets through.

`LiveSpec` doesn't use `WF_vars()`: TLC evaluates `ENABLED` of the
action in every state for that, and it doesn't cache operator
arguments while it does, which makes the locked steps cost
exponentially more. `CanStep(t)` and `CanEnv(t, k)` say when the steps
are enabled, `tog[t]` flips with every step of t, and `Fairness` is
weak fairness written with them. The `*_enabled` configurations check
`CanStep()` and `CanEnv()` against `ENABLED`.

## Configurations

Generated by `gen-cfgs.py`, which writes the `MC_<layout>.tla` modules
too. The first line of every configuration says what to expect.

### Layouts

| Layout | Tasks | Slots | Torn | Liveness |
|---|---|---|---|---|
| `big` | write() of 4 units (two pages) that may fault next to a write() of 1 unit, both wait for their data to be read; read() of 1 unit until EOF that may fault; 2 slots, so the write doesn't fit while the other one is in | 2 | yes |  |
| `drain` | splice() of 2 units out of the pipe, ->write_iter() takes some of it or fails; read() of 2 units until EOF; write() of 3 units that waits for its data to be read | 2 |  |  |
| `edge` | O_NONBLOCK write() of 2 units that waits with EPOLLET after -EAGAIN or a short count; two splice()s of 1 unit into the pipe from a socket with 1 unit, the second gets EOF; read() of 1 unit until EOF | 2 |  |  |
| `efault` | as rw, but the memory may not be there at all: copies without the lock can fail with -EFAULT | 2 |  |  |
| `eof` | as two, but the writer closes right after its write() | 2 |  |  |
| `fill` | splice() of 2 units into the pipe from a file with 2 units; two write()s of 1 unit that wait for their data to be read; read() of 2 units until EOF | 2 | yes |  |
| `fshort` | splice() with SPLICE_F_NONBLOCK of 3 units from a file with 3 units that waits with EPOLLET after -EAGAIN or a short count; splice() of 1 unit from a file at its end, which reserves 2 slots; read() of 1 unit until EOF; 3 slots | 3 |  |  |
| `kill` | a write() of 3 units that may fault, a splice() into the pipe from a socket with 1 unit and a read() of 2 units until EOF, each of them may be killed | 2 | yes |  |
| `killd` | a splice() of 2 units out of the pipe, a F_SETPIPE_SZ to 1 slot and a write() of 2 units, each of them may be killed | 2 | yes |  |
| `killw` | a write() of 3 units that may fault and a read() of 2 units until EOF, both may be killed; for the check of CanStep() and CanEnv() | 1 | yes |  |
| `lclaim` | liveness: splice() of 2 units out of the pipe, read() of 1 unit until EOF, write() of 2 units | 2 |  | yes |
| `ledge` | liveness: as edge | 2 |  | yes |
| `lfill` | liveness: splice() of 2 units into the pipe from a socket with 2 units, write() of 1 unit that may fault, read() of 1 unit until EOF | 2 | yes | yes |
| `lmix` | liveness: as mix | 2 | yes | yes |
| `lpass` | liveness: a write() of a page fills the pipe, two more write()s of a page that may fault sleep for room, read() of a page until EOF; 1 slot | 1 | yes | yes |
| `lrd` | liveness: two read()s of 1 unit until EOF that may fault, a write() of 2 units | 2 |  | yes |
| `lresize` | liveness: as resizenb | 2 |  | yes |
| `lrw` | liveness: write() of 3 units that may fault, write() of 1 unit, read() of 2 units until EOF that may fault | 2 | yes | yes |
| `lshort` | liveness: as short | 3 |  | yes |
| `ltee` | liveness: as tee | 2 | yes | yes |
| `lvms` | liveness: vmsplice() of 4 units whose pages take their time, write() of 1 unit, read() of 1 unit until EOF | 2 | yes | yes |
| `mix` | everything at once: a splice() of 1 unit into the pipe from a socket with 1 unit, a splice() of 2 units out of the pipe, a write() of 2 units that may fault and waits for its data to be read, a read() of 1 unit until EOF that may fault | 2 | yes |  |
| `poll` | as edge, the writer waits in poll() after -EAGAIN or a short count | 2 |  |  |
| `pollfirst` | as edge, the writer calls poll() before every write() | 2 |  |  |
| `resize` | F_SETPIPE_SZ to 1 slot that waits for reservations and claims; splice() into the pipe from a socket with 1 unit; read() of 1 unit until EOF | 2 |  |  |
| `resizec` | F_SETPIPE_SZ to 1 slot that waits for reservations and claims; write() of 4 units (two pages); splice() of 2 units out of the pipe until EOF | 2 |  |  |
| `resizenb` | F_SETPIPE_SZ to 1 slot with O_NONBLOCK that waits with EPOLLET after -EBUSY; splice() into the pipe from a socket with 1 unit; read() of 1 unit until EOF | 2 |  |  |
| `room` | a write() of 5 units (three buffers) that blocks; a read() of 4 units until EOF; a splice() of 1 unit from a socket with 1 unit; the two loads of pipe_writable() are separate steps | 2 | yes |  |
| `rw` | write() of 3 units and two of 1 unit, both may fault with the pipe locked and wait until what they wrote is read before they close; read() of 2 units until EOF, may fault; 2 slots | 2 |  |  |
| `short` | O_NONBLOCK vmsplice() of 4 units (two pages) that waits with EPOLLET after -EAGAIN or a short count; splice() of 1 unit into the pipe from a file with nothing left; read() of 1 unit until EOF; 3 slots | 3 |  |  |
| `sigio` | as edge, the write end has O_ASYNC and the writer waits for SIGIO | 2 |  |  |
| `sock` | splice() of 2 units into the pipe from a socket with 2 units, which gets all the room; a write() of 1 unit that may fault and waits for its data to be read; read() of 1 unit until EOF | 2 | yes |  |
| `starve` | a splice() from a socket that always has data, in a loop; a read() of 1 unit in a loop; one write() of 1 unit that blocks; 2 slots; every step is fair | 2 |  | yes |
| `starve3` | as starve with 3 slots | 3 |  | yes |
| `starvea` | as starver, the write faults with the pipe locked and copies aside | 2 |  | yes |
| `starver` | as starve, the reader reads 2 units at a time | 2 |  | yes |
| `starvet` | as starver with a tee() of 1 unit instead of the write() | 2 |  | yes |
| `starvev` | as starver with a vmsplice() of 1 unit instead of the write() | 2 |  | yes |
| `tee` | tee() with SPLICE_F_NONBLOCK of 2 units into the pipe that waits with EPOLLET after -EAGAIN or a short count; splice() into the pipe from a socket with 1 unit; read() of 1 unit until EOF | 2 | yes |  |
| `two` | two readers: one read() of 1 unit that may fault and then closes, one of 2 units until EOF; a write() of 3 units that waits for its data to be read | 2 |  |  |
| `vms` | O_NONBLOCK vmsplice() of 4 units (two pages) that waits with EPOLLET after -EAGAIN or a short count; write() of 1 unit; read() of 1 unit until EOF | 2 | yes |  |
| `vmsf` | vmsplice() of 3 units whose pages may not be there; two write()s of 1 unit that wait for their data to be read; read() of 2 units until EOF | 2 | yes |  |

### Results (jens, 2026-12-10)

TLC 2.19, 3 workers and an 8g heap per configuration, 16 at a time on 48
cores of jens. `states` are distinct states. Every configuration came out
as its first line says.

| Configuration | Expected | Result | States | Time |
|---|---|---|---|---|
| `big_fixed` | pass | pass | 46279 | 06s |
| `big_no_pay` | deadlock | deadlock | 27074 | 04s |
| `big_no_was_empty` | deadlock | deadlock | 7792 | 03s |
| `big_witness_sleepsforroom` | violation | violation | 537 | 01s |
| `drain_fixed` | pass | pass | 2636 | 02s |
| `drain_no_claim` | violation | violation | 375 | 01s |
| `drain_witness_drainio` | violation | violation | 108 | 01s |
| `edge_enabled` | pass | pass | 10574 | 01min29s |
| `edge_fixed` | pass | pass | 10574 | 02s |
| `edge_no_nospace` | deadlock | deadlock | 6942 | 02s |
| `edge_no_recheck` | deadlock | deadlock | 8340 | 02s |
| `edge_witness_edgewait` | violation | violation | 138 | 01s |
| `edge_witness_nospace` | violation | violation | 48 | 01s |
| `efault_fixed` | pass | pass | 173630 | 14s |
| `eof_fixed` | pass | pass | 2790 | 02s |
| `eof_no_claim_eof` | violation | violation | 718 | 01s |
| `fill_fixed` | pass | pass | 10384 | 03s |
| `fill_no_reserve` | violation | violation | 198 | 01s |
| `fill_witness_counted` | violation | violation | 60 | 01s |
| `fill_witness_staged` | violation | violation | 32 | 01s |
| `fshort_fixed` | pass | pass | 6469 | 02s |
| `fshort_no_short_mark` | deadlock | deadlock | 2530 | 02s |
| `kill_fixed` | pass | pass | 515654 | 33s |
| `kill_witness_done` | violation | violation | 3365 | 02s |
| `killd_enabled` | pass | pass | 21509 | 01min14s |
| `killd_fixed` | pass | pass | 21509 | 03s |
| `killw_enabled` | pass | pass | 3875 | 21s |
| `lclaim_fixed` | pass | pass | 9612 | 05s |
| `lclaim_no_claim_mark` | violation | violation | 8958 | 05s |
| `ledge_fixed` | pass | pass | 6227 | 04s |
| `ledge_no_nospace` | violation | violation | 5317 | 03s |
| `lfill_fixed` | pass | pass | 23203 | 08s |
| `lmix_fixed` | pass | pass | 1280298 | 09min48s |
| `lpass_fixed` | pass | pass | 486974 | 04min05s |
| `lpass_no_pass_on` | violation | violation | 379462 | 01min33s |
| `lrd_fixed` | pass | pass | 15105 | 06s |
| `lrd_no_pass_on` | violation | violation | 11840 | 05s |
| `lresize_fixed` | pass | pass | 1402 | 02s |
| `lrw_fixed` | pass | pass | 27356 | 08s |
| `lrw_no_pay` | violation | violation | 10933 | 04s |
| `lshort_fixed` | pass | pass | 8242 | 03s |
| `ltee_fixed` | pass | pass | 15490 | 05s |
| `lvms_fixed` | pass | pass | 16996 | 06s |
| `mix_fixed` | pass | pass | 335393 | 27s |
| `poll_fixed` | pass | pass | 13479 | 02s |
| `poll_no_nospace` | deadlock | deadlock | 7622 | 02s |
| `pollfirst_fixed` | pass | pass | 15112 | 02s |
| `pollfirst_no_recheck` | deadlock | deadlock | 10400 | 02s |
| `resize_fixed` | pass | pass | 859 | 01s |
| `resize_no_unreserve_wake` | deadlock | deadlock | 859 | 01s |
| `resize_witness_shrinkwaits` | violation | violation | 102 | 01s |
| `resizec_enabled` | pass | pass | 6480 | 02min11s |
| `resizec_fixed` | pass | pass | 6480 | 01s |
| `resizec_no_claim_mark` | deadlock | deadlock | 6259 | 01s |
| `resizec_witness_shrinkwaits` | violation | violation | 230 | 01s |
| `resizenb_fixed` | pass | pass | 907 | 01s |
| `resizenb_no_nospace` | deadlock | deadlock | 859 | 01s |
| `resizenb_no_resize_rsv` | violation | violation | 52 | 01s |
| `room_fixed` | pass | pass | 7974 | 02s |
| `room_no_room_check` | deadlock | deadlock | 7987 | 02s |
| `rw_fixed` | pass | pass | 169975 | 12s |
| `rw_no_was_empty` | deadlock | deadlock | 24713 | 03s |
| `rw_witness_aside` | violation | violation | 39 | 01s |
| `rw_witness_batch` | violation | violation | 188 | 01s |
| `rw_witness_done` | violation | violation | 149607 | 11s |
| `rw_witness_mergedintoclaim` | violation | violation | 818 | 01s |
| `rw_witness_sleepsfordata` | violation | violation | 25 | 01s |
| `short_enabled` | pass | pass | 4905 | 43s |
| `short_fixed` | pass | pass | 4905 | 02s |
| `short_no_short_mark` | deadlock | deadlock | 4142 | 01s |
| `sigio_fixed` | pass | pass | 8830 | 02s |
| `sigio_no_nospace` | deadlock | deadlock | 8356 | 02s |
| `sock_fixed` | pass | pass | 13280 | 03s |
| `sock_no_reserve` | violation | violation | 313 | 01s |
| `starve3_fixed` | violation | violation | 255650 | 23s |
| `starve_fixed` | violation | violation | 135942 | 14s |
| `starvea_fixed` | violation | violation | 210226 | 20s |
| `starver_fixed` | violation | violation | 101070 | 10s |
| `starver_witness_slotleft` | violation | violation | 2186 | 01s |
| `starvet_fixed` | violation | violation | 177836 | 16s |
| `starvev_fixed` | violation | violation | 30680 | 04s |
| `tee_enabled` | pass | pass | 7350 | 43s |
| `tee_fixed` | pass | pass | 7350 | 02s |
| `two_enabled` | pass | pass | 2482 | 01min52s |
| `two_fixed` | pass | pass | 2482 | 01s |
| `two_no_claim` | violation | violation | 540 | 01s |
| `two_no_claim_mark` | deadlock | deadlock | 2340 | 01s |
| `two_witness_claimturnsaway` | violation | violation | 153 | 01s |
| `vms_fixed` | pass | pass | 8333 | 02s |
| `vms_no_vms_wake` | deadlock | deadlock | 5696 | 02s |
| `vmsf_fixed` | pass | pass | 90661 | 04s |

## Running

    ./check.sh rw_fixed 4          # one configuration, 4 workers
    ./show-trace.py logs/edge_no_recheck.log
    MAXJOBS=12 ./run-parallel.sh 3 6g   # all of them, then logs/summary.txt

`check.sh` takes `TLC_HEAP` (default 4g), `TLC_METADIR` (default
/tmp/$USER-tlc-pipe-unlocked-io) and `TLC_CHECKPOINT`. Most
configurations take seconds. The liveness configurations `lmix_fixed`
(1.3 million states, ten minutes) and `lpass_fixed` (four minutes) take
longest, and the `*_enabled` ones take a minute or two for a few
thousand states. `collect-traces.sh` writes `RESULTS.txt` and the
counterexamples in [`traces/`](traces/) from `logs/`.
