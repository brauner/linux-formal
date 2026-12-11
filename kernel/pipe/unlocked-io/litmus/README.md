# LKMM litmus tests of the lockless marks of the pipe

Linux kernel memory model tests (herd7 7.58, run against the tree's
`tools/memory-model`) for the three places where the series decides
without the pipe lock whether someone has to be woken up, and for the
lockless room check that decides whether a writer sleeps. The TLA+
model in [`../tla/`](../tla/README.md) is sequentially consistent and
takes the ordering below for granted; these tests are where it is
checked.

Tree: work.pipe.mutex.legible at a5847e22f0ed. The memory model is the
one of vfs/master 55b53566aca7, which the series doesn't touch. Every
test quotes the code it encodes with the line numbers of a5847e22f0ed.
The tests were first written for work.pipe.mutex at 1410865e2680 (legacy
now, frozen at 4534f264f9b1, the same tree re-signed); since
then the end of a claim and the end of a reservation wake up with the
pipe locked, room_waiters is an atomic_t that is changed with the pipe
locked instead of under the lock of pipe->wr_wait, and
pipe_is_full_lockless() loads ->max_usage first, has smp_rmb() and loads
->head_tail, for pipe_writable() and for poll()'s second look (N4, R1).

## Running

    ./run-lkmm.sh                      # all PIPE-*.litmus -> *.out, RESULTS-lkmm.txt
    ./run-lkmm.sh PIPE-C1-claim-mark

`run-lkmm.sh` takes `LKMM=<kernel tree>/tools/memory-model` (default:
~/src/git/linux/vfs/master/tools/memory-model) and runs
`herd7 -conf linux-kernel.cfg` on each test; the 18 tests take ten
seconds. Every test has an `Expected:` line in its header and the
summary flags a mismatch (there is none).

## Naming

`PIPE-<group><n>-<what>`. A plain name is the code as it is; `m` and
`n` are the code with one ordering removed, `r` with poll()'s second
look removed, `h` with the loads in the order they had before the fix
of F8, which must come out Sometimes to show the test is sensitive to
it.

| group | question |
|---|---|
| C | the claim: pipe_claimed() leaves `claim_waiters` and looks at `->claimed` again, pipe_unclaim() clears `->claimed` and looks for the mark |
| N | room_nospace: pipe_poll_room()'s race breaker against pipe_check_space() at the end of a reservation |
| W | room_waiters: a writer counted with the pipe locked against pipe_check_space() |
| R | the lockless room check, pipe_is_full_lockless(): a read takes a buffer out of a pipe that isn't full, then a reservation lowers ->max_usage (F8 of the TLA+ model) |

## Encodings

- Both mark protocols are store buffering: each side stores, has a full
  barrier, then loads what the other side stores. `claimed=1` means the
  tail is claimed, `max` stands for the room pipe_full() sees (0 full,
  1 room; in N3 a counter of changes, even full), `cw`, `nsp`, `rw` are
  claim_waiters, room_nospace and room_waiters.
- The wait queue is a spinlock `wq` and an int `onq` for the entry:
  prepare_to_wait_event() and poll_wait() store it under the lock, a
  wakeup reads it under the lock. The pipe lock is a spinlock `m`; the
  wakeups at the end of a claim and of a reservation are done holding
  it, as the code does.
- room_waiters is an `atomic_t`: atomic_inc() with the pipe locked by
  the writer, atomic_read() in pipe_check_space().
- Where the waker clears a mark it may not have seen (C3, N3), a third
  thread starts the next claim or reservation after the waker's
  critical section (it reads `endA` under `m`) and ends it later.

## Tests

| Test | Expected | What it shows |
|---|---|---|
| `PIPE-C1-claim-mark` | Never | a reader that still sees the claim after its mark is seen by the owner at the end of the claim |
| `PIPE-C1m-claim-mark-no-waiter-mb` | Sometimes | without the barrier in pipe_claimed() |
| `PIPE-C1n-claim-mark-no-owner-mb` | Sometimes | without the barrier in pipe_unclaim() |
| `PIPE-C2-claim-mark-queue` | Never | the owner that sees the mark finds the reader on rd_wait |
| `PIPE-C3-claim-mark-cleared-next-claim` | Never | the owner clears a mark it read from someone else while a reader stores its own: the reader is woken up by that owner or its mark survives for the next claim's owner, as pipe_unclaim() clears the mark and wakes up the queue in one go |
| `PIPE-C3m-claim-mark-before-queue` | Sometimes | the same with the reader putting itself on the queue only after it looked, which the comment "Claims" forbids |
| `PIPE-N1-poll-race-breaker` | Never | poll() that leaves room_nospace and still sees no room on its second look is seen by the end of the reservation |
| `PIPE-N1m-poll-no-mb` | Sometimes | without the barrier in pipe_poll_room() |
| `PIPE-N1n-check-space-no-mb` | Sometimes | without the barrier in pipe_check_space() |
| `PIPE-N1r-poll-no-second-look` | Sometimes | without the second look (FIX_POLL_RECHECK off in the TLA+ model) |
| `PIPE-N2-poll-mark-queue` | Never | the end of the reservation that sees the mark finds poll()'s entry on wr_wait |
| `PIPE-N3-nospace-cleared-next-reservation` | Never | as C3 for room_nospace, which pipe_check_space() clears and the wakeup of pipe_end_reserve() covers |
| `PIPE-N4-poll-second-look-two-loads` | Never | poll()'s second look loads ->max_usage, has smp_rmb() and loads ->head_tail, and the end of the reservation stores ->max_usage and ->head without ordering: an old ->max_usage in the second look, which every CPU can give together with a new head, is enough for the end of the reservation to see the mark |
| `PIPE-R1-room-check-max-first` | Never | the room check sees no lowered ->max_usage together with a tail from before the read that the reservation saw: no full pipe that never was |
| `PIPE-R1m-room-check-no-rmb` | Sometimes | without the smp_rmb() between the two loads |
| `PIPE-R1h-room-check-head-first` | Sometimes | with ->head_tail loaded first, as before the fix: F8 |
| `PIPE-W1-counted-waiter` | Never | a writer counted in room_waiters (atomic_inc() with the pipe locked) before it drops the pipe lock and waits is seen or sees the room |
| `PIPE-W1m-uncounted-waiter` | Sometimes | a writer that isn't counted can sleep on room whose maker wakes nobody |

See [`RESULTS-lkmm.txt`](RESULTS-lkmm.txt) for the runs.
