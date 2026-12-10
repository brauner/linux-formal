# TLA+ model of the pipe with a spinlock as the pipe lock

Design: the pipe lock becomes the spinlock of `rd_wait`, taken with
spin_lock_irq(), and nothing that runs with it held sleeps or touches
user memory. It is a design on top of work.pipe.mutex.legible at
0d5958ff9f4f, not code. Line numbers below are of that tree (`p:` is
fs/pipe.c, `s:` fs/splice.c) and say which code of the series a step
of the design comes from.

`PipeSpin.tla` is `Pipe.tla` of [`../../unlocked-io/`](../../unlocked-io/tla/README.md)
changed to the design. Everything the design keeps from the series is
the same text: the ring, the waits, the wakeups, the marks, splice()
into and out of the pipe, vmsplice(), tee(), F_SETPIPE_SZ and the
callers that wait with EPOLLET, poll() or SIGIO. What changes:

- read() claims the buffers at the tail on every call (R1), copies
  them without the lock and without page faults (R2), and when a copy
  needs a fault, takes out what it copied and tells the writers before
  it takes the fault (R2a). The rest of the batch is then copied with
  page faults allowed as the fault path of the series does (R2b), and
  what was copied is taken out in one go (R3). The series copies with
  the lock held and page faults disabled first and claims only after a
  fault.
- write() reserves its room on every call (W1), copies into pages of
  its own without the lock (W2) and links them in one go (W3), which is
  what the series does only after a fault. The merge of a small write
  into the last buffer happens in W3.
- Taking the lock can't fail: the killable lock waits of the series
  are gone. Fatal signals still end every interruptible wait.
- Two choices the design leaves open are constants:
  - `NB_CLAIMED`: an O_NONBLOCK read() that finds the tail claimed by
    another read gets -EAGAIN (`"eagain"`, what the series does after a
    fault, now on every read), sleeps until the claim ends (`"wait"`),
    or waits while the owner copies without faults and gets -EAGAIN
    once the owner may block (`"spin"`);
  - `SMALL_ONE_HOLD`: a write smaller than a page is copied to the stack
    before the lock and goes in in one hold, merged into the last buffer
    or as a buffer of its own.

`PipeSpinFifo.tla` is `PipeFifo.tla` on top of `PipeSpin`: the pipe lock
taken in the order the tasks get to it, as a queued spinlock gives it.

## Abstractions

As in [`../../unlocked-io/tla/README.md`](../../unlocked-io/tla/README.md),
and:

* Every locked section is one step, and with a spinlock nothing can
  sleep inside it. `Commit` asserts that every locked step ends with
  the unlock, which is the model's form of "nothing sleeps with the
  pipe lock held"; in the kernel lockdep and DEBUG_ATOMIC_SLEEP check
  it.
* R2, the copy without faults, is a step of the task that can't block.
  With memory that may fault (`flt` "slow" or "efault") it may stop at
  any buffer of the batch, and then the fault is an environment step
  that may never end.
* W2 is an environment step for a writer whose memory may fault and a
  step of its own for one whose memory can't. The page pool isn't
  modelled.
* `->confirm()` of the claimed buffers (moved behind the unlock by the
  design), the release of buffers after the unlock, the allocations and
  capable() before the lock, fasync under the inode lock, the FIFO
  partner wait and the coredump wakeup aren't modelled; none of them is
  in the modelled paths' state.
* With `NB_CLAIMED = "spin"` the claim carries a flag that its owner
  may block (`cflt`): set when a read goes into a copy with faults and
  when a splice claims for I/O, cleared with the claim.

## Actions

| Action | Design step, and the code at 0d5958ff9f4f it comes from |
|---|---|
| `W_Begin`, `W_Lock` | W1: the readers p:1193, was_empty p:1208, the merge units if the last buffer takes them now p:1209-1215, room or the wait, then `__pipe_reserve()` of the merge slot and the pages with no slot left for sleepers and the wakeups owed, as anon_pipe_write_fault() p:1044-1074 does (`WStart`, `WLoop`, `WFault`) |
| `W_FCopy` | W2: the copies of anon_pipe_write_fault() without the lock p:1076-1108 |
| `W_FLock` | W3: pipe_unreserve(), was_empty, anon_pipe_write_merge() or the revert, the pages, pipe_end_reserve(), p:1111-1136; the next W1 in the same hold (`WFRelock`) |
| `W_Wait`, `W_Wait2`, `W_Relock` | the wait for room p:1286-1333 as at 0d5958ff9f4f, without the killable relock |
| `W_Stk` | `SMALL_ONE_HOLD`: copy_from_user() of a write smaller than a page to the stack, before the lock; then `W_Lock` puts it in in one hold (`WSmall`) |
| `R_Begin`, `R_Lock` | R1: anon_pipe_read() p:748, data or EOF or -EAGAIN or the wait as p:772-913, then the claim of the batch as pipe_copy_tail_fault() p:592-608 does, at most what was there at the first claim (pipe_tail_bytes()), and the writers owed told after the unlock p:609 (`RLoop`) |
| `R_Copy` | R2: the copy of the claimed batch without page faults and without the lock (new); it may stop at a buffer that needs a fault |
| `R_2A` | R2a: take out what R2 copied (anon_pipe_consume() p:653-673, pipe_unclaim() p:466-480), claim the rest again and tell the writers before the fault (new) |
| `R_FCopy` | R2b: the copy with faults of pipe_copy_tail_fault() p:610-614 |
| `R_FRelock` | R3: the relock p:615 and anon_pipe_read_fault() p:694-705: take out what was copied, pipe_unclaim(), the next batch in the same hold |
| `R_WCl` | `NB_CLAIMED = "wait"`: an O_NONBLOCK read sleeps on rd_wait until the claim ends, as pipe_wait_unclaimed() p:490-505 does for F_SETPIPE_SZ, then starts over |
| `R_Spin` | `NB_CLAIMED = "spin"`: an O_NONBLOCK read waits without the lock until the claim ends or its owner may block, then starts over |
| `R_Wait`, `R_Relock`, `R_Ret` | as at 0d5958ff9f4f, without the killable relock |
| `D_*`, `F_*`, `V_*`, `T_*`, `Z_*` | as in `Pipe.tla`, without the killable lock steps; a splice out of the pipe marks its claim as one whose owner may block |
| `E_*`, `Post`, `Fin`, `Kill`, `Die` | as in `Pipe.tla` |

## Switches and choices

The switches of `Pipe.tla` (`FIX_*`, TRUE is the design) mean the same
here, see [`../../unlocked-io/tla/README.md`](../../unlocked-io/tla/README.md).
`FIX_PAY` now covers the writers a read tells in R2a before its fault
and the readers a write tells before the copy of its next batch;
`FIX_WRITE_RESERVE` covers every write. New:

| Switch | Off means |
|---|---|
| `FIX_NOFAULT_FIRST` | a read copies its batch with page faults allowed from the start and holds what it copied while a later buffer faults (R2 without R2a) |

| Constant | Values |
|---|---|
| `NB_CLAIMED` | `"eagain"` (the design as written), `"wait"`, `"spin"` |
| `SMALL_ONE_HOLD` | FALSE (the design as written: every write takes W1 to W3), TRUE |
| `WRITABLE_MAX_FIRST` | FALSE (the code and the design), TRUE: pipe_writable() loads ->max_usage first, see F8 of the series model |

## Properties

The properties of `Pipe.tla` (`Integrity`, `Accounting`, `RoomWaiters`,
`Claims`, `NoBad`, deadlock, `NoLostWakeup`, `Done_<task>`) under the
same names, see [`../../README.md`](../../README.md) for the set the
three pipe models share. New:

* `NoSleepLocked`: every locked step ends with the unlock (an `Assert`
  in `Commit`, so every configuration checks it).
* `EveryCopyUnlocked` (an action property): no locked step takes units
  out of a write's iov, and units reach a reader only in the steps that
  take out what it claimed and copied without the lock (R2a, R3, the
  relock of a splice out). Every safety configuration checks it.
* `CopiedNotHeld` (an invariant): while a read may sit in a page fault,
  its claim holds nothing it has copied already. Without it a writer
  that waits for that room sleeps as long as the fault lasts, which
  `NoLostWakeup` can't see, as the pipe is full meanwhile.
* `NoEagainWithData` (an action property): an O_NONBLOCK read() gets
  -EAGAIN only from an empty pipe. `NoEagainBehindCopy`: ... or from a
  pipe whose tail is claimed by someone who may block.
* `NonblockReturns` (under `LiveSpec`): an O_NONBLOCK read() doesn't wait
  for others for longer than their copies without faults take, also
  when someone's page fault never ends.

## Configurations

Generated by `gen-cfgs.py`, which writes the `MC_<layout>.tla` modules
too. Every layout and configuration of
[`../../unlocked-io/tla/`](../../unlocked-io/tla/README.md) is here under
the same name, with the safety configurations checking
`EveryCopyUnlocked` and `CopiedNotHeld` as well. New layouts:

| Layout | Tasks | Slots | Torn | Liveness |
|---|---|---|---|---|
| `rfault` | write() of two pages fills the pipe, write() of a page waits for room, read() of two pages until EOF whose copy may need a page fault at any buffer | 2 |  |  |
| `lrfault` | liveness: as rfault | 2 |  | yes |
| `nbrd` | write() of two pages; read() of a page until EOF whose copy may need a page fault; O_NONBLOCK read() of a page until EOF that waits with EPOLLET after -EAGAIN | 2 |  |  |
| `lnbrd` | liveness: as nbrd | 2 |  | yes |
| `rfa`, `smallw`, `smallf` | small layouts for the checks against `ENABLED` of R2a and of the copy of a small write: a write() of two pages and a read() of two pages whose copy may fault; two write()s of 1 unit, whose copies may fault in `smallf`, and a read() of 1 unit | 2 |  |  |

New configurations: `*_maxfirst` (the liveness layouts with the two loads
of pipe_writable() as steps of their own, with `WRITABLE_MAX_FIRST`),
`rfault_*` and `lrfault_*` (R2a), `nbrd*` and `lnbrd*` (`NB_CLAIMED`),
`*_small_*` (`SMALL_ONE_HOLD`), and `_enabled` configurations for the
new steps.

## Results (jens, 2026-12-10)

TLC 2.19, 2 workers and an 8g heap per configuration, 16 at a time pinned
to the CPUs 224-239,480-495 of jens. `states` are distinct states. Every
configuration came out as its first line says. TLC threw an exception
while it printed the lasso of `starvetfifo_fixed`, after it had reported
the violation; `starvet_fixed` and `starvetfifo_nofifo` show the same
scenario with a trace. The counterexamples are in [`traces/`](traces/).

| Configuration | Expected | Result | States | Time |
|---|---|---|---|---|
| `big_fixed` | pass | pass | 23933 | 03s |
| `big_no_pay` | deadlock | deadlock | 9813 | 02s |
| `big_no_was_empty` | deadlock | deadlock | 2647 | 02s |
| `big_small_fixed` | pass | pass | 12723 | 03s |
| `big_witness_sleepsforroom` | violation | violation | 151 | 01s |
| `drain_fixed` | pass | pass | 3428 | 02s |
| `drain_no_claim` | violation | violation | 790 | 01s |
| `drain_witness_drainio` | violation | violation | 136 | 01s |
| `edge_enabled` | pass | pass | 16970 | 13min48s |
| `edge_fixed` | pass | pass | 16970 | 03s |
| `edge_no_nospace` | deadlock | deadlock | 8968 | 02s |
| `edge_no_recheck` | deadlock | deadlock | 10745 | 02s |
| `edge_witness_edgewait` | violation | violation | 91 | 01s |
| `edge_witness_nospace` | violation | violation | 34 | 01s |
| `efault_fixed` | pass | pass | 175576 | 20s |
| `efault_small_fixed` | pass | pass | 61809 | 06s |
| `eof_fixed` | pass | pass | 3668 | 02s |
| `eof_no_claim_eof` | violation | violation | 421 | 01s |
| `fill_fixed` | pass | pass | 33435 | 04s |
| `fill_no_reserve` | violation | violation | 110 | 01s |
| `fill_small_fixed` | pass | pass | 19317 | 03s |
| `fill_witness_counted` | violation | violation | 34 | 01s |
| `fill_witness_staged` | violation | violation | 15 | 01s |
| `fshort_fixed` | pass | pass | 8514 | 02s |
| `fshort_no_short_mark` | deadlock | deadlock | 2989 | 02s |
| `kill_fixed` | pass | pass | 174475 | 20s |
| `kill_witness_done` | violation | violation | 1213 | 01s |
| `killd_enabled` | pass | pass | 17814 | 02min43s |
| `killd_fixed` | pass | pass | 17814 | 03s |
| `killw_enabled` | pass | pass | 1938 | 44s |
| `lclaim_fixed` | pass | pass | 11845 | 04s |
| `lclaim_no_claim_mark` | violation | violation | 11025 | 04s |
| `ledge_fixed` | pass | pass | 13223 | 05s |
| `ledge_no_nospace` | violation | violation | 8686 | 04s |
| `lfill_fixed` | pass | pass | 23087 | 08s |
| `lfill_maxfirst` | pass | pass | 19399 | 07s |
| `lfill_small_fixed` | pass | pass | 18442 | 06s |
| `lmix_fixed` | pass | pass | 598652 | 06min07s |
| `lmix_maxfirst` | pass | pass | 586771 | 06min08s |
| `lnbrd_fixed` | pass | pass | 10460 | 04s |
| `lnbrd_returns` | pass | pass | 10460 | 03s |
| `lnbrd_spin_fixed` | pass | pass | 13035 | 04s |
| `lnbrd_spin_returns` | pass | pass | 13035 | 03s |
| `lnbrd_wait_fixed` | pass | pass | 12113 | 04s |
| `lnbrd_wait_returns` | violation | violation | 12113 | 03s |
| `lpass2_fixed` | pass | pass | 4042228 | 31min19s |
| `lpass2_no_pass_on` | violation | violation | 286875 | 01min31s |
| `lpass_fixed` | pass | pass | 687358 | 07min16s |
| `lpass_maxfirst` | pass | pass | 312790 | 03min44s |
| `lpass_witness_waitsbehindfault` | violation | violation | 489 | 01s |
| `lpay_fixed` | pass | pass | 42093 | 15s |
| `lpay_maxfirst` | pass | pass | 32359 | 12s |
| `lpay_no_pay` | violation | violation | 13957 | 04s |
| `lrd_fixed` | pass | pass | 13243 | 05s |
| `lrd_no_pass_on` | violation | violation | 13206 | 04s |
| `lresize_fixed` | pass | pass | 1884 | 02s |
| `lrfault_fixed` | pass | pass | 48006 | 14s |
| `lrfault_no_nofault_first` | pass | pass | 37458 | 11s |
| `lrfault_no_pay` | violation | violation | 13216 | 04s |
| `lrw_fixed` | pass | pass | 49536 | 17s |
| `lrw_maxfirst` | pass | pass | 41047 | 15s |
| `lrw_small_fixed` | pass | pass | 15818 | 08s |
| `lshort_fixed` | pass | pass | 10274 | 05s |
| `lspl_fixed` | violation | violation | 11442 | 04s |
| `lspl_maxfirst` | pass | pass | 80710 | 24s |
| `ltee_fixed` | pass | pass | 22335 | 07s |
| `ltee_maxfirst` | pass | pass | 21634 | 07s |
| `ltee_no_snapshot` | pass | pass | 54537 | 15s |
| `ltorn_fixed` | violation | violation | 3678141 | 23min30s |
| `ltorn_maxfirst` | pass | pass | 2114930 | 19min36s |
| `lvms_fixed` | pass | pass | 43679 | 13s |
| `lvms_maxfirst` | pass | pass | 36077 | 12s |
| `lvms_small_fixed` | pass | pass | 26695 | 08s |
| `lvmsr_fixed` | violation | violation | 118192 | 35s |
| `lvmsr_maxfirst` | pass | pass | 81492 | 27s |
| `mix_fixed` | pass | pass | 157499 | 20s |
| `nbrd_behind` | violation | violation | 174 | 01s |
| `nbrd_data` | violation | violation | 186 | 01s |
| `nbrd_fixed` | pass | pass | 4399 | 02s |
| `nbrd_spin_behind` | pass | pass | 5195 | 02s |
| `nbrd_spin_data` | violation | violation | 291 | 01s |
| `nbrd_spin_enabled` | pass | pass | 5195 | 06min08s |
| `nbrd_spin_fixed` | pass | pass | 5195 | 02s |
| `nbrd_spin_witness_nbspins` | violation | violation | 235 | 01s |
| `nbrd_wait_behind` | pass | pass | 4762 | 02s |
| `nbrd_wait_data` | pass | pass | 4762 | 02s |
| `nbrd_wait_enabled` | pass | pass | 4762 | 03min52s |
| `nbrd_wait_fixed` | pass | pass | 4762 | 02s |
| `nbrd_wait_witness_nbwaitsforclaim` | violation | violation | 234 | 01s |
| `nbrd_witness_nbturnedaway` | violation | violation | 153 | 01s |
| `poll_fixed` | pass | pass | 18648 | 03s |
| `poll_no_nospace` | deadlock | deadlock | 10189 | 02s |
| `pollfirst_fixed` | pass | pass | 20580 | 03s |
| `pollfirst_no_recheck` | deadlock | deadlock | 12889 | 02s |
| `resize_fixed` | pass | pass | 1159 | 01s |
| `resize_no_unreserve_wake` | deadlock | deadlock | 1159 | 01s |
| `resize_witness_shrinkwaits` | violation | violation | 50 | 00s |
| `resizec_enabled` | pass | pass | 7818 | 06min47s |
| `resizec_fixed` | pass | pass | 7818 | 02s |
| `resizec_no_claim_mark` | deadlock | deadlock | 7235 | 02s |
| `resizec_witness_shrinkwaits` | violation | violation | 71 | 01s |
| `resizenb_fixed` | pass | pass | 1250 | 01s |
| `resizenb_no_nospace` | deadlock | deadlock | 1159 | 01s |
| `resizenb_no_resize_rsv` | violation | violation | 46 | 01s |
| `rfa_enabled` | pass | pass | 175 | 01min12s |
| `rfault_fixed` | pass | pass | 19064 | 03s |
| `rfault_no_nofault_first` | violation | violation | 237 | 01s |
| `rfault_witness_r2a` | violation | violation | 257 | 01s |
| `room_fixed` | pass | pass | 21163 | 04s |
| `room_maxfirst_no_room_check` | deadlock | deadlock | 13809 | 03s |
| `room_no_room_check` | deadlock | deadlock | 17623 | 04s |
| `rw_fixed` | pass | pass | 150986 | 16s |
| `rw_no_merge_room` | violation | violation | 3059 | 02s |
| `rw_no_was_empty` | deadlock | deadlock | 2684 | 02s |
| `rw_no_write_reserve` | violation | violation | 242 | 01s |
| `rw_small_fixed` | pass | pass | 30120 | 05s |
| `rw_small_witness_small` | violation | violation | 5 | 01s |
| `rw_witness_batch` | violation | violation | 240 | 01s |
| `rw_witness_done` | violation | violation | 140773 | 14s |
| `rw_witness_mergedintoclaim` | violation | violation | 749 | 01s |
| `rw_witness_mergerevert` | violation | violation | 2818 | 02s |
| `rw_witness_sleepsfordata` | violation | violation | 71 | 01s |
| `rw_witness_writefault` | violation | violation | 14 | 01s |
| `rw_witness_writereserved` | violation | violation | 149 | 01s |
| `short_enabled` | pass | pass | 6007 | 05min24s |
| `short_fixed` | pass | pass | 6007 | 02s |
| `short_no_short_mark` | deadlock | deadlock | 3331 | 02s |
| `sigio_fixed` | pass | pass | 14268 | 03s |
| `sigio_no_nospace` | deadlock | deadlock | 11650 | 03s |
| `smallf_enabled` | pass | pass | 360 | 06s |
| `smallw_enabled` | pass | pass | 360 | 06s |
| `sock_fixed` | pass | pass | 13001 | 03s |
| `sock_no_reserve` | violation | violation | 121 | 01s |
| `sock_small_fixed` | pass | pass | 10451 | 03s |
| `starve3_fixed` | violation | violation | 426858 | 55s |
| `starve3fifo_fixed` | violation | violation | 476106 | 01min01s |
| `starve3fifo_nofifo` | violation | violation | 441320 | 01min07s |
| `starve_fixed` | violation | violation | 215962 | 29s |
| `starve_small_fixed` | violation | violation | 189084 | 24s |
| `starvea_fixed` | violation | violation | 231906 | 30s |
| `starveafifo_fixed` | violation | violation | 248906 | 32s |
| `starveafifo_nofifo` | violation | violation | 255142 | 39s |
| `starvefifo_fixed` | violation | violation | 234798 | 30s |
| `starvefifo_nofifo` | violation | violation | 240154 | 37s |
| `starvefifo_safe` | pass | pass | 36468 | 04s |
| `starvefifo_witness_behindsplice` | violation | violation | 18 | 01s |
| `starvefifo_witness_queuedbehind` | violation | violation | 7 | 01s |
| `starver_fixed` | violation | violation | 231906 | 30s |
| `starver_witness_slotleft` | violation | violation | 2875 | 01s |
| `starverfifo_fixed` | violation | violation | 248906 | 33s |
| `starverfifo_nofifo` | violation | violation | 255142 | 40s |
| `starvet_fixed` | violation | violation | 310792 | 39s |
| `starvetfifo_fixed` | violation | violation (TLC threw while it printed the lasso) | - | - |
| `starvetfifo_nofifo` | violation | violation | 352190 | 44s |
| `starvev_fixed` | violation | violation | 81064 | 12s |
| `starvevfifo_fixed` | violation | violation | 87900 | 14s |
| `starvevfifo_nofifo` | violation | violation | 90416 | 16s |
| `tee_enabled` | pass | pass | 10070 | 06min12s |
| `tee_fixed` | pass | pass | 10070 | 02s |
| `tee_no_snapshot` | pass | pass | 27746 | 04s |
| `two_enabled` | pass | pass | 3155 | 16min36s |
| `two_fixed` | pass | pass | 3155 | 01s |
| `two_no_claim` | violation | violation | 685 | 01s |
| `two_no_claim_mark` | deadlock | deadlock | 2156 | 01s |
| `two_witness_claimturnsaway` | violation | violation | 159 | 01s |
| `vms_fixed` | pass | pass | 23859 | 03s |
| `vms_no_reserve` | violation | violation | 132 | 01s |
| `vms_no_room_check` | deadlock | deadlock | 14539 | 02s |
| `vms_small_fixed` | pass | pass | 15474 | 03s |
| `vms_witness_vmsget` | violation | violation | 17 | 01s |
| `vmsf_fixed` | pass | pass | 319974 | 19s |
| `vmsf_small_fixed` | pass | pass | 166325 | 12s |


## Running

As in [`../../unlocked-io/tla/README.md`](../../unlocked-io/tla/README.md):
`./check.sh <cfg> [workers]`, `./run-parallel.sh`, `./summarize.sh`,
`./collect-traces.sh`, `./show-trace.py logs/<cfg>.log`,
`./rerun-debug.sh <cfg>`.
