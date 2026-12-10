# TLA+ model of the pipe without the lock across blocking I/O

Tree: work.pipe.mutex.legible at 0d5958ff9f4f (code tip 94f149e4e501) on
vfs/master 55b53566aca7. Line numbers below are of that tree. The model
was first written for work.pipe.mutex at 1410865e2680; "Since
1410865e2680" below says what changed with the rework of the series.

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
out of it. `PipeFifo.tla` extends it with a pipe lock that is taken in
the order the tasks get to it.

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

## Since 1410865e2680

- A write() whose copy faults no longer copies aside. It takes back
  what it added in this lock hold (anon_pipe_write_undo()), reserves
  the room for the rest with no slot left for those who wait
  (__pipe_reserve()), copies into pages of its own without the lock and
  adds them in one go after an uninterruptible relock
  (anon_pipe_write_fault()). The merge units go into the last buffer
  if it still takes them, or into a buffer of their own only if a slot
  is left over for the pages after them; otherwise nothing of it goes
  in and the write goes on in its loop (`W_FCopy`, `W_FLock`,
  `FIX_WRITE_RESERVE`, `FIX_MERGE_ROOM`). It isn't counted in
  room_waiters anymore: `FIX_COUNT_ASIDE` is gone.
- vmsplice() no longer looks without the lock and gives back what
  didn't fit. It waits for space and reserves its pages with the pipe
  locked (pipe_reserve(), a slot left per task that waits), gets them
  without the lock and links all of them after an uninterruptible
  relock; a short count is the caller's to retry. `FIX_RESERVE` covers
  it, `FIX_COUNT_VMS` and `FIX_VMS_WAKE` are gone: the end of its
  reservation tells about room like any other (`vms_no_room_check` is
  the old `vms_no_vms_wake`).
- The end of a claim (pipe_unclaim()) and the end of a reservation
  (pipe_end_reserve()) wake up with the pipe locked.
- opipe_prep() reads head and tail in one go (pipe_is_full_lockless(),
  `FIX_SNAPSHOT`).
- room_waiters is an atomic_t, changed with the pipe locked.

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
  ->max_usage, 943-950) are steps of their own and may come in either
  order, as nothing orders them; the waiter is on the queue before the
  first. Otherwise a lockless check reads the pipe in one step, which
  is what the code does for head and tail: one READ_ONCE() of
  ->head_tail. Without `FIX_SNAPSHOT` opipe_prep()'s look may come out
  either way, which covers head and tail read separately as the code
  did before pipe_is_full_lockless().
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
  any page (`"efault"`). A write that faults copies its merge units
  into a page of its own and then whole pages; a page that can't be
  had in full isn't written.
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
what tee() into the pipe covers, ipipe_prep() (tee()'s input always
has data), vmsplice() to memory and splice_to_socket() (the claim works
as in iter_file_splice_write()), /dev/fuse's splice_write (it takes the
buffers out of the pipe with the pipe locked and waits for a claim with
pipe_wait_unclaimed(), as F_SETPIPE_SZ does), virtio_console's
splice_write, watch queues, packet mode (O_DIRECT), io_uring, -ENOMEM,
the user and memcg limits, pipe_buf_confirm() failures and zero-length
buffers.

## Actions

`p:` is fs/pipe.c, `s:` fs/splice.c, `h:` include/linux/pipe_fs_i.h.

| Action | Kernel |
|---|---|
| `W_Begin`, `W_Lock` | anon_pipe_write() p:1148: anon_pipe_prefill_and_lock() p:1178 (killable), the readers p:1193, was_empty p:1208, the merge p:1209-1242 and the loop p:1244-1334 up to the next unlock, as `WStart`/`WLoop`. A copy with page faults disabled that comes up short (`fk`) takes back what this lock hold added with anon_pipe_write_undo() p:970, p:1265, and goes to anon_pipe_write_fault() p:1025 (`WFault`): __pipe_reserve() p:1053, the wakeups owed p:1063-1074, the unlock p:1065 |
| `W_Wait`, `W_Wait2` | the wait for room p:1286-1315: room_waiters + 1 with the pipe locked p:1310, the readers told after the unlock, wait_event_interruptible_exclusive(wr_wait, pipe_writable()) whose result is ignored |
| `W_Relock` | wake_next_writer = true p:1316, __pipe_lock_killable() p:1317, room_waiters - 1, was_empty and the readers looked at again p:1324-1333, then the loop |
| `W_FCopy` | the copies of anon_pipe_write_fault() without the lock p:1076-1108: the merge units into a page of their own, then the pages |
| `W_FLock` | pipe_lock() p:1111, pipe_unreserve() p:1112, was_empty p:1113, anon_pipe_write_merge() p:993 or "No room for the merge bytes after all" p:1115-1121, the pages p:1126-1134, pipe_end_reserve() p:1136; back in anon_pipe_write() the loop goes on (`WFRelock`) |
| `W_Ret` | out: p:1335-1339 and out_unlocked: p:1341-1358 are in `WOut` and `Post`; here the result is checked and the caller retries, waits or goes on |
| `R_Begin`, `R_Lock` | anon_pipe_read() p:748: __pipe_lock_killable() p:760, the loop p:772-913 as `RLoop`: pipe_claimed() p:818, the copy with page faults disabled p:845, pipe_read_made_room() p:669, EOF p:888, -EAGAIN p:894 |
| `R_Wait`, `R_Intr`, `R_Relock` | wait_event_interruptible_exclusive(rd_wait, pipe_readable()) p:906, -ERESTARTSYS p:907, wake_next_reader p:909, __pipe_lock_killable() p:910 |
| `R_FCopy`, `R_FRelock` | the fault path: pipe_tail_bytes() p:855, pipe_copy_tail_fault() p:579 (the batch, the claim p:608, the unlock and the wakeup it owes p:609, the copy p:610-614, pipe_lock() p:615), anon_pipe_read_fault() p:679 takes out what was copied and ends the claim, pipe_unclaim() p:705, which wakes up those it turned away with the pipe locked |
| `D_Begin`, `D_Lock` | iter_file_splice_write() s:592: pipe_lock_killable() s:612, splice_from_pipe_next() s:626/443 as `DNext`/`DHas`, the vector s:640-665, pipe_claim() s:672 and the unlock |
| `D_Wait`, `D_WRelock` | pipe_wait_readable() s:471, p:1922: the writers told first s:466-469, wait_event_interruptible(rd_wait, pipe_readable()), pipe_lock() |
| `D_IO`, `D_Relock` | ->write_iter() s:678, pipe_lock() s:679, what was written taken out s:698-714, pipe_unclaim() s:683/715, splice_from_pipe_end() s:719 |
| `F_Begin`, `F_Lock` | splice_file_to_pipe() s:1392: pipe_lock_killable() s:1405, wait_for_space() s:1408/1275 as `FSpace`, pipe_reserve() s:1413, p:329 |
| `F_Wait`, `F_Wait2`, `F_WRelock` | pipe_wait_writable() p:1929: room_waiters + 1, wait_event_interruptible(wr_wait, pipe_writable()), pipe_lock(), room_waiters - 1 |
| `F_Read` | do_splice_read() into the private pipe s:1419, its ring sized to the reservation s:1417 |
| `F_Link` | pipe_lock() s:1426, pipe_unreserve() s:1427, p:340, splice_private_to_pipe() s:1428, the short count s:1430-1431, pipe_end_reserve() s:1432, p:398 with pipe_check_space() p:379 and its wakeup with the pipe locked; wakeup_pipe_readers() s:1441 after the unlock |
| `V_Begin`, `V_Lock`, `V_Wait`, `V_Wait2`, `V_WRelock` | vmsplice_to_pipe() s:1805: pipe_lock_killable() s:1822, wait_for_space() s:1825 with pipe_wait_writable() and the count, pipe_reserve() s:1830 (`VReserve`) |
| `V_Get`, `V_Link` | vmsplice_get_pages() s:1836 without the lock, up to the reserved pages; pipe_lock() s:1841, pipe_unreserve() s:1842, vmsplice_link_pages() s:1843/1629, the short count s:1845-1846, pipe_end_reserve() s:1847, wakeup_pipe_readers() s:1853 after the unlock |
| `T_Begin`, `T_Prep`, `T_PLock`, `T_Wait`, `T_Wait2`, `T_WRelock`, `T_Lock` | link_pipe() s:2142: opipe_prep() s:2157/1979 with its look without the lock s:1989 and the count, pipe_double_lock_killable() s:2166, the count dropped s:2167-2168, the loop s:2175-2240 with the marks s:2198 |
| `Z_Lock`, `Z_WCl`, `Z_WRs` | pipe_fcntl() p:2345 F_SETPIPE_SZ: pipe_shrink_wait() p:2314 with pipe_wait_unclaimed() p:490 and pipe_wait_unreserved() p:2133, pipe_set_size() p:2243, pipe_resize_ring() p:2171 |
| `E_Wait`, `E_Mark` | epoll_wait() with EPOLLET: ep_send_events() runs pipe_poll() p:1438 for the item: the first look, then pipe_poll_room() p:1422: the marks and the race breaker p:1430-1434 |
| `E_Poll`, `E_PMark`, `E_PSleep`, `E_PDone` | poll(): poll_wait() p:1463/1465, pipe_poll(), asleep until a wakeup hits the entry, pipe_poll() again |
| `E_Sig` | SIGIO arrives, the handler retries |
| `Post` | the wakeups after an unlock: `"rd1"`/`"wr1"` wake_up_interruptible{,_sync}_poll(), `"rdA"`/`"wrA"` wake_up_all(), `"sigr"`/`"sigw"` kill_fasync() |
| `Fin`, `Die` | close: pipe_fasync() off, eventpoll_release(), pipe_release() p:1545 without the pipe lock: the counts under i_lock, both queues woken and SIGIO for the last reader or writer p:1560-1565 |
| `Kill` | a fatal signal; it wakes the task out of an interruptible sleep |

The lockless marks: pipe_claimed() p:441 in `ClaimedMark`, pipe_unclaim()
p:466 in `EndClaim` and `"uncl"` (its wakeup, done with the pipe locked),
pipe_set_nospace() p:367 in `SetNospace`, pipe_check_space() p:379 in
`CheckSpace`, pipe_read_made_room() p:414 in `MadeRoom`.

## Switches

Each `FIX_*` is a protection the series has. TRUE is the code at
0d5958ff9f4f.

| Switch | Off means |
|---|---|
| `FIX_RESERVE` | splice_file_to_pipe() reads and vmsplice() gets its pages without reserving room first; what doesn't fit afterwards is dropped (the WARN in splice_private_to_pipe()) or hits the WARN in vmsplice_link_pages() |
| `FIX_WRITE_RESERVE` | a write that faults copies for the room it saw without reserving it |
| `FIX_MERGE_ROOM` | the merge units of a write that faulted take a buffer of their own whenever the pipe isn't full, not only if a slot is left over for its pages |
| `FIX_RESIZE_RSV` | pipe_resize_ring() doesn't count the reserved slots: `nr_slots < n` and `max_usage = nr_slots` |
| `FIX_CLAIM` | consumers don't claim the buffers they copy or write out without the lock |
| `FIX_CLAIM_EOF` | read() reports EOF when the writers are gone although the tail is claimed |
| `FIX_CLAIM_MARK` | pipe_claimed() leaves no mark and the end of a claim wakes nobody |
| `FIX_NOSPACE` | nobody leaves room_nospace/room_async: not a refusal, not poll(), not a resize with O_NONBLOCK |
| `FIX_POLL_RECHECK` | pipe_poll_room() decides on its first look and doesn't look again after the marks |
| `FIX_SHORT_MARK` | a short count for lack of room (splice into the pipe, vmsplice(), tee()) leaves no mark |
| `FIX_SLOT` | pipe_reserve() takes all the room even when someone waits for it |
| `FIX_COUNT_TEE` | tee() isn't counted between opipe_prep() and the two locks |
| `FIX_PAY` | a reader that faults doesn't tell the writers about the room it made before it drops the lock, and a write that faults doesn't tell the readers about what an earlier fault of the same lock hold added, nor pass on its wakeup |
| `FIX_PASS_ON` | an exclusive wakeup that isn't used isn't passed on: wake_next_writer, wake_next_reader |
| `FIX_WAS_EMPTY` | after the relock of a write that faulted the write takes the pipe for not empty, as an earlier version did |
| `FIX_ROOM_CHECK` | the end of a reservation tells only if slots were left over (nr < reserved), not if the pipe has room |
| `FIX_UNRESERVE_WAKE` | pipe_unreserve() doesn't wake a resize that waits for the reservation |
| `FIX_SNAPSHOT` | opipe_prep()'s look without the lock may come out either way, as head and tail read separately can |

`WRITABLE_MAX_FIRST` is not a protection the series has but a proposal,
FALSE is the code: with it pipe_writable() loads ->max_usage first and
->head_tail after it, as `smp_rmb()` between the two would make it on
every CPU (F8 in [`../README.md`](../README.md)).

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
  stopped for room and got all the slots it needed, or a vmsplice(),
  didn't go in as one piece; `link-warn`: vmsplice_link_pages() found
  the pipe full.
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

For the comparison with the spinlock design of
[`../../spinlock/`](../../spinlock/README.md), which adds them:

* `EveryCopyUnlocked` (an action property): no locked step takes units
  out of a write's iov, and units reach a reader only in the steps that
  take out what it claimed and copied without the lock. The series
  breaks it by design: it copies with page faults disabled and the lock
  held first (`rw_copylocked`).
* `NoEagainWithData` (an action property): an O_NONBLOCK read() gets
  -EAGAIN only from an empty pipe. The series breaks it while another
  read's copy faults (`nbrd_data`).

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
| `lpay` | liveness: a write() of two pages fills the pipe, a write() of a page sleeps for room, a read() of two pages until EOF that may fault | 2 | yes | yes |
| `lpass` | liveness: a write() of a page fills the pipe, two more write()s of a page that may fault sleep for room, read() of a page until EOF; 1 slot | 1 | yes | yes |
| `lpass2` | liveness: a write() of two pages fills the pipe, two more write()s of a page that may fault sleep for room, read() of two pages until EOF | 2 |  | yes |
| `ltorn` | liveness: as lpass2 with the two loads of pipe_writable() as steps of their own | 2 | yes | yes |
| `lspl` | liveness: a write() of two pages, two splice()s of 1 unit into the pipe from a file with 2 units, read() of two pages until EOF | 2 | yes | yes |
| `lvmsr` | liveness: a write() of two pages, two vmsplice()s of a page, read() of two pages until EOF | 2 | yes | yes |
| `nbrd` | write() of two pages; read() of a page until EOF whose copy may need a page fault; O_NONBLOCK read() of a page until EOF that waits with EPOLLET after -EAGAIN | 2 |  |  |
| `lnbrd` | liveness: as nbrd | 2 |  | yes |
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
| `starvea` | as starver, the write faults with the pipe locked and copies into pages of its own | 2 |  | yes |
| `starver` | as starve, the reader reads 2 units at a time | 2 |  | yes |
| `starvet` | as starver with a tee() of 1 unit instead of the write() | 2 |  | yes |
| `starvev` | as starver with a vmsplice() of 1 unit instead of the write() | 2 |  | yes |
| `tee` | tee() with SPLICE_F_NONBLOCK of 2 units into the pipe that waits with EPOLLET after -EAGAIN or a short count; splice() into the pipe from a socket with 1 unit; read() of 1 unit until EOF | 2 | yes |  |
| `two` | two readers: one read() of 1 unit that may fault and then closes, one of 2 units until EOF; a write() of 3 units that waits for its data to be read | 2 |  |  |
| `vms` | O_NONBLOCK vmsplice() of 4 units (two pages) that waits with EPOLLET after -EAGAIN or a short count; write() of 1 unit; read() of 1 unit until EOF | 2 | yes |  |
| `vmsf` | vmsplice() of 3 units whose pages may not be there; two write()s of 1 unit that wait for their data to be read; read() of 2 units until EOF | 2 | yes |  |

### Results (jens, 2026-12-10)

TLC 2.19, 2 workers and an 8g heap per configuration, 16 at a time pinned
to the CPUs 224-239,480-495 of jens; `rw_copylocked`, `nbrd_*` and
`lnbrd_fixed` in a later round with the same settings (the properties they
check are definitions that don't change the other state spaces). `states`
are distinct states. Every configuration came out as its first line says. TLC threw an exception
while it printed the lasso of `starvetfifo_nofifo`, after it had reported
the violation; `starvet_fixed` and `starvetfifo_fixed` show the same
scenario with a trace.

| Configuration | Expected | Result | States | Time |
|---|---|---|---|---|
| `big_fixed` | pass | pass | 66956 | 13s |
| `big_no_pay` | deadlock | deadlock | 31481 | 08s |
| `big_no_was_empty` | deadlock | deadlock | 9806 | 05s |
| `big_witness_sleepsforroom` | violation | violation | 454 | 02s |
| `drain_fixed` | pass | pass | 2636 | 03s |
| `drain_no_claim` | violation | violation | 317 | 02s |
| `drain_witness_drainio` | violation | violation | 86 | 01s |
| `edge_enabled` | pass | pass | 10519 | 02min24s |
| `edge_fixed` | pass | pass | 10519 | 04s |
| `edge_no_nospace` | deadlock | deadlock | 6705 | 04s |
| `edge_no_recheck` | deadlock | deadlock | 8165 | 04s |
| `edge_witness_edgewait` | violation | violation | 121 | 02s |
| `edge_witness_nospace` | violation | violation | 46 | 02s |
| `efault_fixed` | pass | pass | 456547 | 51s |
| `eof_fixed` | pass | pass | 2661 | 03s |
| `eof_no_claim_eof` | violation | violation | 646 | 02s |
| `fill_fixed` | pass | pass | 10384 | 04s |
| `fill_no_reserve` | violation | violation | 159 | 02s |
| `fill_witness_counted` | violation | violation | 48 | 01s |
| `fill_witness_staged` | violation | violation | 27 | 01s |
| `fshort_fixed` | pass | pass | 6144 | 03s |
| `fshort_no_short_mark` | deadlock | deadlock | 2397 | 03s |
| `kill_fixed` | pass | pass | 371400 | 41s |
| `kill_witness_done` | violation | violation | 2714 | 02s |
| `killd_enabled` | pass | pass | 21509 | 02min24s |
| `killd_fixed` | pass | pass | 21509 | 05s |
| `killw_enabled` | pass | pass | 3689 | 17s |
| `lclaim_fixed` | pass | pass | 9612 | 06s |
| `lclaim_no_claim_mark` | violation | violation | 7048 | 05s |
| `ledge_fixed` | pass | pass | 6288 | 05s |
| `ledge_no_nospace` | violation | violation | 5317 | 04s |
| `lfill_fixed` | pass | pass | 23814 | 11s |
| `lmix_fixed` | pass | pass | 1121952 | 07min51s |
| `lnbrd_fixed` | pass | pass | 7927 | 03s |
| `lpass2_fixed` | pass | pass | 2543461 | 19min41s |
| `lpass2_no_pass_on` | violation | violation | 252524 | 01min24s |
| `lpass_fixed` | pass | pass | 652822 | 05min11s |
| `lpass_witness_waitsbehindfault` | violation | violation | 1705 | 02s |
| `lpay_fixed` | pass | pass | 13574 | 07s |
| `lpay_no_pay` | violation | violation | 7017 | 04s |
| `lrd_fixed` | pass | pass | 13389 | 07s |
| `lrd_no_pass_on` | violation | violation | 9807 | 05s |
| `lresize_fixed` | pass | pass | 1422 | 02s |
| `lrw_fixed` | pass | pass | 27169 | 11s |
| `lshort_fixed` | pass | pass | 7043 | 04s |
| `lspl_fixed` | violation | violation | 9741 | 04s |
| `lspl_maxfirst` | pass | pass | 25961 | 09s |
| `ltee_fixed` | pass | pass | 16215 | 07s |
| `ltee_no_snapshot` | pass | pass | 39402 | 12s |
| `ltorn_fixed` | violation | violation | 1634943 | 08min18s |
| `ltorn_maxfirst` | pass | pass | 1149852 | 08min04s |
| `lvms_fixed` | pass | pass | 17895 | 03s |
| `lvmsr_fixed` | violation | violation | 30399 | 04s |
| `mix_fixed` | pass | pass | 296845 | 37s |
| `nbrd_data` | violation | violation | 115 | 01s |
| `nbrd_fixed` | pass | pass | 3490 | 02s |
| `poll_fixed` | pass | pass | 12510 | 02s |
| `poll_no_nospace` | deadlock | deadlock | 7446 | 02s |
| `pollfirst_fixed` | pass | pass | 13890 | 02s |
| `pollfirst_no_recheck` | deadlock | deadlock | 9566 | 02s |
| `resize_fixed` | pass | pass | 859 | 01s |
| `resize_no_unreserve_wake` | deadlock | deadlock | 859 | 01s |
| `resize_witness_shrinkwaits` | violation | violation | 72 | 01s |
| `resizec_enabled` | pass | pass | 6480 | 03min59s |
| `resizec_fixed` | pass | pass | 6480 | 02s |
| `resizec_no_claim_mark` | deadlock | deadlock | 6049 | 02s |
| `resizec_witness_shrinkwaits` | violation | violation | 164 | 01s |
| `resizenb_fixed` | pass | pass | 920 | 01s |
| `resizenb_no_nospace` | deadlock | deadlock | 859 | 01s |
| `resizenb_no_resize_rsv` | violation | violation | 49 | 01s |
| `room_fixed` | pass | pass | 7559 | 02s |
| `room_maxfirst_no_room_check` | deadlock | deadlock | 5740 | 02s |
| `room_no_room_check` | deadlock | deadlock | 7440 | 02s |
| `rw_copylocked` | violation | violation | 10 | 01s |
| `rw_fixed` | pass | pass | 410565 | 38s |
| `rw_no_merge_room` | violation | violation | 3691 | 02s |
| `rw_no_was_empty` | deadlock | deadlock | 13104 | 03s |
| `rw_no_write_reserve` | violation | violation | 499 | 01s |
| `rw_witness_batch` | violation | violation | 110 | 01s |
| `rw_witness_done` | violation | violation | 269612 | 25s |
| `rw_witness_mergedintoclaim` | violation | violation | 945 | 02s |
| `rw_witness_mergerevert` | violation | violation | 3155 | 02s |
| `rw_witness_sleepsfordata` | violation | violation | 31 | 01s |
| `rw_witness_writefault` | violation | violation | 34 | 01s |
| `short_enabled` | pass | pass | 4186 | 01min09s |
| `short_fixed` | pass | pass | 4186 | 02s |
| `short_no_short_mark` | deadlock | deadlock | 2497 | 02s |
| `sigio_fixed` | pass | pass | 8588 | 02s |
| `sigio_no_nospace` | deadlock | deadlock | 8356 | 02s |
| `sock_fixed` | pass | pass | 13536 | 03s |
| `sock_no_reserve` | violation | violation | 200 | 01s |
| `starve3_fixed` | violation | violation | 245382 | 31s |
| `starve3fifo_fixed` | violation | violation | 266308 | 33s |
| `starve3fifo_nofifo` | violation | violation | 269200 | 39s |
| `starve_fixed` | violation | violation | 133600 | 18s |
| `starvea_fixed` | violation | violation | 188038 | 24s |
| `starveafifo_fixed` | violation | violation | 200362 | 27s |
| `starveafifo_nofifo` | violation | violation | 202470 | 32s |
| `starvefifo_fixed` | violation | violation | 143695 | 20s |
| `starvefifo_nofifo` | violation | violation | 146331 | 23s |
| `starvefifo_safe` | pass | pass | 22197 | 03s |
| `starvefifo_witness_behindsplice` | violation | violation | 18 | 01s |
| `starvefifo_witness_queuedbehind` | violation | violation | 10 | 01s |
| `starver_fixed` | violation | violation | 98484 | 13s |
| `starver_witness_slotleft` | violation | violation | 1573 | 01s |
| `starverfifo_fixed` | violation | violation | 104171 | 14s |
| `starverfifo_nofifo` | violation | violation | 106279 | 16s |
| `starvet_fixed` | violation | violation | 171700 | 23s |
| `starvetfifo_fixed` | violation | violation | 182978 | 23s |
| `starvetfifo_nofifo` | violation | violation (TLC threw while it printed the lasso) | - | - |
| `starvev_fixed` | violation | violation | 45324 | 08s |
| `starvevfifo_fixed` | violation | violation | 49482 | 08s |
| `starvevfifo_nofifo` | violation | violation | 50214 | 09s |
| `tee_enabled` | pass | pass | 7376 | 55s |
| `tee_fixed` | pass | pass | 7376 | 02s |
| `tee_no_snapshot` | pass | pass | 20138 | 03s |
| `two_enabled` | pass | pass | 2364 | 02min31s |
| `two_fixed` | pass | pass | 2364 | 01s |
| `two_no_claim` | violation | violation | 457 | 01s |
| `two_no_claim_mark` | deadlock | deadlock | 2277 | 02s |
| `two_witness_claimturnsaway` | violation | violation | 118 | 01s |
| `vms_fixed` | pass | pass | 10500 | 02s |
| `vms_no_reserve` | violation | violation | 197 | 01s |
| `vms_no_room_check` | deadlock | deadlock | 7201 | 02s |
| `vms_witness_vmsget` | violation | violation | 26 | 01s |
| `vmsf_fixed` | pass | pass | 91192 | 06s |

## Running

    ./gen-cfgs.py                  # MC_<layout>.tla and the .cfg files
    ./check.sh rw_fixed 4          # one configuration, 4 workers
    ./show-trace.py logs/edge_no_recheck.log
    MAXJOBS=12 ./run-parallel.sh 3 6g   # all of them, then logs/summary.txt
    ./rerun-debug.sh starvev_fixed # a lasso TLC failed to print

`check.sh` takes `TLC_HEAP` (default 4g), `TLC_METADIR` (default
/tmp/$USER-tlc-pipe-unlocked-io) and `TLC_CHECKPOINT`. Most
configurations take seconds. The liveness configuration `lmix_fixed`
takes longest, and the `*_enabled` ones take a minute or two for a few
thousand states. `collect-traces.sh` writes `RESULTS.txt` and the
counterexamples in [`traces/`](traces/) from `logs/`.

TLC 2.19 at times throws an `ArrayIndexOutOfBoundsException` while it
prints a liveness counterexample, after "Temporal properties were
violated". `summarize.sh` takes the verdict and marks the configuration
with `*`; `rerun-debug.sh` runs it again with `-debug` and one worker,
which prints the lasso most of the time.

The configurations of the layouts that end in `fifo` run `PipeFifo.tla`,
which extends `Pipe.tla` with a queue at the pipe lock: a task at a step
that takes the lock queues, and with `FIFO = TRUE` only the first one
queued may take its step. `_nofifo` keeps the queue without using it and
has to give what `Pipe` gives.
