# Who gets the room in mainline's pipe

Status: mainline.

Tree: vfs/master 55b53566aca7, whose fs/pipe.c, fs/splice.c and
include/linux/pipe_fs_i.h are those of v7.4-rc5. It is the base of the
series modelled in [`../unlocked-io/`](../unlocked-io/README.md).

The model of the series found that a task that sleeps for room has no
progress guarantee next to a splice() into the same pipe in a loop (F5
there). This model asks the same question of mainline, at the same level
of abstraction, with the same starvation layouts and the same fairness.
Mainline holds the pipe mutex across the read of the splice's source and
across a write's page fault, so here the lock is a variable and those
two sections take more than one step.

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/README.md) | write(), read(), splice() into the pipe from a socket or a file, vmsplice() and tee() next to each other, with three versions of the pipe lock: free for whoever comes with weak and with strong fairness of every step, and taken in the order the tasks get to it |

## Results

See [`tla/RESULTS.txt`](tla/RESULTS.txt). All 97 configurations come out
as expected:

- every starvation layout violates `Done_<sleeper>` with every lock and
  fairness (`*_wf`, `*_sf`, `*_fifo`), 21 lassos in
  [`tla/traces/`](tla/traces/);
- the controls pass: a write(), a vmsplice(), a tee() or a write() and
  a vmsplice() next to a reader until EOF get through, and so does the
  sleeper once the splice stops;
- nobody sleeps on room or data that is there, no deadlock, the
  invariants hold, the witnesses are reached, and `CanStep()` and
  `CanEnv()` match `ENABLED`;
- for the comparison with the spinlock design of
  [`../spinlock/`](../spinlock/README.md): a write's page fault and a
  splice's read of its source run with the pipe mutex held
  (`starvea_nosleeplocked`, `starve_nosleeplocked`).

## Findings

| Finding | Shown by | Outcome |
|---|---|---|
| **F5 on mainline** A write(), vmsplice() or tee() that sleeps for room next to a splice() loop has no progress guarantee in mainline either. Whoever takes the pipe lock first after a reader's unlock takes the room: the splice takes it between the reader's unlock and its wakeup, between the wakeup and the sleeper's look at pipe_writable(), or, for tee(), between opipe_prep()'s look and link_pipe()'s locks. A fair mutex doesn't help, as the sleeper isn't queued on it when the room goes. | `starve*_wf`, `starve*_sf`, `starve*_fifo` (violations of `Done_*`) | the same exposure as the series; there it is F5 |
