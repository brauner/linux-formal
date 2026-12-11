# PipeMain: who gets the room in a pipe in mainline

A TLA+ model of how room in a pipe is handed out in mainline, made for one
question: does a task that sleeps for room get it next to a `splice()` into the
same pipe in a loop. It is the counterpart of finding F5 of
`kernel/pipe/unlocked-io`, at the same level of abstraction, with the same
starvation layouts and the same fairness. It was made against that model as it
was for work.pipe.mutex at 1410865e2680 (legacy now, frozen at
4534f264f9b1, the same tree re-signed); the model has since followed the series
to work.pipe.mutex.legible at 0d5958ff9f4f, with the same starvation layouts.

Mainline here is `55b53566aca7`, the base of the series: `fs/pipe.c`,
`fs/splice.c` and `include/linux/pipe_fs_i.h` there are the same as in
v7.4-rc5 (`git log v7.4-rc5..55b53566aca7` for them, and for
`include/linux/wait.h`, `kernel/sched/wait.c`, `kernel/locking/mutex.c`,
`net/ipv4/tcp.c` and `net/socket.c`, is empty).

## What is modelled

| action | code at 55b53566aca7 |
|---|---|
| `W_Lock`, `WStart`, `WLoop` | `anon_pipe_write()` fs/pipe.c:464-633: `anon_pipe_prefill_and_lock()` :491 (fs/pipe.c:141-175, `mutex_lock()`), the check for readers, `was_empty`, the loop: room :543, `copy_page_from_iter()` :555, the page goes in |
| `W_Fault`, `W_Cont` | the page fault in `copy_page_from_iter()` :555, with the pipe locked |
| `W_Wait` | `mutex_unlock()` :602, the readers' wakeup if the pipe was empty, `wait_event_interruptible_exclusive(pipe->wr_wait, pipe_writable(pipe))` :606 |
| `W_Relock` | `mutex_lock()` :607, `was_empty` :608, `wake_next_writer = true` :609 |
| `WOut` | `if (pipe_is_full(pipe)) wake_next_writer = false` :612, `anon_pipe_trim_and_unlock()` :614 (fs/pipe.c:181-192), the wakeups after the unlock :627-631 |
| `R_Lock`, `RLoop`, `R_Wait`, `R_Relock`, `ROut` | `anon_pipe_read()` fs/pipe.c:301-437: `mutex_lock()` :314, `wake_writer \|= pipe_full(...)` :392, `mutex_unlock()` :411, `wait_event_interruptible_exclusive(pipe->rd_wait, ...)` :420, `mutex_lock()` :424, `anon_pipe_trim_and_unlock()` :429, then `wake_up_interruptible_sync_poll(&pipe->wr_wait, ...)` :431-432 |
| `F_Lock`, `F_Relock`, `FSpace` | `splice_file_to_pipe()` fs/splice.c:1235-1250: `pipe_lock()` :1242, `wait_for_space()` :1243 (fs/splice.c:1214-1229: room :1221, `pipe_wait_writable()` :1227) |
| `F_Wait` | `pipe_wait_writable()` fs/pipe.c:1120-1125: `pipe_unlock()`, `wait_event_interruptible(pipe->wr_wait, pipe_writable(pipe))` :1123, `pipe_lock()` |
| `F_Read` | `do_splice_read()` :1245 with the pipe locked (fs/splice.c:881-908, the room it may fill :893) -> `sock_splice_read()` net/socket.c:1205-1217 -> `tcp_splice_read()` net/ipv4/tcp.c:815-900 -> `__tcp_splice_read()` :792-801 -> `tcp_splice_data_recv()` :779-790 -> `skb_splice_bits()` -> `splice_to_pipe()` fs/splice.c:128-173 (fills while not full, :146); `pipe_unlock()` :1246, `wakeup_pipe_readers()` :1248 (fs/splice.c:109-115) |
| `V_Lock`, `V_Relock`, `VSpace`, `V_Wait` | `vmsplice_to_pipe()` fs/splice.c:1487-1509: `pipe_lock()` :1499, `wait_for_space()` :1500, `iter_to_pipe()` :1502 (fs/splice.c:1398-1441: `iov_iter_get_pages2()` :1413, `add_to_pipe()` :1426, fs/splice.c:176-194), `pipe_unlock()` :1503, `wakeup_pipe_readers()` :1505 |
| `T_Prep`, `T_PLock`, `T_WRelock`, `TPrep`, `T_Wait` | `opipe_prep()` fs/splice.c:1627-1660: the look without the lock :1635, `pipe_lock()`, `pipe_wait_writable()` :1655 |
| `T_Lock`, `TLinkLoop` | `link_pipe()` fs/splice.c:1795-1899: `pipe_double_lock()` :1818 (fs/pipe.c:102-112), the loop, a full pipe with nothing linked: unlock both and `goto retry` :1856-1858, the unlock :1889-1890, `wakeup_pipe_readers()` :1896 |
| `Fin` | `pipe_release()` fs/pipe.c:765-786: `mutex_lock()` :769, the wakeups of both queues with the lock held if one side is gone, `mutex_unlock()` :782 |
| `Wait` | `wait_event_interruptible{,_exclusive}()` include/linux/wait.h:499, :623-630 (the first look :627), `___wait_event()` include/linux/wait.h:303-328: `init_wait_entry()` (kernel/sched/wait.c:275-281, `autoremove_wake_function()`), `prepare_to_wait_event()` :311 (kernel/sched/wait.c:284-317, exclusive at the tail), the look :313, `schedule()` :321, **the look after it, before it queues again, :323** |
| `Wakes` | `__wake_up_common()` kernel/sched/wait.c:97-123 with `nr_exclusive` 1 from `__wake_up_sync_key()` :189-196: every non-exclusive waiter and one exclusive one, each taken off the queue by `autoremove_wake_function()` :396-404 |
| `lk`, `mq`, `LockFree`, `Queue`, `Commit` | the pipe mutex, see below |

## The pipe lock

`lk` holds the owner. Most locked sections are one step; two hold the lock
across steps, as mainline does: a splice across `do_splice_read()`
(`f_read`) and a write across the fault of its copy (`w_fault`, `w_cont`).

- `FIFO = FALSE`: a task at a step that takes the lock may take it when it is
  free. With `LiveSpec` (every step weakly fair) a task can then be kept from the
  lock for ever; `LiveSpecSF` (every step strongly fair) rules that out.
- `FIFO = TRUE`: a task that finds the lock taken queues in `mq`; giving the lock
  up hands it to the first task queued; nobody takes a free lock past the queue.
  That is stricter than `kernel/locking/mutex.c`, where a running newcomer can
  take a free lock or spin for it (mutex.c:649-650, `mutex_optimistic_spin()`
  :474-547) and the first waiter gets it handed over only after it lost once
  (`__mutex_trylock_or_handoff()` :744 sets `MUTEX_FLAG_HANDOFF` :102, the unlock
  hands over :1071-1072, `__mutex_handoff()` :263-281). Waiters queue in order
  (:679-680).

## Left out

- Merging into the last buffer: nothing a splice, vmsplice() or tee() puts in
  takes merges, and the layouts have one write().
- O_NONBLOCK, signals, `-EFAULT`, `-ENOMEM`, packet mode, watch queues, poll,
  epoll and SIGIO, F_SETPIPE_SZ (so `pipe_writable()`'s two loads can't tear:
  `max_usage` never changes).
- A source that has no data: `tcp_splice_read()` then sleeps in `sk_wait_data()`
  (net/ipv4/tcp.c:873) with the pipe locked. The layouts' sources always have
  data.
- vmsplice()'s `iov_iter_get_pages2()` is part of its locked step.
- The other pipe of a tee() always has data and its lock is not contended.
- The first look of `wait_event_interruptible{,_exclusive}()` is part of the
  step that queues and looks, as in Pipe.tla; the look after `schedule()` is a
  step of its own.
- The scheduler: WF_SYNC, preemption, which CPU. The fairness stands for it.

## Fairness and properties

As in Pipe.tla: `CanStep(t)`/`CanEnv(t, k)` say when a step of `t` is enabled
(checked against `ENABLED` by the `*_enabled` and `*_enabledfifo`
configurations) and `tog[t]` flips with every step of `t`. `WFair` is weak
fairness of every step, `SFair` strong fairness of every step. No environment
step is unfair in any layout.

- `Done_<t>`: the task gets through.
- `NoLostWakeup`: nobody sleeps on room or data that is there for longer than
  it takes to be told.
- `TypeOK`, `LockInv` (the lock is held where the code holds it, the queue is
  sane), `NoBad` (a write that returns without an error wrote all of it), and no
  deadlock.
- Witnesses (invariants that have to fail): the sleeper sleeps for room, is
  woken, is woken and the room is gone, saw room and lost it before it got the
  lock, waits for the lock, queues on it; the splice reads with the lock held;
  the write faults with the lock held; the sleeper gets through.
- `NoSleepLocked`, for the comparison with the spinlock design of
  [`../../spinlock/`](../../spinlock/README.md): nobody sits at a step that may
  sleep for ever, a page fault or the read of a splice's source, with the pipe
  lock held. Mainline does, so `starvea_nosleeplocked` and
  `starve_nosleeplocked` fail.

## Layouts

Those of kernel/pipe/unlocked-io, every step fair:

| layout | tasks |
|---|---|
| starve | splice() from a socket that always has data, 2 units a call, in a loop; read() of 1 unit in a loop; one write() of 1 unit that blocks; 2 slots |
| starve3 | as starve with 3 slots |
| starver | as starve, the reader reads 2 units at a time |
| starvea | as starver, the copy of the write() may fault with the pipe locked (mainline's counterpart of the series' write() that faults) |
| starvev | as starver with a vmsplice() of 1 unit instead of the write() |
| starvet | as starver with a tee() of 1 unit instead of the write() |
| starvef | as starver, the splice() reads a file that always has data: it fills the room it gets |
| calmw, calmv, calmt, calmwv | controls: a read() until EOF next to a write() of 3 units, a vmsplice() of 3, a tee() of 3, a write() and a vmsplice() of 2 each |
| pause | control: as starve, but the splice() stops after 2 calls and the reader reads until EOF |

## Running

    ./gen-cfgs.py                                    # MC_<layout>.tla and the .cfg files
    ./check.sh starve_wf 1                           # one configuration
    TLC_METADIR=... MAXJOBS=24 ./run-parallel.sh 1 4g   # all of them
    ./collect-traces.sh "<where>"                    # RESULTS.txt and traces/

`show-trace.py logs/<cfg>.log` prints a counterexample: per step the task that
moved, then the buffers in the pipe out of max_usage, readers/writers, the
lock's owner and queue, who sleeps on rd_wait and wr_wait (exclusive waiters in
angle brackets) and the wakeups a task owes after its unlock. TLC 2.19 at times
throws an `ArrayIndexOutOfBoundsException` while it prints a liveness
counterexample, after "Temporal properties were violated". `summarize.sh` takes
the verdict and marks the configuration with `*`; `./rerun-debug.sh <cfg>...`
runs it again with `-debug` and one worker, which prints it.

## Results

`RESULTS.txt`: all 97 configurations as expected. Every starvation layout
violates `Done_<sleeper>` with every lock and fairness (`*_wf`, `*_sf`,
`*_fifo`); the controls pass; no lost wakeup, no deadlock, the invariants hold;
the witnesses are reached; `CanStep()`/`CanEnv()` match `ENABLED`; the page
fault of a write and the read of a splice's source run with the mutex held
(`*_nosleeplocked`). The lassos and counterexamples are in `traces/`.
