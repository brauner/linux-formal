# The pipe with a spinlock as the pipe lock

Status: proposed, as a design: there is no code yet.

Tree: a design on top of work.pipe.mutex.legible at a5847e22f0ed, the
series modelled in [`../unlocked-io/`](../unlocked-io/README.md). The
pipe lock becomes the spinlock of `rd_wait`, taken with
spin_lock_irq(), and nothing that runs with it held may sleep or touch
user memory. read() then claims the buffers it copies on every call
and copies them without the lock, write() reserves its room on every
call, copies into pages of its own without the lock and links them in
one go: the paths the series takes after a page fault become the only
paths. Allocations, ->confirm(), the release of buffers whose
->release() may sleep, capable() and fasync move out from under the
lock, and taking the lock can't fail anymore.

The model asks whether the design keeps what the series guarantees,
with the same layouts and properties, and what its open choices
change: what an O_NONBLOCK read() does when another read holds the tail
claimed, and whether a small write may go in in one hold after a copy
to the stack.

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/README.md) | `Pipe.tla` of the series changed to the design: read() in R1 (claim), R2 (copy without faults and without the lock), R2a (take out what was copied before a fault), R2b (the copy with faults), R3 (take out); write() in W1 (reserve), W2 (copy), W3 (link); no killable lock waits; the two open choices as constants; every layout of the series model and new ones; `PipeSpinFifo.tla` with the lock taken in order |

## Results

See [`tla/RESULTS.txt`](tla/RESULTS.txt). All 164 configurations on 60
layouts come out as expected:

- every layout and configuration of the series model is here under the
  same name, but `rw_copylocked`, whose question every safety
  configuration here asks, and the two layouts of three slots for
  poll()'s second look (`lepoll`, `lpoll`), and all 125 of them give the
  verdict they give for the series: the invariants, no deadlock, no lost
  wakeup, every protection load-bearing, F5;
- nothing sleeps with the pipe lock held (asserted in every step) and no
  locked step copies from or to user memory (`EveryCopyUnlocked` in all
  35 safety configurations with every protection on);
- a read that takes a page fault holds none of the buffers it copied
  (`CopiedNotHeld`), which needs the copy without faults first
  (`rfault_no_nofault_first` fails), and it tells the writers about that
  room before the fault (`lrfault_no_pay` fails);
- the fix of F8 is in every `*_fixed` configuration, as in the series:
  `ltorn_fixed`, `lspl_fixed` and `lvmsr_fixed` pass and the
  `*_no_max_first` configurations, which load the head first, fail.
  poll() is the series' code in the design, its actions are the same in
  both models, and its layouts of three slots (`lepoll`, `lpoll`) run in
  the series model only: on this model their state spaces had passed
  4.8 million states after 45 minutes, without an end in sight;
- `NB_CLAIMED`: with "eagain" an O_NONBLOCK read() gets -EAGAIN with data
  in the pipe whenever another read copies, with "wait" it may sleep
  behind someone's page fault for ever, with "spin" neither, which is what
  the series gives; nobody sleeps on room or data that is there with any
  of the three;
- `SMALL_ONE_HOLD` changes none of the properties;
- the witnesses are reached and `CanStep()` and `CanEnv()` match
  `ENABLED`, also for the new steps.

## Findings

| Finding | Shown by | Outcome |
|---|---|---|
| **S1** The design keeps what the series guarantees: nothing is lost, duplicated or reordered, write() and vmsplice() return what they added in one piece, every rule of who is told is load-bearing, nobody sleeps on room or data that is there, apart from F8. | the 125 configurations of the series model, same verdicts | as modelled |
| **S2** Nothing runs with the pipe lock held that may sleep, and no locked step copies from or to user memory. The series copies with page faults disabled and the lock held before it falls back to the paths the design takes every time. | the Assert in `Commit` (every configuration), `EveryCopyUnlocked` (35 configurations) | as modelled; in the kernel lockdep and DEBUG_ATOMIC_SLEEP |
| **S3** With a claim on every read, a read whose copy needs a page fault at a later buffer of its batch would hold the buffers it already copied for as long as the fault takes, and a writer that waits for that room sleeps that long. Copying without faults first and taking out what was copied before the fault (R2a) prevents it, and R2a has to tell the writers right then. `NoLostWakeup` can't see the first part: the copied buffers are still in the ring, the pipe stays full, so the writer sleeps on room that isn't there. `CopiedNotHeld` says it. A second fault inside the batch that is copied with faults allowed (R2b), after a buffer of it was copied, holds that buffer the same way, here and in the series alike; the model copies that batch in one step and doesn't show it. | `rfault_no_nofault_first` (CopiedNotHeld), `lrfault_no_pay` (NoLostWakeup), `lrfault_no_nofault_first` (passes NoLostWakeup), `rfault_witness_r2a` | needed by the design |
| **S4** F8 of the series, fixed there by loading ->max_usage first in pipe_writable() and in poll()'s second look, matters more in the design: every write() reserves, so every write whose memory may fault is a way in. The design keeps the fix, and without it the lost wakeup is back. | `ltorn_no_max_first`, `lspl_no_max_first`, `lvmsr_no_max_first` (violations), the `*_fixed` configurations (pass), `room_no_room_check` (deadlock); poll()'s second look is the series' code and is checked in the series model | fixed in the series the design starts from |
| **S5** With a claim on every read, an O_NONBLOCK read() that comes while another read copies gets -EAGAIN while the pipe has data, also when more data is behind the claimed buffers. Waiting for the claim instead keeps that from happening, but then the O_NONBLOCK read sleeps for as long as the other read's page fault, which may never end, as it does on the mutex in mainline. Waiting only while the owner copies without faults, and -EAGAIN once it may block, has neither problem, and is what the series gives today. | `nbrd_data`, `nbrd_behind` (violations), `nbrd_wait_data` (pass), `lnbrd_wait_returns` (violation), `nbrd_spin_behind`, `lnbrd_spin_returns` (pass), `nbrd_spin_data` (violation, behind an owner that may block) | a choice of the design; "spin" keeps the series' behaviour |
| **S6** A write smaller than a page that is copied to the stack before the lock and goes in in one hold changes none of the properties. It does change which error comes first for a nonblocking write into a full pipe from memory that faults: -EFAULT before the room is looked at (not modelled). | the `*_small_*` configurations | a choice of the design |
| **S7** There is no progress guarantee for a task that sleeps for room next to a splice loop, as in the series and in mainline, also with the lock taken in order. | `starve*_fixed`, `starve*fifo_*`, `starve_small_fixed` | the design; F5 of the series |
| **S8** Taking the lock can't fail anymore, and the layouts with fatal signals still end every wait. | `kill_fixed`, `killd_fixed`, `killw_enabled`, `kill_witness_done` | as modelled |
