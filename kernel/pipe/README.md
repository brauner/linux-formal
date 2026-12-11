# Pipes

Models of fs/pipe.c and of the splice code in fs/splice.c that fills and
drains pipes.

| Model | What it models | Status |
|---|---|---|
| [`unlocked-io/`](unlocked-io/) | the pipe without the lock across blocking I/O: claims on the tail for splice() out of the pipe and for read() into faulting memory, reservations for splice() into the pipe through the private pipe of the task, for a write() that faults and for vmsplice(), pipe_release() without the lock, and who is told about room and data | proposed |
| [`mainline/`](mainline/) | who gets the room in mainline's pipe next to a splice() loop, with the pipe mutex held across the read of the splice's source and a write's page fault | mainline |
| [`spinlock/`](spinlock/) | a design on top of the series: the pipe lock is the spinlock of rd_wait, every read() claims what it copies, every write() reserves what it copies, nothing under the lock sleeps or touches user memory | proposed, as a design |
| [`compare/`](compare/) | mainline, the series and the design at one level and in the same layouts, with what userspace sees of every run (the counts and data of the calls, their errors, what epoll_wait(), poll() and SIGIO report, who waits for good), so that the differences between them can be told apart into intended changes, unintended ones and artifacts | mainline, proposed, proposed as a design |

## Properties shared by the models

The models are written at the same level of abstraction and their
properties have the same names where they mean the same thing, so that
mainline, the series and the design can be held against one set. Where
a model has the property, the entry says what it gives:

| Property | Means | mainline | unlocked-io | spinlock |
|---|---|---|---|---|
| `Integrity` | what was taken out of the pipe followed by what is in it is what went in, in order | (units carry no identity) | holds | holds |
| `NoBad` | the results of the calls: a write() returns what it added, the first part of what it was given; read() returns no EOF with data in the pipe | a blocking write() that returns without an error wrote all of it: holds | `write-count`, `write-split`, `eof-with-data` and the checks of the series' own rules: hold | the same: hold |
| `Accounting`, `RoomWaiters`, `Claims` | the bookkeeping of max_usage, reservations, the count of those who sleep for room and claims | (mainline has none of it) | hold | hold |
| `LockInv` | the pipe lock is held where the code holds it | holds | (every locked section is one step) | (every locked section is one step) |
| deadlock | in a layout whose tasks all end, nobody waits for good | none | none | none |
| `NoLostWakeup` | whoever sleeps, in the kernel or in epoll_wait(), poll() or for SIGIO, on room or data that is there, is woken up or it goes away | holds | holds, also while page faults and splice I/O take for ever; F8, a writer whose two loads of pipe_writable() straddled the start of a reservation, was found at 0d5958ff9f4f and is fixed | holds, with the fix of F8 |
| `Done_<task>` | the task gets through in a fair schedule; in the starvation layouts this is where F5 shows | F5 | F5 | F5 |
| `NoSleepLocked` | nothing that may sleep for ever, a page fault or the read of a splice's source, runs with the pipe lock held | broken: a write's page fault and a splice's read run with the mutex held | holds for what is modelled (the code still allocates, confirms and releases buffers with the mutex held) | holds, checked in every step |
| `EveryCopyUnlocked` | no locked step copies from or to user memory | broken by construction | broken: copies with page faults disabled and the lock held come first | holds |
| `CopiedNotHeld` | a read that sits in a page fault holds no claimed buffer it already copied | (the whole pipe waits for the fault) | holds by construction | holds, and needs the copy without faults first |
| `NoEagainWithData` | an O_NONBLOCK read() gets -EAGAIN only from an empty pipe | holds: it sleeps on the mutex instead | broken while another read's copy faults | broken on every read that copies; holds if such a read waits for the claim |
| `NonblockReturns` | an O_NONBLOCK read() doesn't wait for someone else's page fault | broken: it sleeps on the mutex behind a fault | holds | holds, unless an O_NONBLOCK read waits for the claim |

The starvation layouts (`starve`, `starve3`, `starver`, `starvea`,
`starvev`, `starvet`) are the same in all three models, and all three
have a variant with a pipe lock taken in the order the tasks get to it
(`mainline/`: `*_fifo`, `unlocked-io/`: `PipeFifo`, `spinlock/`:
`PipeSpinFifo`). `spinlock/` has every layout of `unlocked-io/` under the
same name.
