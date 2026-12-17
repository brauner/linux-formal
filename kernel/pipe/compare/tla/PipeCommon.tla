----------------------------- MODULE PipeCommon -----------------------------
(***************************************************************************)
(* What the three comprehensive models of the pipe share: mainline         *)
(* (PipeBase), work.pipe.mutex.legible (PipeSeries) and the spinlock       *)
(* design (PipeDesign).  The state, the ring with units that carry who     *)
(* made them, the wait queues and the wakeups, the observable projection   *)
(* of every call and the properties are defined here once, so that the     *)
(* three models differ only in their actions.  A mechanism a model doesn't *)
(* have (claims, reservations, marks in mainline) keeps its initial value  *)
(* there.  README.md says what each model takes from which code.           *)
(***************************************************************************)
EXTENDS Naturals, Integers, Sequences, FiniteSets, TLC

CONSTANTS
    Tasks,          \* the tasks
    Role,           \* Role[t]: what task t does, see RoleOK
    PG,             \* units of data in a page
    Slots0,         \* the slots of the ring the pipe starts with
    Track,          \* units carry who made them and the history is kept
    Unfair,         \* the kinds of environment steps that may never
                    \* happen: "begin", "fault", "io", "src", "kill"
    Torn,           \* pipe_writable()'s loads of ->head_tail and
                    \* ->max_usage are steps of their own, in either order
    Parity,         \* keep tog, which the fairness of LiveSpec needs
    \* The switches of the series and the design, see ../../unlocked-io and
    \* ../../spinlock.  TRUE is the code; the base model ignores them.
    FIX_RESERVE,        \* splice() and vmsplice() reserve room before they
                        \* fill without the lock
    FIX_WRITE_RESERVE,  \* a write that faults reserves the room of what it
                        \* copies without the lock
    FIX_MERGE_ROOM,     \* the merge bytes of that write get a slot of their
                        \* own only if one is left over for its pages
    FIX_RESIZE_RSV,     \* a resize keeps the reserved slots
    FIX_CLAIM,          \* consumers claim the tail before they unlock
    FIX_CLAIM_EOF,      \* no EOF while the tail is claimed
    FIX_CLAIM_MARK,     \* those a claim turns away leave a mark, the end
                        \* of the claim wakes them
    FIX_NOSPACE,        \* those told "no room" who don't sleep leave a mark
    FIX_POLL_RECHECK,   \* the race breaker: poll() looks again after its mark
    FIX_SHORT_MARK,     \* a short count for lack of room leaves the mark
    FIX_SLOT,           \* a reservation leaves a slot per task that waits
    FIX_COUNT_TEE,      \* tee() counts from opipe_prep() to the two locks
    FIX_PAY,            \* owed wakeups are paid before a fault drops the lock
    FIX_PASS_ON,        \* an exclusive wakeup that isn't used is passed on
    FIX_WAS_EMPTY,      \* was_empty is looked at anew after every relock
    FIX_ROOM_CHECK,     \* the end of a reservation tells if the pipe has
                        \* room, not if slots were left over
    FIX_UNRESERVE_WAKE, \* giving back a reservation wakes a waiting resize
    FIX_SNAPSHOT,       \* opipe_prep() reads head and tail in one go
    FIX_MAX_FIRST,      \* pipe_writable() and poll()'s second look load
                        \* ->max_usage, then ->head_tail, smp_rmb() between
                        \* (pipe_is_full_lockless())
    FIX_NOFAULT_FIRST,  \* the design: a read copies without faults first
    NB_CLAIMED,         \* the design: an O_NONBLOCK read and a claimed tail
    SMALL_ONE_HOLD,     \* the design: a small write in one hold
    LOCK_FIFO,          \* the pipe lock goes to the tasks in the order they
                        \* got to it (mutex handoff, qspinlock), else to any
    OBS,                \* record the projection of every call in obs
    B2,                 \* the series only: pf-B2 of the performance work
    SLEEPLOCK,          \* a task with Role.hs may sleep with the pipe mutex
                        \* held at the end of a locked section (mainline and
                        \* the series: allocation, ->confirm(), ->release();
                        \* mainline also cond_resched()); FALSE for the design
    CLAIM_TURN,         \* the series only: the turn at a claimed tail for
                        \* the first who sleeps for it ("none"; "g1": the
                        \* tail is kept for it when a claim ends; "g2": when
                        \* the claimer's call ends)
    E1_MODE,            \* the series only: how a read() whose wait a signal
                        \* ended picks between restarting the call (the
                        \* handler runs, -ERESTARTNOINTR) and -ERESTARTSYS:
                        \* "none" never restarts; "empty" restarts if the
                        \* pipe holds data after the wait; "claimed" if
                        \* pipe_claimed() says so after the wait; "x" if the
                        \* last look of the wait found the tail claimed; "i"
                        \* (as implemented): a pending signal and data end
                        \* the wait, the read looks again under the lock and
                        \* restarts if the tail is claimed there
    SCHED,              \* count the pipe lock taken by a call between two
                        \* scheduling points (rnd), see WriteSched
    COND_RESCHED,       \* the series only: cond_resched() right after the
                        \* unlock of a write's fault round (r4)
    R5,                 \* the series only: ->confirm() without the pipe lock,
                        \* pipe_buf_try_confirm() under it
    R6,                 \* the series only: r6, nothing sleeps with the pipe
                        \* mutex held: a write takes pages under it only from
                        \* the pool and goes on without the lock when that is
                        \* dry, a ->release() that may sleep is done with the
                        \* lock dropped, F_SETPIPE_SZ and /dev/fuse allocate
                        \* without it, the vector of a splice() out of the
                        \* pipe grows without it, and such a splice() takes no
                        \* more than the pipe held when it found data
    POOL_DRY,           \* with R6, a write without the pages it needs under the
                        \* lock: "publish" what it added under this lock hold
                        \* and reserve room for the rest when the pool runs
                        \* dry (102d49454d35); "check" (1d8ea2b824be): the
                        \* pool's pages and its own are looked at before the
                        \* first buffer of a hold, and if they don't cover the
                        \* hold nothing goes in under it, the fault path takes
                        \* over; "fault" (8edfb2003359): a page comes from the
                        \* pool or from an allocation that doesn't sleep, and
                        \* one that fails sends the write the way of a fault
                        \* of the copy, wherever it happens
    EMPTY_EOF,          \* with R6: an empty pipe without writers is EOF for
                        \* read() whatever the claim count says, a signal ends
                        \* a wait on an empty pipe with -ERESTARTSYS and poll()
                        \* looks at the claim only for a pipe that isn't empty
                        \* (1d8ea2b824be); FALSE: the claim count is looked at
                        \* for an empty pipe too (102d49454d35)
    DROP_WAKE,          \* with R6, a release without the lock that leaves the
                        \* pipe empty and without writers, which is EOF: "eof"
                        \* wakes rd_wait and sends SIGIO after the unlock, before
                        \* the release (1d8ea2b824be); "gated" does so with the
                        \* lock held and only for a mark (claim_waiters), as
                        \* pipe_unclaim() does; "none" (102d49454d35)
    VEC,                \* with R6, what the vector of a splice() out of the
                        \* pipe is sized from without the lock: "maxu"
                        \* (->max_usage, 102d49454d35), "ring" (->ring_size,
                        \* 1d8ea2b824be)
    CLAIM_DROP,         \* with R6, the claim count across a release without
                        \* the lock inside a claimed batch: "keep" it, so that
                        \* it counts from a tail that moved on (102d49454d35);
                        \* "clamp" (1d8ea2b824be): keep it, and
                        \* pipe_shrink_wait() takes no more of it than the
                        \* pipe holds; "fit": set it to
                        \* what is left of the batch, which ends the claim
                        \* when nothing is left (pipe_unclaim() after the
                        \* relock writes 0 over whatever is there then)
    KILLABLE,           \* a wait for the pipe lock gives up when the task is
                        \* killed (mutex_lock_killable()); FALSE: it can't
                        \* fail, a spinlock
    DEFER,              \* the wakeups of claims, turns and reservations are
                        \* owed until the unlock and done after it
                        \* (pipe->wake_pending), SIGIO decided under the lock
    COALESCE,           \* with DEFER: an owed wakeup of rd_wait goes if the
                        \* same hold claimed the tail again; the mark
                        \* (claim_waiters) stays
    QUIET,              \* with DEFER: the same if the hold handed the tail
                        \* over to a task it wakes by name
    QUIET_SIG,          \* with QUIET: the SIGIO the unclaim decided goes too
                        \* (the prototype); FALSE: only the wakeup of rd_wait
    TARGET,             \* with DEFER: a hand-over wakes only claim_next, by
                        \* name, not all of rd_wait
    HOLD_BYTES,         \* a read copies at most this many units with the
                        \* lock held, the rest through claims; a hold with
                        \* room for more of a write than this copies none
                        \* of it with the lock held but reserves; 0: no bound
    HOLD_BUFS,          \* at most this many buffers per hold: a batch of a
                        \* splice() out of the pipe, a reservation, a tee()
                        \* call; pipe_tail_bytes() walks no further; 0: none
    SPIN,               \* the pipe lock is a spinlock, which the watch queue
                        \* posts with as well
    RDSIG,              \* with DEFER: SIGIO to the readers decided under the
                        \* lock when an unclaim owes its wakeup
                        \* (PIPE_WAKE_RDSIG); FALSE: the owed wakeup sends none
    RHEAD,              \* a call remembers the head when it first takes
                        \* something and takes no buffer past it (count rh);
                        \* F_SETPIPE_SZ keeps head and tail; FALSE: byte caps
                        \* (pipe_tail_bytes()) and a resize renumbers
    FEED_HANDBACK,      \* a feed (role "s") that released the buffer at the
                        \* tail with the lock dropped goes back to
                        \* splice_from_pipe_next(); FALSE: on at the tail
                        \* (3db2cd439e7e)
    HOLD_REL,           \* a feed walks at most this many buffers per hold,
                        \* then lets go of the lock once; 0: no bound
    SAW,                \* with DEFER: h.saw records what the witnesses look
                        \* for (a coalesced or quiet wakeup, a turn woken by
                        \* name, a mark kept by a coalesce that wakes later)
    FIFO_TURN,          \* with CLAIM_TURN, "unlock" or "site": every sleeper
                        \* for a claimed tail is in line (tq) in arrival
                        \* order, and the first in line gets the tail at the
                        \* unlock that ends a claim or turn ("unlock") or at
                        \* pipe_hand_over() ("site"); "none": one slot,
                        \* claim_next, for whoever asks first
    TURN_ENTRY,         \* with FIFO_TURN "unlock": the grant marks the wait
                        \* entry of the first in line done as it takes it out
                        \* of the line (WQ_FLAG_DONE), there is no
                        \* claim_next; HANDOFF is claimed for everybody and
                        \* a waiter looks at its own entry first
    REL_SLEEP,          \* a splice() from an SMC socket makes buffers whose
                        \* ->release() may sleep (sl); FALSE: no ->release()
                        \* sleeps
    END_DEFER,          \* with DEFER: the wakeups of pipe_end_reserve() are
                        \* owed until the unlock too
    TW,                 \* L.tw: a sleeper for a claimed tail that hasn't got
                        \* through or its turn yet, for TurnServed
    ASK_IN_WAIT,        \* with CLAIM_TURN: a sleeper that finds the tail
                        \* claimed and nobody's turn leaves its wait to ask
    ALONE               \* a task whose own environment steps all happen
                        \* (page faults, I/O, the start of its calls), while
                        \* those of the others may not; "none" for nobody

VARIABLES
    pc,     \* pc[t]: where task t is
    L,      \* L[t]: the locals of task t
    p,      \* the pipe
    q,      \* the wait queues rd_wait and wr_wait
    ev,     \* ev[t]: a wakeup hit the poll or epoll entry of t
    sg,     \* sg[t]: SIGIO was sent to t
    h,      \* history: units added, units taken, failed checks
    tog,    \* tog[t] flips with every step of t, see Fairness
    mq,     \* the tasks at a step that takes the pipe lock, in the order
            \* they got there (used with LOCK_FIFO)
    obs     \* obs[t]: what the calls of t returned to it, see ObsRec

vars == <<pc, L, p, q, ev, sg, h, tog, mq, obs>>

NoTask == "-"
Min(a, b) == IF a < b THEN a ELSE b
Max0(n) == IF n > 0 THEN n ELSE 0
Range(s) == {s[i] : i \in DOMAIN s}
CeilDiv(a, b) == (a + b - 1) \div b
PIPE_DEF_BUFFERS == 16

RECURSIVE Cat(_)
Cat(ss) == IF ss = <<>> THEN <<>> ELSE Head(ss) \o Cat(Tail(ss))

(***************************************************************************)
(* What a task does.                                                       *)
(*   k     "w" write(), "r" read(), "d" splice() out of the pipe,          *)
(*         "f" splice() into the pipe, "v" vmsplice(), "t" tee() into the *)
(*         pipe, "z" F_SETPIPE_SZ                                          *)
(*   n     units per call; for "z" the slots to resize to                  *)
(*   ops   calls; 0 for "r" and "d": until EOF; for every kind with loop   *)
(*         set: for ever                                                   *)
(*   nb    O_NONBLOCK / SPLICE_F_NONBLOCK                                  *)
(*   flt   "none", "slow": copies with the pipe locked may fault and the   *)
(*         copy without it gets the memory; "efault": it may not           *)
(*   ew    how a caller that doesn't block waits after -EAGAIN or a short *)
(*         count: "epoll" (EPOLLET, registered before), "poll" (poll()),   *)
(*         "sigio" (O_ASYNC), "pollfirst" (poll() before every call)       *)
(*   aw    a writer waits until what it wrote is read before it closes    *)
(*   src   the units the source of a splice into the pipe has             *)
(*   sock  the source is a socket with ->splice_read(): all the room       *)
(*   kill  the task may get a fatal signal                                 *)
(*   rb    a read that doesn't block blocks after this many -EAGAIN in a   *)
(*         call (io_uring: APOLL_MAX_RETRY poll arms, then io-wq); 0: never *)
(*   iou   woken, an EPOLLET wait issues the read again without looking at *)
(*         the mask (io_uring's oneshot poll arm)                          *)
(*   loop  the task never stops                                            *)
(***************************************************************************)
Kinds == {"w", "r", "d", "f", "v", "t", "z"}
RoleOK == \A t \in Tasks : Role[t].k \in Kinds

\* /dev/fuse takes from the read end; FIONREAD asks on a read end and
\* F_GETPIPE_SZ on a write end (either works in the kernel).
ReadEnd(t) == Role[t].k \in {"r", "d", "x", "n", "k", "s"}
WriteEnd(t) == Role[t].k \in {"w", "f", "v", "t", "z", "g", "y"}

\* A unit of data: who made it and its number, or just "x".
Unit(t, i) == IF Track THEN <<t, i>> ELSE "x"
Units(t, from, n) == [i \in 1..n |-> Unit(t, from + i)]

(***************************************************************************)
(* The pipe.  ring holds the buffers from the tail to the head, each the  *)
(* units it has, how many more units fit behind them in its page          *)
(* (PAGE_SIZE - offset - len) and PIPE_BUF_FLAG_CAN_MERGE.  max_usage      *)
(* plus reserved is the size of the pipe.                                 *)
(***************************************************************************)
\* k: a packet (PIPE_BUF_FLAG_PACKET, rows 1 and 30 of the coverage): a
\* write() of a task whose role has pkt (a write end opened O_DIRECT) makes
\* one packet per page, which nothing merges into, and a read() takes one
\* packet whole and ends, whatever of it didn't fit is gone.
\* ce (row 29): a page cache buffer whose ->confirm() fails, -EIO for the
\* reader that gets to it; it stays in the pipe.
\* wh (row 31): a notification of a watch queue, which a read takes whole
\* or not at all (PIPE_BUF_FLAG_WHOLE); ls: a notification was lost after
\* this one (PIPE_BUF_FLAG_LOSS).
\* cs: a page cache buffer whose folio isn't uptodate: ->confirm() waits for
\* the folio lock (page_cache_pipe_buf_confirm()), and a ce one then fails.
\* sl: a buffer whose ->release() may sleep (release_may_sleep, an SMC
\* socket's: lock_sock()), made by a splice() into the pipe whose role has
\* sm.
Buf(d, m) == [d |-> d, sp |-> PG - Len(d), m |-> m, k |-> FALSE, ce |-> FALSE, wh |-> FALSE,
              ls |-> FALSE, cs |-> FALSE, sl |-> FALSE, id |-> 0]
PBuf(d) == [d |-> d, sp |-> PG - Len(d), m |-> FALSE, k |-> TRUE, ce |-> FALSE, wh |-> FALSE,
            ls |-> FALSE, cs |-> FALSE, sl |-> FALSE, id |-> 0]
CBuf(d) == [d |-> d, sp |-> PG - Len(d), m |-> FALSE, k |-> FALSE, ce |-> TRUE, wh |-> FALSE,
            ls |-> FALSE, cs |-> TRUE, sl |-> FALSE, id |-> 0]
SBuf(d) == [d |-> d, sp |-> PG - Len(d), m |-> FALSE, k |-> FALSE, ce |-> FALSE, wh |-> FALSE,
            ls |-> FALSE, cs |-> TRUE, sl |-> FALSE, id |-> 0]
WBuf(d) == [d |-> d, sp |-> PG - Len(d), m |-> FALSE, k |-> FALSE, ce |-> FALSE, wh |-> TRUE,
            ls |-> FALSE, cs |-> FALSE, sl |-> FALSE, id |-> 0]
MBuf(d) == [Buf(d, FALSE) EXCEPT !.sl = TRUE]
ClearCs(r, n) == [i \in DOMAIN r |-> IF i <= n THEN [r[i] EXCEPT !.cs = FALSE] ELSE r[i]]
SetMin(S) == CHOOSE x \in S : \A y \in S : x <= y
Flat(r) == Cat([i \in DOMAIN r |-> r[i].d])

Empty(pp) == pp.ring = <<>>
Full(pp) == Len(pp.ring) >= pp.maxu
Room(pp) == IF Len(pp.ring) < pp.maxu THEN pp.maxu - Len(pp.ring) ELSE 0
\* pipe_writable(), pipe_readable() without the mark, see Readable*()
Writable(pp) == ~Full(pp) \/ pp.readers = 0
Readable(pp) == IF ~Empty(pp) THEN pp.clm = 0 /\ ~pp.ho ELSE pp.writers = 0
\* F_SETPIPE_SZ to n slots wouldn't be -EBUSY
ResizeOK(pp, n) == n >= Len(pp.ring) + pp.rsv

\* pipe_claimed() for everyone but the owner: a claimed tail gets the mark.
ClaimedMark(pp) ==
    IF pp.clm > 0 /\ FIX_CLAIM_MARK THEN [pp EXCEPT !.cw = TRUE] ELSE pp

\* The turn at a claimed tail (CLAIM_TURN, the series only): cnext is the
\* task that gets the tail next (pipe->claim_next), ho says the tail is kept
\* for it (pipe->claimed == PIPE_CLAIM_HANDOFF, which claims no buffers).
\* TURN_ENTRY: no cnext; gd holds the tasks whose wait entry the grant
\* marked done, and a task looks only at its own (Owns).
Owns(pp, t) == IF TURN_ENTRY THEN t \in pp.gd ELSE pp.cnext = t
\* pipe_claimed() as t sees it: a claim, or a tail kept for someone else;
\* with TURN_ENTRY a tail kept for anyone, t included.
ClaimedFor(pp, t) == pp.clm > 0 \/ (pp.ho /\ (TURN_ENTRY \/ pp.cnext # t))
ReadableFor(pp, t) == IF ~Empty(pp) THEN ~ClaimedFor(pp, t) ELSE pp.writers = 0
MarkFor(pp, t) == IF ClaimedFor(pp, t) /\ FIX_CLAIM_MARK THEN [pp EXCEPT !.cw = TRUE] ELSE pp
\* With ASK_IN_WAIT a sleeper also leaves its wait to ask for the turn
\* (none with FIFO_TURN: its entry stays queued).
TurnFree(pp) == FIFO_TURN = "none" /\ CLAIM_TURN # "none" /\ ASK_IN_WAIT /\ pp.clm > 0 /\ pp.cnext = NoTask
\* pipe_ask_turn(), right before the unlock of a sleep for a claimed tail.
\* FIFO_TURN: a turn entry at the end of the queue, once, which stays
\* queued across the retries of the call.
Ask(pp, t) ==
    IF FIFO_TURN # "none"
    THEN IF CLAIM_TURN # "none" /\ ClaimedFor(pp, t) /\ ~Owns(pp, t) /\ t \notin Range(pp.tq)
         THEN [pp EXCEPT !.tq = Append(@, t)] ELSE pp
    ELSE IF CLAIM_TURN # "none" /\ pp.clm > 0 /\ pp.cnext = NoTask
         THEN [pp EXCEPT !.cnext = t] ELSE pp
\* The entry of a task that stops waiting: it got through, or left.
Leave(pp, t) == IF FIFO_TURN # "none" THEN [pp EXCEPT !.tq = SelectSeq(@, LAMBDA x : x # t)] ELSE pp
\* In line: queued, or the turn is kept for it.
InLine(pp, t) == FIFO_TURN # "none" /\ (t \in Range(pp.tq) \/ (pp.ho /\ Owns(pp, t)))
\* TURN_ENTRY: a waiter whose own entry was marked done has the turn and
\* doesn't look at the claim (WQ_FLAG_DONE before pipe_claimed()).
TurnMine(pp, t) == TURN_ENTRY /\ Owns(pp, t)
LineOK(pp, t) == TurnMine(pp, t) \/ ~ClaimedFor(pp, t)
LineLook(pp, t) == IF TurnMine(pp, t) THEN pp ELSE MarkFor(pp, t)
\* What a sleep on rd_wait waits for: in line, that the tail isn't claimed
\* for it any more (pipe_wait_unclaimed()); else, with FIFO_TURN, data or no
\* writers (mainline's exclusive wait, which also wakes for claimed data);
\* with one slot, pipe_readable() or a free turn.
\* The look of such a sleep: pipe_readable() marks a claim only for a pipe
\* that isn't empty; in line, pipe_claimed() marks it whatever the pipe
\* holds (an empty pipe whose claim counts from a tail that moved on).
LineMark(pp, t) == IF TurnMine(pp, t) \/ (Empty(pp) /\ ~InLine(pp, t)) THEN pp ELSE MarkFor(pp, t)
RdWaitOK(pp, t) ==
    IF FIFO_TURN = "none" THEN ReadableFor(pp, t) \/ TurnFree(pp)
    ELSE IF InLine(pp, t) THEN LineOK(pp, t)
    ELSE ~Empty(pp) \/ pp.writers = 0
\* pipe_end_turn() of t, with the lock back after its wait, and the end of
\* pipe_drop_turn(): if the tail was kept for it, pipe_unclaim(), which
\* wakes and sends SIGIO to whoever left the mark.
\* The wakeup of pipe_unclaim() for those who left the mark, on pp as it is
\* right after the unclaim: SIGIO to the readers if pipe_readable() says so
\* there, not at the end of the hold (a hand-over or a claim may follow in
\* the same hold).  DEFER owes the wakeup (rdD) and the SIGIO (sigD).
\* "udata": the unclaim left data in the pipe, see SigioOnClaimEnd.
UnclW(pp) ==
    (IF DEFER THEN {"rdD"} \cup (IF RDSIG /\ Readable(pp) THEN {"sigD"} ELSE {})
     ELSE {"uncl1"} \cup (IF Readable(pp) THEN {"sigr"} ELSE {}))
    \cup (IF ~Empty(pp) THEN {"udata"} ELSE {})
Disown(pp, t) == IF TURN_ENTRY THEN [pp EXCEPT !.gd = @ \ {t}] ELSE [pp EXCEPT !.cnext = NoTask]
\* TURN_ENTRY: pipe_end_turn() sees its own entry marked done and calls
\* pipe_unclaim(), which writes over whatever claimed holds (GrantSane and
\* HandoffSane say that it is the tail kept for t).
EndTurn(pp, t) ==
    IF ~Owns(pp, t) THEN [p |-> pp, W |-> {}]
    ELSE IF TURN_ENTRY
    THEN LET pp1 == [Disown(pp, t) EXCEPT !.ho = FALSE, !.clm = 0, !.cown = NoTask, !.cw = FALSE]
         IN [p |-> pp1, W |-> IF pp.cw THEN UnclW(pp1) ELSE {}]
    ELSE IF pp.ho THEN LET pp1 == [Disown(pp, t) EXCEPT !.ho = FALSE, !.cw = FALSE]
                       IN [p |-> pp1, W |-> IF pp.cw THEN UnclW(pp1) ELSE {}]
    ELSE [p |-> Disown(pp, t), W |-> {}]
\* Keep the tail for cnext if nothing is claimed and the pipe has data:
\* when a claim ends ("g1", in pipe_unclaim()) or when a claimer's call
\* ends ("g2", pipe_hand_over()); wake_up_all(), no SIGIO.  DEFER owes the
\* wakeup, TARGET makes it one of cnext by name (turn).
\* FIFO_TURN "site": the first in line gets the tail, its entry goes;
\* "unlock" has no pipe_hand_over(), see Commit().
Grant(pp, when) ==
    IF FIFO_TURN = "unlock" THEN [p |-> pp, W |-> {}]
    ELSE IF FIFO_TURN = "site"
    THEN IF CLAIM_TURN = when /\ pp.tq # <<>> /\ pp.cnext = NoTask /\ pp.clm = 0 /\ ~pp.ho
            /\ ~Empty(pp)
         THEN LET u == Head(pp.tq)
              IN [p |-> [pp EXCEPT !.ho = TRUE, !.cnext = u, !.tq = Tail(@)],
                  W |-> IF ~DEFER THEN {"rdA"} ELSE IF TARGET THEN {"turn", "@" \o u} ELSE {"rdD"}]
         ELSE [p |-> pp, W |-> {}]
    ELSE IF CLAIM_TURN = when /\ pp.cnext # NoTask /\ pp.clm = 0 /\ ~pp.ho /\ ~Empty(pp)
    THEN [p |-> [pp EXCEPT !.ho = TRUE],
          \* "@" \o cnext: the task the hand-over named, see TurnMoved
          W |-> IF ~DEFER THEN {"rdA"} ELSE IF TARGET THEN {"turn", "@" \o pp.cnext} ELSE {"rdD"}]
    ELSE [p |-> pp, W |-> {}]
\* pipe_unclaim() once what was used is gone (pp, from EndClaim()): with
\* "g1" it keeps the tail for cnext, and the mark (cw0) stays for the end
\* of the turn; else it wakes those who left the mark (told).
Unclaim(cw0, pp, told) ==
    LET gr == Grant(pp, "g1")
    IN IF gr.W # {} THEN [p |-> [gr.p EXCEPT !.cw = cw0], W |-> gr.W]
       ELSE [p |-> pp, W |-> IF told THEN UnclW(pp) ELSE {}]

\* pipe_set_nospace(): room_nospace, and room_async if writers want SIGIO.
SetNospace(pp) ==
    IF FIX_NOSPACE THEN [pp EXCEPT !.nsp = TRUE, !.nas = @ \/ pp.fasw # {}]
    ELSE pp
\* The same for a short count for lack of room.
SetShort(pp) == IF FIX_SHORT_MARK THEN SetNospace(pp) ELSE pp

\* pipe_check_space(): clear the marks, wake if one was found or someone
\* waits for room, SIGIO only for room_async.
CheckSpace(pp) ==
    [p |-> [pp EXCEPT !.nsp = FALSE, !.nas = FALSE],
     wake |-> pp.nsp \/ pp.rw > 0, async |-> pp.nas]

\* pipe_read_made_room(): a reader took a buffer out of a full pipe.
MadeRoom(pp) ==
    IF pp.rsv = 0 THEN [p |-> pp, wake |-> TRUE]
    ELSE LET c == CheckSpace(pp) IN [p |-> c.p, wake |-> c.wake \/ c.async]

\* pipe_end_claim(): the owner drops the claim, was anyone turned away?
\* cflt: the owner may block (the design with NB_CLAIMED = "spin").
\* With CLAIM_DROP "fit" the claim may have ended during a release and a
\* tail kept for someone (PIPE_CLAIM_HANDOFF, the same field) is written
\* over too.
EndClaim(pp) ==
    [p |-> [pp EXCEPT !.clm = 0, !.cown = NoTask, !.cw = FALSE, !.cflt = FALSE,
                      !.ho = IF CLAIM_DROP = "fit" THEN FALSE ELSE @],
     told |-> pp.cw]

(***************************************************************************)
(* Wait queues.  ne: tasks asleep in a non-exclusive wait, ex: tasks       *)
(* asleep in an exclusive wait in the order they queued, pl: poll and      *)
(* epoll entries, which stay.  A wakeup removes the tasks it wakes         *)
(* (autoremove_wake_function()), they look at their condition again.       *)
(***************************************************************************)
Q0 == [ne |-> {}, ex |-> <<>>, pl |-> {}]
OnQ(Q, t) == t \in Q.ne \/ t \in Range(Q.ex)
Asleep(t) == OnQ(q.rd, t) \/ OnQ(q.wr, t)
AfterWake(Q, all) ==
    [Q EXCEPT !.ne = {}, !.ex = IF all \/ Q.ex = <<>> THEN <<>> ELSE Tail(Q.ex)]
Enq(qq, qn, t, ex) ==
    IF ex THEN [qq EXCEPT ![qn].ex = Append(@, t)]
    ELSE [qq EXCEPT ![qn].ne = @ \cup {t}]
DeqAll(qq, t) ==
    [n \in {"rd", "wr"} |->
        [qq[n] EXCEPT !.ne = @ \ {t}, !.ex = SelectSeq(@, LAMBDA x : x # t)]]

(***************************************************************************)
(* Wakeups, as a set of tags:                                              *)
(*   "rd1"/"wr1"  wake_up_interruptible{,_sync}_poll(): every non-         *)
(*                exclusive waiter and one exclusive one                  *)
(*   "rdA"/"wrA"  wake_up_all(), wake_up_interruptible_all()               *)
(*   "sigr"/"sigw" kill_fasync() of the readers / the writers             *)
(*   "uncl"       the wakeup of pipe_unclaim(): "rdA", and SIGIO to the    *)
(*                readers if the pipe is readable                          *)
(*   "uncl1"      the same with the SIGIO decided at the unclaim ("sigr")  *)
(*   "wr1D"/"sigwD"  "wr1" and kill_fasync() of the writers, owed until   *)
(*                the unlock (END_DEFER)                                   *)
(*   "rdD"/"wrD"/"sigD"  owed until the unlock (DEFER): "rdA", "wrA", and  *)
(*                SIGIO to the readers decided under the lock              *)
(*   "turn"       the next turn woken by name (TARGET), see Post           *)
(***************************************************************************)
\* FIFO_TURN: an entry in line has its own wake function, which does
\* nothing for a wakeup with a poll key ("rd1": data or room); only the
\* keyless wake_up_all()s wake it ("rdA", "rdD": a claim or turn that
\* ended without a hand-over, a reader or writer count that changed).  The
\* task the tail is kept for has no entry left and only gets the wakeup by
\* name.
Asleep2(pp, all) ==
    IF FIFO_TURN = "none" THEN {}
    ELSE (IF all THEN {} ELSE Range(pp.tq))
         \cup (IF TURN_ENTRY THEN pp.gd ELSE IF pp.ho THEN {pp.cnext} ELSE {})
Wakes(qq, evv, sgg, pp, W) ==
    LET rdA == "rdA" \in W \/ "uncl" \in W \/ "uncl1" \in W \/ "rdD" \in W
        rdH == rdA \/ "rd1" \in W
        wrA == "wrA" \in W \/ "wrD" \in W
        wrH == wrA \/ "wr1" \in W \/ "wr1D" \in W
        sigR == "sigr" \in W \/ "sigD" \in W \/ ("uncl" \in W /\ Readable(pp))
        sigW == "sigw" \in W \/ "sigwD" \in W
    IN [q  |-> [rd |-> IF rdH THEN [AfterWake(qq.rd, rdA) EXCEPT !.ne = qq.rd.ne \cap Asleep2(pp, rdA)]
                       ELSE qq.rd,
                wr |-> IF wrH THEN AfterWake(qq.wr, wrA) ELSE qq.wr],
        ev |-> [t \in Tasks |-> evv[t] \/ (rdH /\ t \in qq.rd.pl)
                                       \/ (wrH /\ t \in qq.wr.pl)],
        sg |-> [t \in Tasks |-> sgg[t] \/ (sigR /\ t \in pp.fasr)
                                       \/ (sigW /\ t \in pp.fasw)]]

\* pipe_unclaim() reads pipe_readable(), which marks a new claim.
UnclMark(pp, W) ==
    IF ("uncl" \in W \/ "uncl1" \in W) /\ ~Empty(pp) THEN ClaimedMark(pp) ELSE pp

(***************************************************************************)
(* Locals.  The same record for every task, unused fields stay as here.   *)
(* A write that faults: wm the merge units it copies first, wmg them once  *)
(* copied, wnp the pages it copies, wpg them once copied, werr the error   *)
(* of the copy, mrev: the merge bytes found no room and nothing went in.   *)
(***************************************************************************)
L0 == [op |-> 0, nx |-> 0, src |-> <<>>, opu |-> <<>>, len |-> 0,
       ret |-> 0, err |-> "", wem |-> FALSE, wn |-> FALSE, wwr |-> FALSE,
       flt |-> FALSE, ref |-> FALSE, mrg |-> 0, unc |-> 0,
       added |-> 0, split |-> FALSE, cnt |-> FALSE,
       wm |-> 0, wmg |-> <<>>, wnp |-> 0, wpg |-> <<>>, werr |-> "", mrev |-> FALSE,
       snap |-> <<>>, cpd |-> 0, rsv |-> 0, stg |-> <<>>, sav |-> 0,
       post |-> {}, after |-> "", nwk |-> FALSE, nsp |-> 0, io |-> 0,
       vp |-> <<>>, vmax |-> 0, retry |-> "",
       tu |-> -1, tm |-> -1, kill |-> FALSE, sig |-> FALSE, cebuf |-> FALSE, lf |-> FALSE,
       hr |-> FALSE, hrc |-> FALSE, wcl |-> FALSE, dnext |-> "", csbuf |-> FALSE, cff |-> FALSE,
       rnd |-> 0, nb |-> 0, zr |-> FALSE, xa |-> 0, dio |-> 0, sv |-> 0, wtask |-> NoTask,
       ta |-> FALSE, bs |-> FALSE, fr |-> 0, tries |-> 0, tw |-> FALSE, te |-> FALSE,
       rh |-> -1, rmax |-> -1,
       stk |-> <<>>, cpd0 |-> 0, got |-> <<>>]

\* Where an operation starts.
BeginPc(t) == CASE Role[t].k = "w" -> "w_begin"
                [] Role[t].k = "r" -> "r_begin"
                [] Role[t].k = "d" -> "d_begin"
                [] Role[t].k = "f" -> "f_begin"
                [] Role[t].k = "v" -> "v_begin"
                [] Role[t].k = "t" -> "t_begin"
                [] Role[t].k = "z" -> "z_begin"
                [] Role[t].k = "x" -> "x_begin"
                [] Role[t].k \in {"g", "n"} -> "q_begin"
                [] Role[t].k = "o" -> "o_begin"
                [] Role[t].k = "y" -> "y_begin"
                [] Role[t].k = "k" -> "k_begin"
                [] Role[t].k = "s" -> "s_begin"

Init ==
    /\ pc = [t \in Tasks |-> BeginPc(t)]
    /\ L = [t \in Tasks |-> L0]
    /\ p = [ring |-> <<>>, slots |-> Slots0, maxu |-> Slots0, rsv |-> 0,
            clm |-> 0, cown |-> NoTask, cw |-> FALSE, cflt |-> FALSE, nsp |-> FALSE,
            nas |-> FALSE, rw |-> 0, rsvw |-> FALSE, rc |-> 0, wc |-> 0, nl |-> FALSE,
            cnext |-> NoTask, ho |-> FALSE, tq |-> <<>>, lr |-> FALSE, nid |-> 0, gd |-> {},
            readers |-> Cardinality({t \in Tasks : ReadEnd(t)}),
            writers |-> Cardinality({t \in Tasks : WriteEnd(t)}),
            fasw |-> {t \in Tasks : WriteEnd(t) /\ Role[t].ew = "sigio"},
            fasr |-> {t \in Tasks : ReadEnd(t) /\ Role[t].ew = "sigio"}]
    \* EPOLL_CTL_ADD before anything happens, and the event it found on an
    \* empty pipe was consumed by a first epoll_wait().
    /\ q = [rd |-> [Q0 EXCEPT !.pl = {t \in Tasks : ReadEnd(t) /\ Role[t].ew = "epoll"}],
            wr |-> [Q0 EXCEPT !.pl = {t \in Tasks : WriteEnd(t) /\ Role[t].ew = "epoll"}]]
    /\ ev = [t \in Tasks |-> FALSE]
    /\ sg = [t \in Tasks |-> FALSE]
    /\ h = [ins |-> <<>>, con |-> <<>>, bad |-> {}, saw |-> {}]
    /\ tog = [t \in Tasks |-> 0]
    /\ mq = <<>>
    /\ obs = [t \in Tasks |-> [s |-> <<>>, f |-> {}]]

(***************************************************************************)
(* A locked section runs on a record s: the pipe, the locals of the task,  *)
(* wakeups done with the pipe locked, units added and taken, failed        *)
(* checks, and where the task goes next.  Wakeups done after the unlock    *)
(* go into s.l.post and are done by Post.                                  *)
(***************************************************************************)
S0(t) == [t |-> t, p |-> p, l |-> L[t], now |-> {}, app |-> <<>>,
          rem |-> <<>>, drop |-> <<>>, lossu |-> <<>>, bad |-> {}, nxt |-> pc[t]]

\* Go on to nxt with the pipe lock held (a mutex only).
Hold(s, nxt) == [s EXCEPT !.nxt = nxt]

\* Go to "post" for the wakeups after the unlock, then to after.
\* Non-fatal signals (row 28 of the coverage).  A task with Role.sig takes
\* signals whose handler doesn't ask for SA_RESTART.  Where the code looks
\* at signal_pending() with the pipe locked before it waits for room
\* (anon_pipe_write(), wait_for_space(), opipe_prep()), a pending signal
\* ends the call there: with what it has done, or -EINTR.  The waits for
\* data look at it in wait_event_interruptible*() (Wait); the waits that
\* return -ERESTARTNOINTR (pipe_wait_unclaimed(), pipe_wait_unreserved()) go
\* on as if nothing happened.
SigWaitPcs == {"w_wait", "f_wait", "v_wait", "t_wait"}
RestartPcs == {"z_wrs", "r_wcl"} \cup (IF CLAIM_TURN = "none" THEN {"z_wcl", "x_wcl"} ELSE {})
SigRet(w) == CASE w = "w_wait" -> "w_ret" [] w = "f_wait" -> "f_ret"
                [] w = "v_wait" -> "v_ret" [] OTHER -> "t_ret"
Unlock(s, W, after) ==
    IF after \in SigWaitPcs /\ s.l.sig
    THEN [s EXCEPT !.l.post = W, !.l.after = SigRet(after), !.nxt = "post",
                   !.l.err = IF s.l.ret > 0 THEN "" ELSE "EINTR",
                   !.p.rw = IF s.l.cnt THEN @ - 1 ELSE @, !.l.cnt = FALSE]
    ELSE [s EXCEPT !.l.post = W, !.l.after = after, !.nxt = "post"]

\* Rows 21 and 23 of the coverage: calls that only look at the pipe, with
\* it locked.  F_GETPIPE_SZ (kind "g") returns the size in slots: mainline
\* ->max_usage (pipe_fcntl(), fs/pipe.c:1467-1490 at 55b53566aca7), the
\* series pipe_slots(), ->max_usage plus what is reserved (fs/pipe.c:
\* 2143-2146 at 0d883480335a), passed in as slots.  FIONREAD (kind "n")
\* returns the bytes in all buffers from the tail to the head, claimed ones
\* included (pipe_ioctl(), fs/pipe.c:1377-1416 at 0d883480335a).
QLook(s, slots) ==
    Unlock([s EXCEPT !.l.ret = IF Role[s.t].k = "g" THEN slots
                               ELSE Len(Flat(s.p.ring))], {}, "q_ret")

\* The end of a sleep with the pipe mutex held (SLEEPLOCK): the unlock and
\* the wakeups of the section come after it.  It may never come in a layout
\* whose page faults may never end, as with lock_sock() of an SMC socket in
\* ->release() or an allocation that waits for reclaim.
MSleepEnd(t) ==
    /\ pc[t] = "hs"
    /\ pc' = [pc EXCEPT ![t] = "post"]
    /\ UNCHANGED <<L, p, q, ev, sg, h>>

\* Row 3 of the coverage: open() of a FIFO, fifo_open() (fs/pipe.c:1979-2104
\* at 0d883480335a; mainline's takes the mutex uninterruptibly, the series'
\* lock is killable).  A task of kind "o" opens the end Role.oe ("rd", "wr"
\* or "rdwr") of a FIFO that it doesn't hold yet: the counter of its end
\* (r_counter, w_counter) and the users go up and wake_up_partner() wakes
\* everybody on rd_wait.  A blocking O_RDONLY open with no writer and an
\* O_WRONLY open with no reader wait in wait_for_partner() for the other
\* counter to change; an O_WRONLY|O_NONBLOCK open with no reader fails with
\* -ENXIO; O_RDWR never waits.  Opened (L.ret = 1), the task holds its
\* end until it closes.
OpenedRd(t) == Role[t].k = "o" /\ Role[t].oe \in {"rd", "rdwr"} /\ L[t].ret = 1
OpenedWr(t) == Role[t].k = "o" /\ Role[t].oe \in {"wr", "rdwr"} /\ L[t].ret = 1
PartnerCnt(t) == IF Role[t].oe = "rd" THEN p.wc ELSE p.rc
OOpen(s) ==
    LET e == Role[s.t].oe
        rd == e \in {"rd", "rdwr"}
        wr == e \in {"wr", "rdwr"}
    IN IF e = "wr" /\ Role[s.t].nb /\ s.p.readers = 0
       THEN Unlock([s EXCEPT !.l.err = "ENXIO"], {}, "o_ret")
       ELSE LET pp == [s.p EXCEPT !.rc = @ + (IF rd THEN 1 ELSE 0),
                                  !.wc = @ + (IF wr THEN 1 ELSE 0),
                                  !.readers = @ + (IF rd THEN 1 ELSE 0),
                                  !.writers = @ + (IF wr THEN 1 ELSE 0)]
                wait == \/ e = "rd" /\ pp.writers = 0 /\ ~Role[s.t].nb
                        \/ e = "wr" /\ pp.readers = 0
            IN Unlock([s EXCEPT !.p = pp, !.l.ret = 1,
                                !.l.nsp = IF e = "rd" THEN pp.wc ELSE pp.rc],
                      {"rdA"}, IF wait THEN "o_wait" ELSE "o_ret")
\* A fatal signal in wait_for_partner(): the users go down again.
OIntr(t) ==
    /\ pc[t] = "o_intr"
    /\ LET pp == [p EXCEPT !.readers = @ - (IF OpenedRd(t) THEN 1 ELSE 0),
                           !.writers = @ - (IF OpenedWr(t) THEN 1 ELSE 0)]
       IN p' = pp
    /\ L' = [L EXCEPT ![t].ret = 0, ![t].err = "ERESTARTSYS"]
    /\ pc' = [pc EXCEPT ![t] = "o_ret"]
    /\ UNCHANGED <<q, ev, sg, h>>

\* Row 31 of the coverage: a watch queue.  A task of kind "y" posts
\* notifications into a pipe the way post_one_notification() does
\* (kernel/watch_queue.c, PIPE_BUF_FLAG_WHOLE at 138 and PIPE_BUF_FLAG_LOSS
\* at 156, the same at 55b53566aca7 and 0d883480335a), in mainline and the
\* series with the spinlock of rd_wait and not the pipe mutex: a
\* notification of Role.n units that a read takes whole, or, with the ring
\* full, nothing and the mark ls on the last buffer.  Who takes that buffer
\* out sets note_loss (p.nl, pipe_update_tail(), fs/pipe.c:284-285 at
\* 55b53566aca7, 633-634 at 0d883480335a), and a read that finds note_loss
\* at the top of its loop returns a loss record first (LossUnit, not data
\* of the pipe; -ENOBUFS without room for it, which a read of whole units
\* always has).  A notification that doesn't fit into the read is -ENOBUFS.
\* The poster holds the write end: readers see EOF when it is done.
LossUnit == <<"loss", 0>>
WQ == \E u \in Tasks : Role[u].k = "y"
YPost(s) ==
    IF Len(s.p.ring) >= s.p.slots
    THEN Unlock([s EXCEPT !.p.ring[Len(s.p.ring)].ls = TRUE, !.l.ret = 0, !.l.opu = <<>>],
                {}, "y_ret")
    ELSE LET d == [i \in 1..Role[s.t].n |-> Unit(s.t, s.l.nx + i)]
         IN Unlock([s EXCEPT !.p.ring = Append(@, WBuf(d)), !.app = @ \o d,
                             !.l.nx = @ + Role[s.t].n, !.l.ret = Role[s.t].n, !.l.opu = d],
                   {"rd1", "sigr"}, "y_ret")
\* The top of the loop of anon_pipe_read(): a loss to report first.
RLoss(s) ==
    IF s.l.len < 1 THEN [s EXCEPT !.l.err = IF s.l.ret = 0 THEN "ENOBUFS" ELSE @, !.l.len = 0]
    ELSE [s EXCEPT !.p.nl = FALSE, !.lossu = @ \o <<LossUnit>>, !.l.ret = @ + 1,
                   !.l.len = @ - 1]

\* The signal: it wakes the task from a wait in the kernel.
SigEnv(t) ==
    /\ Role[t].sig /\ ~L[t].sig /\ pc[t] \notin {"done", "fin"}
    /\ L' = [L EXCEPT ![t].sig = TRUE]
    /\ q' = DeqAll(q, t)
    /\ UNCHANGED <<pc, p, ev, sg, h>>
CanSig(t) == Role[t].sig /\ ~L[t].sig /\ pc[t] \notin {"done", "fin"}

\* SCHED: rnd after a lock step, see WriteSched.
FirstLockPcs == {"w_lock", "r_lock", "d_lock"}
RndNext(t, l) == IF SCHED /\ pc[t] \in FirstLockPcs THEN [l EXCEPT !.rnd = 0] ELSE l
\* A round: the pipe lock taken again after work without it (a fault
\* round of a write or read, a batch of a splice() out of the pipe).
RndUp(s) == IF SCHED THEN [s EXCEPT !.l.rnd = @ + 1] ELSE s
\* A write that fits goes in whole: nobody takes a part of it before the
\* rest is in.  A write() that adds units while some of its call were taken
\* out already, without having had to stop for room (split), was seen in
\* parts.
\* The same for a write that HOLD_BUFS splits although it fits (bs): it
\* goes in a round at a time, and a reader may take a part of it first.
BoundSeen(t, s) ==
    /\ Track /\ Role[t].k = "w" /\ s.app # <<>> /\ s.l.bs
    /\ \E i \in DOMAIN h.con : h.con[i] \in Range(s.l.opu)
WriteSeen(t, s) ==
    /\ Track /\ Role[t].k = "w" /\ s.app # <<>> /\ ~s.l.split
    /\ \E i \in DOMAIN h.con : h.con[i] \in Range(s.l.opu)
\* R6: a read that releases a buffer without the lock goes on with the head
\* it had before (RRelock() of the series): sv, the buffers that were
\* behind the released one, counts down as others take buffers out; a
\* resize starts the indices anew and then they never match (-1), nor do
\* they once more than those were taken out.
InRel(u) == pc[u] \in {"r_rel", "r_rellock"} \/ (pc[u] = "post" /\ L[u].after = "r_rel")
Resized(t, s) == Role[t].k = "z" /\ s.nxt = "post" /\ s.l.after = "z_ret" /\ s.l.err = ""
SvNext(u, t, s) ==
    IF (Resized(t, s) /\ ~RHEAD) \/ L[u].sv < 0 THEN -1
    ELSE LET n == L[u].sv - (IF ReadEnd(t) THEN Len(p.ring) - Len(s.p.ring) ELSE 0)
         IN IF n < 0 THEN -1 ELSE n
\* DEFER: the wakeups a hold owes are done after the unlock (Post); an owed
\* wakeup of rd_wait goes if the hold claimed the tail again (COALESCE) or
\* handed it over to a task it wakes by name (QUIET), and the mark stays
\* (__pipe_unlock_wake()).
DeferTags == {"rdD", "sigD", "wrD", "wr1D", "sigwD", "turn"}
Owed(s) ==
    LET d == s.now \cap DeferTags
        co == "rdD" \in d /\ COALESCE /\ s.p.clm > 0
        qu == "rdD" \in d /\ QUIET /\ s.p.ho /\ "turn" \in d
    IN [d |-> IF co \/ (qu /\ QUIET_SIG) THEN d \ {"rdD", "sigD"}
              ELSE IF qu THEN d \ {"rdD"} ELSE d,
        cw |-> co \/ qu,
        saw |-> (IF co THEN {"coalesce"} ELSE {}) \cup (IF qu THEN {"quiet"} ELSE {})]
\* An O_ASYNC reader whose last read() got -EAGAIN because the tail was
\* claimed (or kept for another) and that waits for SIGIO (L.ta, set in
\* ROut()).
WaitsForSigio(u) ==
    /\ u \in p.fasr /\ L[u].ta /\ L[u].err = "EAGAIN" /\ ~sg[u]
    /\ pc[u] \in {"post", "r_ret", "e_sig"}
\* A hold that ends a claim with data left at the unclaim ("udata") and
\* doesn't end with the tail claimed again sends SIGIO to the readers, now
\* or after the unlock, if one of them was turned away and waits for it.
SigioLost(t, s, now1, owd) ==
    /\ "udata" \in s.now /\ s.p.clm = 0
    /\ \E u \in Tasks \ {t} : WaitsForSigio(u)
    /\ ~({"sigr", "sigD"} \cap (now1 \cup owd \cup s.l.post) # {})
\* The task woken by name after the unlock is claim_next as the unlock finds
\* it (__pipe_unlock_wake() of the candidate takes it from there, where the
\* prototype kept the task pipe_hand_over() named): the two have to be the
\* same, nothing in between may change claim_next.
TurnMoved(s) == ~TURN_ENTRY /\ \E u \in Tasks : ("@" \o u) \in s.now /\ u # s.p.cnext
\* RHEAD.  Removed: the buffers a step of a consumer took out of the ring
\* (whole, from the tail).  Took: the step took units or claimed buffers.
Removed(t, s) == IF ReadEnd(t) THEN Max0(Len(p.ring) - Len(s.p.ring)) ELSE 0
\* The calls with a cap: read(), a splice() out of the pipe
\* (iter_file_splice_write(), splice_to_socket()), the generic splice and
\* vmsplice() to memory (the feed: splice_from_pipe_next()).
Capped(t) == Role[t].k \in {"r", "d", "s"}
Took(t, s) == s.rem # <<>> \/ s.lossu # <<>> \/ (s.p.clm > 0 /\ s.p.cown = t /\ ~(p.clm > 0 /\ p.cown = t))
\* When a call remembers the head: read() the first time it lets go of the
\* lock (a fault or a confirm on the way to the batch path, a sleeping
\* release, the copy of a loss record); the others while they have taken
\* nothing, so at their first take.
Remembers(t, s) ==
    IF Role[t].k = "r"
    THEN s.nxt = "post" /\ s.l.after \in {"r_fcopy", "r_rel", "r_lfault"}
    ELSE Took(t, s)
\* How many more buffers t may take in this hold: no limit before it took
\* anything (the head it remembers is the ring's now), else what its
\* remembered head leaves, less what it took in this hold already.
RhLeft(s) == IF ~RHEAD \/ s.l.rh < 0 THEN Len(s.p.ring) ELSE s.l.rh - Max0(Len(p.ring) - Len(s.p.ring))
\* The check, with Track: the id of the last buffer when the call first took
\* something (rmax); it takes nothing from a buffer with a larger id, that
\* is, from none that came after the head it remembered, and claims none
\* for a batch.  Buffers get their ids when they come in (Commit()), a
\* merge keeps the id.  A claim the call already held may count from a tail
\* that moved on while it releases a buffer without the lock (CLAIM_DROP
\* "keep" and "clamp"): that covers buffers it doesn't take, so only a
\* claim the step took or made bigger counts.
LastId(r) == IF r = <<>> THEN 0 ELSE r[Len(r)].id
Ids(r) == {r[i].id : i \in DOMAIN r}
TookFrom(s, x) ==
    \E i \in DOMAIN p.ring :
        /\ p.ring[i].id = x
        /\ \/ x \notin Ids(s.p.ring)
           \/ \E j \in DOMAIN s.p.ring : s.p.ring[j].id = x /\ Len(s.p.ring[j].d) < Len(p.ring[i].d)
CapOverrun(t, s) ==
    LET m == IF s.l.rmax >= 0 THEN s.l.rmax ELSE -1
    IN /\ RHEAD /\ Track /\ Capped(t) /\ m >= 0
       /\ \/ \E x \in Ids(p.ring) : x > m /\ TookFrom(s, x)
          \/ /\ s.p.clm > 0 /\ s.p.cown = t
             /\ ~(p.clm > 0 /\ p.cown = t /\ s.p.clm <= p.clm)
             /\ \E i \in 1..Min(s.p.clm, Len(s.p.ring)) : s.p.ring[i].id > m
\* The ids of the buffers a step added, in order from p.nid.
NewIds(pp) ==
    LET fresh == {i \in DOMAIN pp.ring : pp.ring[i].id = 0}
        rank(i) == Cardinality({j \in fresh : j <= i})
    IN IF ~(RHEAD /\ Track) THEN pp
       ELSE [pp EXCEPT !.ring = [i \in DOMAIN @ |-> IF i \in fresh
                                                    THEN [@[i] EXCEPT !.id = pp.nid + rank(i)]
                                                    ELSE @[i]],
                       !.nid = @ + Cardinality(fresh)]
\* FIFO_TURN: t is in line and takes the tail while others are in line
\* before it, after a claim or turn ended with data left and the whole line
\* was woken without a grant (lr): it isn't the first in line, the tail
\* isn't kept for it, it held no claim when the hold began, and it takes
\* units or claims.  A line woken for an empty pipe races for what comes
\* next, as today.
Overtakes(t, s) ==
    /\ FIFO_TURN # "none" /\ p.lr /\ t \in Range(p.tq) /\ Head(p.tq) # t
    /\ ~(p.ho /\ Owns(p, t)) /\ ~(p.clm > 0 /\ p.cown = t)
    /\ \/ s.rem # <<>> \/ s.lossu # <<>>
       \/ (s.p.clm > 0 /\ s.p.cown = t)
\* A hold that ends with a sleep for a claimed tail (pipe_wait_unclaimed(),
\* pipe_double_wait_unclaimed()): the turn entry stays where it is.  Any
\* other end takes it out: the tail was free, or the pipe empty, and a read
\* waits for data in mainline's exclusive wait without an entry.
LineWait(s, t) ==
    LET nx == IF s.nxt = "post" THEN s.l.after ELSE s.nxt
    IN \/ nx \in {"k_cwait", "z_wcl", "x_wcl"}
       \/ nx \in {"r_wait", "d_wait", "s_wait"} /\ ClaimedFor(s.p, t)
Commit(t, s) ==
    LET defer == DEFER /\ s.nxt = "post"
        ow == IF defer THEN Owed(s) ELSE [d |-> {}, cw |-> FALSE, saw |-> {}]
        now1 == IF defer THEN s.now \ DeferTags ELSE s.now
        pp0 == IF ow.cw THEN [s.p EXCEPT !.cw = TRUE] ELSE s.p
        pp1 == IF LineWait(s, t) THEN pp0 ELSE Leave(pp0, t)
        \* FIFO_TURN "unlock", __pipe_unlock_wake(): a claim or turn ended in
        \* this hold with a mark (the readers owed), the tail isn't claimed
        \* again, data is left and someone is in line: the first in line gets
        \* the tail and is woken by name, the others stay asleep (the mark
        \* stays), SIGIO stays
        grant == defer /\ FIFO_TURN = "unlock" /\ "rdD" \in ow.d /\ pp1.clm = 0 /\ ~pp1.ho
                 /\ ~Empty(pp1) /\ pp1.tq # <<>>
        who == IF grant THEN Head(pp1.tq) ELSE NoTask
        \* TURN_ENTRY: the entry is marked done as it leaves the line, and
        \* the task is kept in a local for the wakeup after the unlock
        pp == IF ~grant THEN pp1
              ELSE IF TURN_ENTRY THEN [pp1 EXCEPT !.gd = @ \cup {who}, !.ho = TRUE, !.tq = Tail(@),
                                                  !.cw = TRUE]
              ELSE [pp1 EXCEPT !.cnext = who, !.ho = TRUE, !.tq = Tail(@), !.cw = TRUE]
        owd == IF grant THEN (ow.d \ {"rdD"}) \cup {"turn"} ELSE ow.d
        \* the whole line woken although data is left and nothing claims it:
        \* they race (lr), until the tail is taken or the line is gone
        race == FIFO_TURN # "none" /\ "rdD" \in owd /\ pp.tq # <<>> /\ ~Empty(pp)
                /\ pp.clm = 0 /\ ~pp.ho
        lrn == IF race THEN TRUE
               ELSE pp.lr /\ pp.tq # <<>> /\ ~Empty(pp) /\ pp.clm = 0 /\ ~pp.ho
                    /\ s.rem = <<>> /\ s.lossu = <<>>
        wk == Wakes(q, ev, sg, pp, now1)
        rm == Removed(t, s)
        \* TW: a claim or turn ended in this step with nothing left in the
        \* pipe; those waiting in line race for new data now (te)
        emptied == ((p.clm > 0 /\ s.p.clm = 0) \/ (p.ho /\ ~s.p.ho)) /\ Empty(s.p)
        lt == RndNext(t, [s.l EXCEPT !.got = IF OBS THEN @ \o s.lossu \o s.rem ELSE @,
                                     !.post = @ \cup owd,
                                     !.wtask = IF "turn" \notin owd THEN @
                                               ELSE IF TURN_ENTRY THEN who ELSE pp.cnext,
                                     !.tw = IF ~TW THEN @ ELSE LineWait(s, t),
                                     !.te = IF TW /\ LineWait(s, t) THEN @ \/ (emptied /\ L[t].tw)
                                            ELSE FALSE,
                                     \* RHEAD: remember the head at the first take,
                                     \* then count down what goes out of the ring
                                     !.rh = IF ~RHEAD \/ ~Capped(t) THEN @
                                            ELSE IF @ < 0
                                                 THEN (IF Remembers(t, s) THEN Max0(Len(p.ring) - rm)
                                                       ELSE -1)
                                            ELSE Max0(@ - rm),
                                     !.rmax = IF ~(RHEAD /\ Track /\ Capped(t)) \/ @ >= 0 THEN @
                                              ELSE IF Remembers(t, s) THEN LastId(p.ring) ELSE -1])
        lu(u) == LET l0 == IF R6 /\ InRel(u) THEN [L[u] EXCEPT !.sv = SvNext(u, t, s)] ELSE L[u]
                     l1 == IF RHEAD /\ l0.rh >= 0 THEN [l0 EXCEPT !.rh = Max0(@ - rm)] ELSE l0
                 IN IF TW /\ emptied /\ l1.tw THEN [l1 EXCEPT !.te = TRUE] ELSE l1
    IN /\ p' = NewIds([UnclMark(pp, now1) EXCEPT !.lr = lrn])
       /\ L' = IF (R6 /\ \E u \in Tasks : u # t /\ InRel(u)) \/ RHEAD \/ TW
               THEN [u \in Tasks |-> IF u = t THEN lt ELSE lu(u)]
               ELSE [L EXCEPT ![t] = lt]
       \* a section that ends with the unlock may first sleep with the mutex
       \* held ("hs"), until the environment ends the sleep (MSleepEnd); r6
       \* has no such sleeps
       /\ \E hs \in (IF SLEEPLOCK /\ ~R6 /\ Role[t].hs /\ s.nxt = "post" THEN BOOLEAN ELSE {FALSE}) :
             pc' = [pc EXCEPT ![t] = IF hs THEN "hs" ELSE s.nxt]
       /\ q' = wk.q
       /\ ev' = wk.ev
       /\ sg' = wk.sg
       /\ h' = [h EXCEPT !.ins = IF Track THEN @ \o s.app ELSE @,
                         !.con = IF Track THEN @ \o s.rem \o s.drop ELSE @,
                         !.bad = @ \cup s.bad
                                   \cup (IF WriteSeen(t, s) THEN {"write-seen"} ELSE {})
                                   \cup (IF SigioLost(t, s, now1, ow.d) THEN {"sigio-lost"} ELSE {})
                                   \cup (IF TurnMoved(s) THEN {"turn-moved"} ELSE {})
                                   \cup (IF Overtakes(t, s) THEN {"turn-overtake"} ELSE {})
                                   \cup (IF CapOverrun(t, s) THEN {"cap-overrun"} ELSE {}),
                         !.saw = IF SAW THEN @ \cup ow.saw
                                             \cup (IF BoundSeen(t, s) THEN {"bseen"} ELSE {})
                                             \cup ({"capstop"} \cap s.now)
                                 ELSE @]

AddBuf(s, d, m) == [s EXCEPT !.p.ring = Append(@, IF s.l.cebuf THEN CBuf(d)
                                                 ELSE IF s.l.csbuf THEN SBuf(d)
                                                 ELSE IF Role[s.t].pkt THEN PBuf(d)
                                                 ELSE IF Role[s.t].sm /\ REL_SLEEP THEN MBuf(d)
                                                 ELSE Buf(d, m)),
                             !.app = @ \o d, !.l.cebuf = FALSE, !.l.csbuf = FALSE]
MergeLast(s, d) ==
    LET n == Len(s.p.ring)
    IN [s EXCEPT !.p.ring[n] = [@ EXCEPT !.d = @ \o d, !.sp = @ - Len(d)],
                 !.app = @ \o d]
\* Row 29: a write() whose role has nm may not get the first new page of a
\* call (anon_pipe_get_page(), fs/pipe.c:549-552 at 55b53566aca7, 1250-1253
\* at 0d883480335a): only a write that needs one, with room for it, after
\* the merge of its first len % PAGE_SIZE units into the last buffer, which
\* needs no page in mainline.  It returns what the merge wrote, or -ENOMEM.
NmMerge(s) ==
    LET r == s.p.ring
        n == Len(r)
        chars == Len(s.l.src) % PG
    IN chars > 0 /\ n > 0 /\ r[n].m /\ r[n].sp >= chars
NmNeedsPage(s) ==
    /\ s.p.readers > 0 /\ ~Full(s.p)
    /\ Len(s.l.src) > (IF NmMerge(s) THEN Len(s.l.src) % PG ELSE 0)
NmState(s) ==
    LET chars == Len(s.l.src) % PG
        s1 == IF NmMerge(s)
              THEN [MergeLast(s, SubSeq(s.l.src, 1, chars))
                       EXCEPT !.l.src = SubSeq(@, chars + 1, Len(@)), !.l.ret = @ + chars]
              ELSE s
    IN [s1 EXCEPT !.l.err = IF s1.l.ret = 0 THEN "ENOMEM" ELSE @]

(***************************************************************************)
(* read(): anon_pipe_read() and anon_pipe_read_fault().                    *)
(***************************************************************************)
\* The batch of pipe_copy_tail_fault(): from buffer i on, tot units.
\* BatchC: the batch of the base model and the series; stopc: it stops at
\* a buffer whose confirm would wait behind the first (r5's splice batches,
\* and the series before r5, which confirmed 2..n with the lock held).
RECURSIVE BatchC(_, _, _, _)
BatchC(r, tot, i, stopc) ==
    IF i > Len(r) \/ tot = 0 \/ i > PIPE_DEF_BUFFERS
       \/ (i > 1 /\ (r[i].k \/ r[i].wh \/ r[i].d = <<>> \/ (stopc /\ r[i].cs)))
    THEN <<>>
    ELSE LET k == Min(Len(r[i].d), tot)
         IN <<SubSeq(r[i].d, 1, k)>> \o (IF r[i].k \/ r[i].wh THEN <<>> ELSE BatchC(r, tot - k, i + 1, stopc))
RECURSIVE Batch(_, _, _)
\* A packet at the tail goes alone, a packet or an empty buffer behind the
\* first one ends the batch (pipe_copy_tail_fault(), fs/pipe.c:579-617 at
\* 0d883480335a).
Batch(r, tot, i) ==
    IF i > Len(r) \/ tot = 0 \/ i > PIPE_DEF_BUFFERS
       \/ (i > 1 /\ (r[i].k \/ r[i].wh \/ r[i].d = <<>> \/ r[i].ce))
    THEN <<>>
    ELSE LET k == Min(Len(r[i].d), tot)
         IN <<SubSeq(r[i].d, 1, k)>> \o (IF r[i].k \/ r[i].wh THEN <<>> ELSE Batch(r, tot - k, i + 1))

\* Take the units of segs out of the tail after a batch: they must be the
\* ones that were claimed.  Returns the pipe, the units, failed checks and
\* whether writers have to be woken.
RECURSIVE TakeSegs(_, _)
TakeSegs(pp, segs) ==
    IF segs = <<>> THEN [p |-> pp, units |-> <<>>, bad |-> {}, wake |-> FALSE, drop |-> <<>>,
                         pkt |-> FALSE]
    ELSE IF Empty(pp) THEN [p |-> pp, units |-> <<>>, bad |-> {"claim-gone"}, wake |-> FALSE,
                            drop |-> <<>>, pkt |-> FALSE]
    ELSE LET seg == Head(segs)
             buf == pp.ring[1]
             c == Min(Len(seg), Len(buf.d))
             taken == SubSeq(buf.d, 1, c)
             rest == SubSeq(buf.d, c + 1, Len(buf.d))
             gone == buf.k \/ rest = <<>>
             pp1 == [pp EXCEPT !.ring = IF gone THEN Tail(@)
                                        ELSE [@ EXCEPT ![1] = [@ EXCEPT !.d = rest]],
                               !.nl = @ \/ (gone /\ buf.ls)]
             mr == IF gone /\ Full(pp) THEN MadeRoom(pp1) ELSE [p |-> pp1, wake |-> FALSE]
             more == TakeSegs(mr.p, Tail(segs))
         IN [p |-> more.p, units |-> taken \o more.units,
             drop |-> (IF buf.k THEN rest ELSE <<>>) \o more.drop, pkt |-> buf.k \/ more.pkt,
             bad |-> (IF taken # seg THEN {"claim-mismatch"} ELSE {})
                     \cup (IF ~gone /\ Tail(segs) # <<>> THEN {"batch-left"} ELSE {})
                     \cup more.bad,
             wake |-> mr.wake \/ more.wake]

\* Take k units off the tail: whole buffers go, the last one may stay.
RECURSIVE DropUnits(_, _)
DropUnits(r, k) ==
    IF k = 0 \/ r = <<>> THEN r
    ELSE IF k >= Len(r[1].d) THEN DropUnits(Tail(r), k - Len(r[1].d))
    ELSE <<[r[1] EXCEPT !.d = SubSeq(@, k + 1, Len(@))]>> \o Tail(r)

\* How many buffers that frees.
RECURSIVE FreedBufs(_, _)
FreedBufs(r, k) ==
    IF k = 0 \/ r = <<>> THEN 0
    ELSE IF k >= Len(r[1].d) THEN 1 + FreedBufs(Tail(r), k - Len(r[1].d))
    ELSE 0

\* splice() out of the pipe to /dev/fuse (rows 11 and 14 of the coverage):
\* fuse_dev_splice_write(), fs/fuse/dev.c:1889-1975 at 55b53566aca7,
\* 1889-1982 at 0d883480335a.  With the pipe locked it takes len bytes out
\* of the pipe, or fails with -EINVAL if there are fewer, and it tells
\* nobody that it made room: no wakeup of the writers.  The series first
\* waits for a claim at the tail to go (pipe_wait_unclaimed(), -EAGAIN with
\* SPLICE_F_NONBLOCK); mainline has no claims.  The copy to the daemon
\* comes after the unlock and holds nothing of the pipe.  r6 allocates the
\* array of buffers before the lock, for what the pipe held then (xa); if
\* it holds more once the claim is gone, the array is allocated anew
\* without the lock, for what it holds now, and all of it happens again.
XTake(s) ==
    LET n == Role[s.t].n
    IN IF ClaimedFor(s.p, s.t)
       THEN IF Role[s.t].nb THEN Unlock([s EXCEPT !.l.err = "EAGAIN"], {}, "x_ret")
            ELSE Unlock([s EXCEPT !.p = Ask(MarkFor(@, s.t), s.t)], {}, "x_wcl")
       ELSE IF R6 /\ Len(s.p.ring) > s.l.xa
       THEN Unlock([s EXCEPT !.l.xa = Len(s.p.ring)], {}, "x_alloc")
       ELSE IF Len(Flat(s.p.ring)) < n THEN Unlock([s EXCEPT !.l.err = "EINVAL"], {}, "x_ret")
       ELSE Unlock([s EXCEPT !.p.ring = DropUnits(@, n),
                            !.rem = @ \o SubSeq(Flat(s.p.ring), 1, n), !.l.ret = n],
                   {}, "x_ret")

(***************************************************************************)
(* The actions.                                                            *)
(***************************************************************************)
At(t, l) == pc[t] = l
Go(t, l) == pc' = [pc EXCEPT ![t] = l]
Env(kind) == TRUE   \* a marker for the environment steps, see EnvStep()

\* The wakeups after an unlock.
\* "turn": wake_up_process() of the task whose turn it is.
RdAsleep(qq) == qq.rd.ne \cup Range(qq.rd.ex)
Post(t) ==
    /\ At(t, "post")
    /\ LET wk == Wakes(q, ev, sg, p, L[t].post)
           tk == "turn" \in L[t].post /\ L[t].wtask # NoTask
           q1 == IF tk THEN DeqAll(wk.q, L[t].wtask) ELSE wk.q
           woke == RdAsleep(q) \ RdAsleep(q1)
       IN /\ p' = UnclMark(p, L[t].post)
          /\ q' = q1
          /\ ev' = wk.ev /\ sg' = wk.sg
          /\ h' = IF SAW
                  THEN [h EXCEPT !.saw = @ \cup (IF tk /\ L[t].wtask \in woke THEN {"turn"} ELSE {})
                                          \cup (IF "rdD" \in L[t].post /\ "coalesce" \in h.saw
                                                /\ woke # {} THEN {"rewake"} ELSE {})]
                  ELSE h
    /\ L' = [L EXCEPT ![t].post = {}, ![t].wtask = NoTask]
    /\ Go(t, L[t].after)

\* prepare_to_wait_event() and the condition in one step: the task is on
\* the queue before it looks.  ok: the condition, pp: the pipe after the
\* look (pipe_claimed() leaves its mark).  A fatal signal ends the wait.
Wait(t, qn, ex, ok, pp, okpc, intrpc) ==
    /\ ~Asleep(t)
    /\ p' = pp
    /\ IF ok THEN Go(t, okpc) /\ UNCHANGED q
       ELSE IF L[t].kill THEN Go(t, intrpc) /\ UNCHANGED q
       ELSE IF L[t].sig /\ pc[t] \in RestartPcs THEN q' = Enq(q, qn, t, ex) /\ UNCHANGED pc
       ELSE IF L[t].sig THEN Go(t, intrpc) /\ UNCHANGED q
       ELSE q' = Enq(q, qn, t, ex) /\ UNCHANGED pc
    \* a wait that restarts the system call for a signal goes on: the
    \* handler has run and userspace sees nothing of it
    /\ L' = IF ~ok /\ ~L[t].kill /\ L[t].sig /\ pc[t] \in RestartPcs
             THEN [L EXCEPT ![t].sig = FALSE]
             \* E1_MODE "x", "claimed": what the last look of a read's wait found
             ELSE IF E1_MODE \in {"x", "claimed"} /\ ~ok /\ L[t].sig /\ pc[t] = "r_wait"
             THEN [L EXCEPT ![t].wcl = ~Empty(p)]
             \* SCHED: a sleep is a scheduling point
             ELSE IF SCHED /\ ~ok /\ ~L[t].kill /\ ~L[t].sig
             THEN [L EXCEPT ![t].rnd = 0]
             ELSE L
    /\ UNCHANGED <<ev, sg, h>>

\* wait_event*(pipe->wr_wait, pipe_writable(pipe)), whose return value
\* everybody ignores.  With Torn the two loads of pipe_writable() are two
\* steps: ->max_usage first with FIX_MAX_FIRST, as the smp_rmb() of
\* pipe_is_full_lockless() orders them, in either order without it.  The
\* task is on the queue before the first one.
LoadOrder == IF FIX_MAX_FIRST THEN {"m"} ELSE {"u", "m"}
RoomWait(t, ex, okpc) ==
    IF ~Torn THEN Wait(t, "wr", ex, Writable(p), p, okpc, okpc)
    ELSE /\ ~Asleep(t)
         /\ q' = Enq(q, "wr", t, ex)
         /\ \E which \in LoadOrder :
               L' = [L EXCEPT ![t].tu = IF which = "u" THEN Len(p.ring) ELSE -1,
                              ![t].tm = IF which = "m" THEN p.maxu ELSE -1]
         /\ Go(t, pc[t] \o "2")
         /\ UNCHANGED <<p, ev, sg, h>>

\* The second load and the decision.  Woken up meanwhile, it looks again.
RoomWait2(t, waitpc, okpc) ==
    LET u == IF L[t].tu >= 0 THEN L[t].tu ELSE Len(p.ring)
        m == IF L[t].tm >= 0 THEN L[t].tm ELSE p.maxu
        ok == u < m \/ p.readers = 0
    IN /\ L' = [L EXCEPT ![t].tu = -1, ![t].tm = -1]
       /\ IF ok \/ L[t].kill \/ L[t].sig THEN q' = DeqAll(q, t) /\ Go(t, okpc)
          ELSE UNCHANGED q /\ Go(t, waitpc)
       /\ UNCHANGED <<p, ev, sg, h>>

\* Close: pipe_fasync() off, eventpoll_release(), pipe_release().
Release(t) ==
    LET pp == [p EXCEPT !.readers = @ - (IF ReadEnd(t) \/ (OpenedRd(t)) THEN 1 ELSE 0),
                        !.writers = @ - (IF WriteEnd(t) \/ (OpenedWr(t)) THEN 1 ELSE 0),
                        !.fasw = @ \ {t}, !.fasr = @ \ {t}]
        wake == (pp.readers = 0) # (pp.writers = 0)
        qq == [q EXCEPT !.rd.pl = @ \ {t}, !.wr.pl = @ \ {t}]
        wk == Wakes(qq, ev, sg, pp, IF wake THEN {"rdA", "wrA", "sigr", "sigw"} ELSE {})
    IN /\ p' = pp /\ q' = wk.q /\ ev' = wk.ev /\ sg' = wk.sg

\* A fatal signal: it wakes the task out of an interruptible sleep.
Kill(t) ==
    /\ Role[t].kill /\ ~L[t].kill /\ pc[t] # "done"
    /\ L' = [L EXCEPT ![t].kill = TRUE]
    /\ q' = DeqAll(q, t)
    /\ UNCHANGED <<pc, p, ev, sg, h>>

\* Next operation, or the end.
More(t) == Role[t].loop \/ L[t].op < Role[t].ops
NextOp(t) == IF L[t].kill THEN "fin" ELSE BeginPc(t)

\* The checks of a write that returned: what it added is the first ret
\* units of what it was given, in one piece unless it had to stop for room.
WCheck(t) ==
    IF ~Track THEN {}
    ELSE LET mine == SelectSeq(h.ins, LAMBDA u : u \in Range(L[t].opu))
             pos == {i \in DOMAIN h.ins : h.ins[i] \in Range(L[t].opu)}
             n == IF L[t].ret > 0 THEN L[t].ret ELSE 0
             contig == pos = {} \/ \A i \in pos, j \in pos : \A k \in i..j : k \in pos
         IN (IF mine # SubSeq(L[t].opu, 1, n) THEN {"write-count"} ELSE {})
            \cup (IF ~L[t].split /\ ~contig THEN {"write-split"} ELSE {})

\* After -EAGAIN or a short count, how a caller that doesn't block waits.
EdgePc(t) == CASE Role[t].ew = "epoll" -> "e_wait"
               [] Role[t].ew = "poll" -> "e_poll"
               [] Role[t].ew = "pollfirst" -> "e_poll"
               [] Role[t].ew = "sigio" -> "e_sig"
               [] OTHER -> "fin"

Side(t) == IF ReadEnd(t) THEN "rd" ELSE "wr"
\* What poll() reports for the task's end: EPOLLIN/EPOLLHUP, EPOLLOUT/EPOLLERR.
\* pipe_poll() reports neither data nor EOF for a claimed tail; an empty
\* pipe is claimed only by a claim that counts from a tail that moved on
\* (R6), and pipe_readable() of the waits doesn't look at that (ReadableFor).
PollOK(t, pp) == IF ReadEnd(t) THEN ReadableFor(pp, t) /\ ((R6 /\ EMPTY_EOF) \/ ~ClaimedFor(pp, t))
                 ELSE Writable(pp)
\* pipe_claimed() in pipe_poll(), which leaves the mark; with EMPTY_EOF not
\* for an empty pipe.
PollMark(pp, t) == IF R6 /\ EMPTY_EOF /\ Empty(pp) THEN pp ELSE MarkFor(pp, t)

(***************************************************************************)
(* Properties.                                                             *)
(***************************************************************************)
RECURSIVE SumRsv(_)
SumRsv(S) == IF S = {} THEN 0
             ELSE LET x == CHOOSE x \in S : TRUE IN L[x].rsv + SumRsv(S \ {x})
TypeOK ==
    /\ \A t \in Tasks : pc[t] \in STRING
    /\ p.rw \in Nat /\ p.rsv \in Nat /\ p.clm \in Nat /\ p.maxu \in Nat

\* Every unit that went in is taken out once, in order, or still in.
Integrity == Track => h.con \o Flat(p.ring) = h.ins

\* The size of the pipe is what is usable plus what is reserved, and the
\* ring never holds more than what is usable.
Accounting ==
    /\ p.maxu + p.rsv = p.slots
    /\ Len(p.ring) <= p.maxu
    /\ p.rsv = SumRsv(Tasks)

\* room_waiters is the number of tasks counted in it.
RoomWaiters == p.rw = Cardinality({t \in Tasks : L[t].cnt})

\* A claim has an owner whose snapshot is what the tail holds.  With R6 a
\* claimer that releases a buffer without the lock has taken it out of the
\* ring already and the count stays: it counts from a tail that moved on,
\* so it may be more than the snapshot that is left, and more than the
\* buffers in the ring.
Claims ==
    /\ (p.clm = 0) <=> (p.cown = NoTask)
    /\ p.clm > 0 =>
         /\ IF R6 THEN Len(L[p.cown].snap) <= Len(p.ring) /\ Len(L[p.cown].snap) <= p.clm
            ELSE p.clm <= Len(p.ring)
         /\ Track => \A i \in 1..Len(L[p.cown].snap) :
                       SubSeq(p.ring[i].d, 1, Len(L[p.cown].snap[i])) = L[p.cown].snap[i]

\* A write that fits goes in whole: nothing of another writer ends up inside
\* it (write-split, checked when it returns) and nobody takes a part of it
\* before the rest is in (write-seen).
WholeWrite == {"write-seen", "write-split"} \cap h.bad = {}

\* NoBad but for a splice() out of the pipe that returns 0 with data in it.
NoOtherBad == h.bad \subseteq {"eof-with-data"}

\* No check inside a step failed: staged data that didn't fit, claimed
\* data that wasn't what the owner took out, EOF with data in the pipe, a
\* write whose count doesn't match what went in or that went in in pieces.
NoBad == h.bad = {}

\* Who sleeps and what for.
KernelWait(t) == Asleep(t) /\ pc[t] \notin {"w_wait2", "f_wait2", "v_wait2", "t_wait2"}
EdgeWait(t) == \/ pc[t] = "e_wait" /\ ~ev[t]
               \/ pc[t] = "e_psleep" /\ ~ev[t]
               \/ pc[t] = "e_sig" /\ ~sg[t]
Sleeping(t) == KernelWait(t) \/ EdgeWait(t)

\* The condition the sleep is for, as the task would see it now.
WaitFor(t) ==
    CASE pc[t] \in {"w_wait", "f_wait", "v_wait", "t_wait"} -> Writable(p)
      [] pc[t] \in {"r_wait", "d_wait", "k_iwait", "s_wait"} ->
            IF InLine(p, t) THEN LineOK(p, t) ELSE ReadableFor(p, t)
      [] pc[t] \in {"z_wcl", "r_wcl", "x_wcl", "k_cwait"} -> LineOK(p, t)
      [] pc[t] = "o_wait" -> PartnerCnt(t) # L[t].nsp
      [] pc[t] = "z_wrs" -> ~p.rsvw
      [] pc[t] \in {"e_wait", "e_psleep", "e_sig"} ->
            IF Role[t].k = "z" THEN ResizeOK(p, Role[t].n) ELSE PollOK(t, p)
      [] OTHER -> FALSE

\* Nobody sleeps on what is there for longer than it takes the others to
\* tell: not while someone else is in a page fault or in splice I/O, which
\* may take forever.
\* Free(t): t could take the pipe lock if it were woken up.  A task that
\* sleeps on what is there while someone holds the pipe mutex across a page
\* fault or I/O (mainline) isn't left asleep by a lost wakeup: woken, it
\* would wait for the mutex.  That wait shows in Done_<task> instead.
\* (TLC takes no operator as an argument in a temporal formula: each model
\* says NoLostWakeup == \A t \in Tasks : SleepsOn(t, LockFree(t)) ~> ...)
SleepsOn(t, free) == Sleeping(t) /\ WaitFor(t) /\ free

\* The task gets through all it does.
Done(t) == <>(pc[t] = "done")

\* The turn at a claimed tail belongs to a task that sleeps for that tail
\* or is about to end or drop it; a tail kept for someone has data and no
\* claim (CLAIM_TURN).
TurnPcs == {"r_wait", "r_relock", "r_intr", "d_wait", "d_wrelock", "s_wait", "s_wrelock", "z_wcl", "z_intr",
            "z_lock", "x_wcl", "x_intr", "x_lock", "tdrop", "k_cwait", "k_lock", "k_intr"}
\* Whose turn it is: claim_next, or with TURN_ENTRY the waiters whose
\* entry the grant marked done.
TurnOwners == IF TURN_ENTRY THEN p.gd ELSE {p.cnext} \ {NoTask}
TurnHeld ==
    \A u \in TurnOwners :
        pc[u] \in TurnPcs \/ (pc[u] \in {"post", "hs"} /\ L[u].after \in TurnPcs)
HandoffSane == p.ho => TurnOwners # {} /\ p.clm = 0 /\ ~Empty(p)
\* TURN_ENTRY: one waiter at most has the turn, only while the tail is kept
\* for it (HANDOFF), and nothing is left of claim_next.
GrantSane == TURN_ENTRY => /\ Cardinality(p.gd) <= 1 /\ (p.gd # {} => p.ho)
                          /\ p.cnext = NoTask
\* TURN_ENTRY: a tail kept for someone (HANDOFF) has a waiter whose entry
\* was marked done, and that waiter is awake or its wakeup by name is
\* still owed by the task that granted it.
TurnWakeOwed(u) == \E g \in Tasks : pc[g] \in {"post", "hs"} /\ "turn" \in L[g].post /\ L[g].wtask = u
HandoffBacked == TURN_ENTRY => (p.ho => \E u \in p.gd : ~Asleep(u) \/ TurnWakeOwed(u))
\* A hand-over grants the turn to the task that queued first.
Pos(sq, x) == CHOOSE i \in DOMAIN sq : sq[i] = x
TurnOrder ==
    [][\A t \in Tasks : (p'.ho /\ Owns(p', t) /\ ~(p.ho /\ Owns(p, t)))
                          => (FIFO_TURN # "none" =>
                                /\ t \in Range(p.tq)
                                /\ \A u \in Range(p'.tq) \cap Range(p.tq) : Pos(p.tq, t) < Pos(p.tq, u))]_vars
\* Every sleeper for a claimed tail gets through or gets its turn (TW).
\* The promise of turns in arrival order: a sleeper in line gets through,
\* gets its turn, or saw a claim or turn end with nothing left in the pipe
\* while it waited (te): then it races for the data that comes next, as
\* in mainline.  TurnServedAll asks for more, and fails for a claimer that
\* comes back for ever and empties the pipe each time.
TurnServed == \A t \in Tasks : L[t].tw ~> (~L[t].tw \/ L[t].te)
TurnServedAll == \A t \in Tasks : L[t].tw ~> ~L[t].tw
\* A read that is in a call ends it.  The same race for new data can keep
\* a read from it in every model: in line in the series, waiting for the
\* pipe mutex or for data in mainline.
InRead(t) == Role[t].k = "r" /\ pc[t] \notin {"r_begin", "r_ret", "fin", "done"}
ReadsEnd == \A t \in Tasks : InRead(t) ~> ~InRead(t)
\* FIFO_TURN: a sleeper for data while the pipe has data, claimed or not,
\* gets woken (and so in line or to the data); for layouts whose faults
\* and I/O end.
DataAsleep(t) == Asleep(t) /\ pc[t] \in {"r_wait", "d_wait", "s_wait", "k_iwait"}
                 /\ ~InLine(p, t) /\ ~Empty(p)
DataServed == \A t \in Tasks : DataAsleep(t) ~> ~DataAsleep(t)
\* Witnesses of the owed wakeups (DEFER, SAW): each has to fail.  A wakeup
\* of rd_wait that goes because the hold claimed the tail again, or handed
\* it over to a task woken by name; that task woken; and, after such a
\* coalesce, an owed wakeup of rd_wait that wakes a sleeper.
NeverCoalesce == "coalesce" \notin h.saw
NeverQuiet == "quiet" \notin h.saw
NeverTurnWake == "turn" \notin h.saw
NeverRewake == "rewake" \notin h.saw
\* RHEAD: a call stops at the head it remembered with data behind it
NeverCapStop == "capstop" \notin h.saw
\* FIFO_TURN: never a whole line woken while data is left and nothing claims
\* it (it has to fail for "site" after a turn holder that claims nothing)
NeverTurnRace == ~p.lr
\* Witnesses of HOLD_BUFS for a write that fits: it reserves fewer slots
\* than it has pages, and a reader takes a part of it before the rest is in.
NeverBoundSplit == \A t \in Tasks : ~L[t].bs
NeverBoundSeen == "bseen" \notin h.saw

\* E1: a read() gets -EINTR only from an empty pipe, where it decides: the
\* step after the interrupted wait ("empty", "claimed"), or the wait's last
\* look ("x", and mainline and the series, which never restart).
EintrStep(t) ==
    IF E1_MODE \in {"empty", "claimed"} THEN pc[t] = "r_intr" /\ L'[t].err = "EINTR"
    ELSE IF E1_MODE = "x" THEN pc[t] = "r_wait" /\ pc'[t] = "r_intr" /\ ~L[t].kill
                                /\ ~L'[t].wcl
    ELSE pc[t] = "r_wait" /\ pc'[t] = "r_intr" /\ ~L[t].kill
\* Also a read whose restart code becomes -EINTR (Role.rx, aio and io-wq),
\* and tee() and splice() between pipes in ipipe_prep() (role "k").
EintrOnlyEmpty ==
    [][\A t \in Tasks :
        \/ Role[t].k = "r" /\ (EintrStep(t) \/ (pc[t] \in {"r_lock", "r_relock"} /\ L'[t].err = "EINTR"))
        \/ Role[t].k = "k" /\ pc[t] = "k_ilock" /\ L'[t].err = "ERESTARTSYS" /\ ~L[t].kill
        => Empty(p)]_vars
\* The window of deciding on pipe_claimed() after the wait: its last look
\* found the tail claimed, the claim ended and left data, -EINTR.
NoEintrAfterClaim ==
    [][\A t \in Tasks : (pc[t] = "r_intr" /\ L[t].wcl /\ L'[t].err = "EINTR") => Empty(p)]_vars
\* What the E1 fix leaves: a handler ran while the read waited for a claim
\* (hrc), the claim took all the data and the read sleeps on.
NeverHandlerWait ==
    ~\E t \in Tasks : L[t].hrc /\ pc[t] = "r_wait" /\ Asleep(t) /\ Empty(p) /\ p.writers > 0
\* And a read restarted with data in the pipe that nobody had claimed (hr
\* without hrc): its wait ended on an empty pipe, the data came after.
NeverRestartUnclaimed == ~\E t \in Tasks : L[t].hr /\ ~L[t].hrc

\* Role "k": tee() and splice() from the pipe to another pipe, the
\* modelled pipe their input: link_pipe() and splice_pipe_to_pipe()
\* (fs/splice.c:2154-2252 at 0c469572ef00, 1795-1899 at 55b53566aca7),
\* ipipe_prep() (mainline's emptiness tests; before the fixes the series
\* waited for data nobody claimed), opipe_prep() and the double lock
\* (killable in the series), with the fixes pipe_double_wait_unclaimed()
\* (pipe.c:622-644 at 0c469572ef00): the claim wait with the turn, -ERESTARTNOINTR.
\* The output pipe always has room and a reader, and its lock blocks
\* nobody: one such task per layout, and only such tasks take both locks,
\* in the order of their addresses.  Role.mv: splice moves the buffers;
\* else tee links them and they stay (lossu: what it got, not taken).
KHas(pp, t) == ~Empty(pp) /\ (CLAIM_TURN # "none" \/ ~ClaimedFor(pp, t))
KIPrep(s) ==
    IF KHas(s.p, s.t) THEN Unlock(s, {}, "k_lock")
    ELSE IF s.l.sig \/ s.l.kill THEN Unlock([s EXCEPT !.l.err = "ERESTARTSYS"], {}, "k_intr")
    ELSE IF s.p.writers = 0 THEN Unlock(s, {}, "k_lock")
    ELSE IF Role[s.t].nb THEN Unlock([s EXCEPT !.l.err = "EAGAIN"], {}, "k_ret")
    ELSE Unlock([s EXCEPT !.p = IF Empty(@) THEN @ ELSE MarkFor(@, s.t)], {}, "k_iwait")
KLink(s) ==
    IF Empty(s.p) /\ s.p.writers = 0 THEN Unlock(s, {}, "k_ret")
    ELSE IF Empty(s.p) \/ ClaimedFor(s.p, s.t) THEN
        LET s0 == [s EXCEPT !.p = MarkFor(@, s.t)]
        IN IF s.l.ret > 0 \/ Role[s.t].nb
           THEN Unlock([s0 EXCEPT !.l.err = IF s.l.ret = 0 THEN "EAGAIN" ELSE @], {}, "k_ret")
           ELSE Unlock(s0, {}, "k_prep")
    ELSE LET n == Min(s.l.len, Len(Flat(s.p.ring)))
             d == SubSeq(Flat(s.p.ring), 1, n)
         IN IF Role[s.t].mv
            THEN Unlock([s EXCEPT !.p.ring = DropUnits(@, n), !.rem = @ \o d, !.l.ret = @ + n],
                        IF FreedBufs(s.p.ring, n) > 0 THEN {"wr1", "sigw"} ELSE {}, "k_ret")
            ELSE Unlock([s EXCEPT !.lossu = @ \o d, !.l.ret = @ + n], {}, "k_ret")
\* After the double lock: with the fixes, the claim wait first.
KLock(s) ==
    IF CLAIM_TURN # "none" /\ ~Role[s.t].nb /\ ClaimedFor(s.p, s.t)
    THEN Unlock([s EXCEPT !.p = Ask(MarkFor(@, s.t), s.t)], {}, "k_cwait")
    ELSE KLink(s)
K_Begin(t) ==
    /\ At(t, "k_begin") /\ Env("begin")
    /\ IF More(t) /\ ~L[t].kill
       THEN L' = [L EXCEPT ![t].op = IF Role[t].loop THEN @ ELSE @ + 1, ![t].err = "",
                           \* HOLD_BUFS: no more pages per call
                           ![t].len = IF HOLD_BUFS > 0 THEN Min(Role[t].n, HOLD_BUFS * PG)
                                      ELSE Role[t].n,
                           ![t].ret = 0, ![t].retry = "k_prep"]
            /\ Go(t, "k_prep")
       ELSE Go(t, "fin") /\ UNCHANGED L
    /\ UNCHANGED <<p, q, ev, sg, h>>
\* A signal in ipipe_prep(): -ERESTARTSYS (-EINTR, or a restart with Role.rs);
\* in the claim wait: -ERESTARTNOINTR, the call starts over.  A turn is
\* dropped first.
K_Intr(t) ==
    /\ At(t, "k_intr")
    /\ LET rsys == L[t].err = "ERESTARTSYS"
           rst == ~L[t].kill /\ (~rsys \/ Role[t].rs)
           nxt == IF rst THEN "k_prep" ELSE "k_ret"
           own == Owns(p, t)
       IN /\ L' = [L EXCEPT ![t].err = IF L[t].kill THEN "ERESTARTSYS" ELSE IF rst THEN ""
                                                         ELSE "EINTR",
                            ![t].sig = FALSE, ![t].dnext = IF own THEN nxt ELSE @,
                            ![t].tw = FALSE, ![t].te = FALSE]
          /\ Go(t, IF own THEN "tdrop" ELSE nxt)
          /\ p' = Leave(p, t)
    /\ UNCHANGED <<q, ev, sg, h>>
K_Ret(t) ==
    /\ At(t, "k_ret")
    /\ Go(t, IF L[t].kill THEN "fin" ELSE NextOp(t))
    /\ L' = [L EXCEPT ![t].got = <<>>, ![t].sig = FALSE, ![t].err = "", ![t].ret = 0]
    /\ UNCHANGED <<p, q, ev, sg, h>>
\* The steps of "k"; Cm the locked section of the model, free whether the
\* pipe lock can be had, killable whether its waits are (the series).
KTask(t, Cm(_, _), free, killable) ==
    \/ /\ At(t, "k_prep") /\ Go(t, IF KHas(p, t) THEN "k_lock" ELSE "k_ilock")
       /\ UNCHANGED <<L, p, q, ev, sg, h>>
    \/ /\ At(t, "k_ilock") /\ free
       /\ \/ /\ killable /\ L[t].kill
             /\ L' = [L EXCEPT ![t].err = "ERESTARTSYS"] /\ Go(t, "k_ret")
             /\ UNCHANGED <<p, q, ev, sg, h>>
          \/ Cm(t, KIPrep(S0(t)))
    \/ /\ At(t, "k_iwait")
       /\ Wait(t, "rd", FALSE, RdWaitOK(p, t),
               IF Empty(p) THEN p ELSE MarkFor(p, t), "k_ilock", "k_ilock")
    \/ /\ At(t, "k_lock") /\ free
       /\ \/ /\ killable /\ L[t].kill
             /\ L' = [L EXCEPT ![t].err = "ERESTARTSYS",
                               ![t].dnext = IF Owns(p, t) THEN "k_ret" ELSE @]
             /\ Go(t, IF Owns(p, t) THEN "tdrop" ELSE "k_ret")
             /\ UNCHANGED <<p, q, ev, sg, h>>
          \/ LET et == EndTurn(p, t) IN Cm(t, KLock([S0(t) EXCEPT !.p = et.p, !.now = et.W]))
    \/ /\ At(t, "k_cwait")
       /\ Wait(t, "rd", FALSE, LineOK(p, t) \/ TurnFree(p), LineLook(p, t), "k_lock", "k_intr")
    \/ K_Intr(t)
    \/ K_Ret(t)

\* A splice() out of the pipe fails a confirm only for the buffer at the
\* tail: what is in front of it is written first ("first").  The series
\* before r5 and mainline drop the whole batch instead ("last").
ConfFailAtTail ==
    [][\A t \in Tasks : (Role[t].k = "d" /\ ~L[t].cff /\ L'[t].cff) => (p.ring # <<>> /\ p.ring[1].ce)]_vars

\* Scheduling points (SCHED): rnd counts the rounds of a call since the
\* last scheduling point, a round being work done without the pipe lock
\* and the lock taken again (RndUp: a fault round of a write or a read, a
\* batch of a splice() out of the pipe).  A call starts after a return to
\* userspace (its first lock step), a sleep resets it (Wait()), and so
\* does the series' cond_resched() right after the unlock of a write's
\* fault round (COND_RESCHED, anon_pipe_write_fault() at ad60165a48a3).  A
\* lock that is free is no sleep, ->write_iter() is taken as none either.
\* Mainline holds the mutex across page faults and I/O: it has no rounds.
\* A write never does two rounds without scheduling in between.
WriteSched == \A t \in Tasks : Role[t].k = "w" => L[t].rnd <= 1
\* A read does at most one round per buffer of a ring (pipe_tail_bytes()
\* caps its batches), a splice() out of the pipe one per unit of a ring
\* (a short write takes out what it wrote, else the call ends): no call
\* takes more than a ring without scheduling.
ReadSched == \A t \in Tasks : Role[t].k = "r" => L[t].rnd <= Slots0
SpliceSched == \A t \in Tasks : Role[t].k = "d" => L[t].rnd <= Slots0 * PG

\* A signal is served: the task gets to where its handler runs, or where
\* it stops or freezes (Role.rs: one whose -ERESTARTSYS restarts the call).
SigServed == \A t \in Tasks : Role[t].sig => (L[t].sig ~> (~L[t].sig \/ pc[t] \in {"fin", "done"}))

\* An O_NONBLOCK read() gets -EAGAIN only from an empty pipe.
EagainStep(t) == Role[t].k = "r" /\ L'[t].err = "EAGAIN" /\ L[t].err # "EAGAIN"
NoEagainWithData == [][\A t \in Tasks : EagainStep(t) => Empty(p)]_vars

(***************************************************************************)
(* The observable projection.  obs[t].s: every call of t that returns a   *)
(* count to userspace appends it with its data: the units a read or a      *)
(* splice out of the pipe got, the units a write, a vmsplice() or a splice *)
(* into the pipe put in.  obs[t].f: the errors calls of t returned         *)
(* ("w!EAGAIN") and what epoll_wait(), poll() or SIGIO told it              *)
(* ("epoll:out"), as a set: a task may retry for as long as the others     *)
(* take, and a sequence of those would grow without end.  A call that is   *)
(* restarted (-ERESTARTSYS with SA_RESTART) or ended by a fatal signal     *)
(* returns nothing to userspace.  At the end of a layout obs together with *)
(* which tasks are done is what the diff of two models compares.          *)
(***************************************************************************)
ObsRec(t) ==
    [c |-> Role[t].k, r |-> L[t].ret,
     d |-> IF Role[t].k \in {"r", "d", "x", "k", "s"} THEN L[t].got
           ELSE SubSeq(L[t].opu, 1, Min(Max0(L[t].ret), Len(L[t].opu)))]
\* The environment steps of t that are fair: those of every task but the
\* ones in Unfair; with ALONE all of ALONE's but a kill, and every task's
\* start of a call, so that only someone else's page fault, I/O or source
\* can stall for ever, not a task that stops making calls.
FairEnv(t, K) ==
    {k \in K \ {"sig"} : (k \notin Unfair /\ (k # "msleep" \/ "fault" \notin Unfair))
                          \/ (t = ALONE /\ k # "kill")
                          \/ (ALONE # "none" /\ k = "begin")}

RetPcs == {"w_ret", "r_ret", "d_ret", "f_ret", "v_ret", "t_ret", "z_ret", "x_ret", "q_ret", "o_ret",
           "y_ret", "k_ret", "s_ret"}
\* What epoll_wait() (EPOLLET), poll() or SIGIO told a caller that doesn't
\* block when it goes back to its call: for a read end EPOLLIN or EPOLLHUP,
\* for a write end EPOLLOUT or EPOLLERR, as pipe_poll() sees the pipe then.
EdgePcs == {"e_wait", "e_mark", "e_mark2", "e_pmark", "e_pmark2", "e_pdone", "e_sig"}
PollFlag(t) ==
    Role[t].ew \o ":" \o (IF ReadEnd(t) THEN (IF p.writers = 0 THEN "hup" ELSE "in")
                         ELSE (IF p.readers = 0 THEN "err" ELSE "out"))
\* obs after a step of t that leaves one of the return points, or a wait
\* for an event, a poll() or SIGIO.
ObsNext(t) ==
    IF ~OBS THEN obs
    ELSE IF pc[t] \in RetPcs /\ pc'[t] # pc[t] /\ ~L[t].kill
            /\ L[t].err # "ERESTARTSYS"
         THEN IF L[t].err = ""
              THEN [obs EXCEPT ![t].s = Append(@, ObsRec(t))]
              ELSE [obs EXCEPT ![t].f = @ \cup {Role[t].k \o "!" \o L[t].err}]
    ELSE IF pc[t] \in EdgePcs /\ pc'[t] = L[t].retry
         THEN [obs EXCEPT ![t].f = @ \cup {PollFlag(t)}]
    ELSE obs

\* With LOCK_FIFO a task at a step that takes the pipe lock goes only when
\* it is first in mq; mq after a step of t: t leaves it when it moved on
\* and queues at the end when it got to such a step.
FirstAt(t, LP) == pc[t] \in LP => (~LOCK_FIFO \/ (mq # <<>> /\ Head(mq) = t))
MqNext(t, LP) ==
    LET m1 == IF pc'[t] # pc[t] THEN SelectSeq(mq, LAMBDA x : x # t) ELSE mq
    IN IF ~LOCK_FIFO THEN mq
       ELSE IF pc'[t] \in LP /\ t \notin Range(m1) THEN Append(m1, t) ELSE m1

=============================================================================
