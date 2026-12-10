# Pipes

Models of fs/pipe.c and of the splice code in fs/splice.c that fills and
drains pipes.

| Model | What it models | Status |
|---|---|---|
| [`unlocked-io/`](unlocked-io/) | the pipe without the lock across blocking I/O: claims on the tail for splice() out of the pipe and for read() into faulting memory, reservations for splice() into the pipe through the private pipe of the task, for a write() that faults and for vmsplice(), pipe_release() without the lock, and who is told about room and data | proposed |
| [`mainline/`](mainline/) | who gets the room in mainline's pipe next to a splice() loop, with the pipe mutex held across the read of the splice's source and a write's page fault | mainline |

## Properties shared by the models

The models are written at the same level of abstraction and their
properties have the same names where they mean the same thing, so that
mainline, the series and later versions of it can be held against one
set:

| Property | Means | mainline | unlocked-io |
|---|---|---|---|
| `Integrity` | what was taken out of the pipe followed by what is in it is what went in, in order | (units carry no identity) | yes |
| `NoBad` | the results of the calls: a write() returns what it added, the first part of what it was given; read() returns no EOF with data in the pipe | a blocking write() that returns without an error wrote all of it | `write-count`, `write-split`, `eof-with-data` and the checks of the series' own rules |
| `Accounting`, `RoomWaiters`, `Claims` | the bookkeeping of max_usage, reservations, the count of those who sleep for room and claims | (mainline has none of it) | yes |
| `LockInv` | the pipe lock is held where the code holds it | yes | (every locked section is one step) |
| deadlock | in a layout whose tasks all end, nobody waits for good | yes | yes |
| `NoLostWakeup` | whoever sleeps, in the kernel or in epoll_wait(), poll() or for SIGIO, on room or data that is there, is woken up or it goes away | yes | yes, also while page faults and splice I/O take for ever |
| `Done_<task>` | the task gets through in a fair schedule; in the starvation layouts this is where F5 shows | yes | yes |

The starvation layouts (`starve`, `starve3`, `starver`, `starvea`,
`starvev`, `starvet`) are the same in both models, and both have a
variant with a pipe lock taken in the order the tasks get to it
(`mainline/`: `*_fifo`, `unlocked-io/`: `PipeFifo`).
