# Pipes

Models of fs/pipe.c and of the splice code in fs/splice.c that fills and
drains pipes.

| Model | What it models | Status |
|---|---|---|
| [`unlocked-io/`](unlocked-io/) | the pipe without the lock across blocking I/O: claims on the tail for splice() out of the pipe and for read() into faulting memory, reservations for splice() into the pipe through the private pipe of the task, for a write() that faults and for vmsplice(), pipe_release() without the lock, and who is told about room and data | proposed |
