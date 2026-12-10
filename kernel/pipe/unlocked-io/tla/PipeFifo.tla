------------------------------ MODULE PipeFifo ------------------------------
(***************************************************************************)
(* Pipe (kernel/pipe/unlocked-io, work.pipe.mutex.legible 0d5958ff9f4f)    *)
(* with a pipe lock that is taken in the order the tasks get to it.        *)
(*                                                                         *)
(* In Pipe every locked section is one step and the lock is never held     *)
(* between steps, so "free for whoever comes" means there: the tasks that  *)
(* stand at a locked step take it in any order.  Here a task that gets to  *)
(* a locked step queues in mq, and with FIFO only the first one queued may *)
(* take its step: the strictest order a mutex or a queued spinlock can     *)
(* give, nobody gets past anybody who got to the lock before.  The window  *)
(* between a wakeup and getting to the lock is not touched:                *)
(* pipe_writable() is looked at before the task gets to the lock, in       *)
(* RoomWait().                                                             *)
(***************************************************************************)
EXTENDS Pipe

CONSTANT FIFO
VARIABLE mq

\* The steps of Pipe that take the pipe lock: every action whose step is
\* Commit(), see TaskStep.
LockPcs == {"w_lock", "w_relock", "w_flock", "r_lock", "r_relock", "r_frelock",
            "d_lock", "d_wrelock", "d_relock", "f_lock", "f_wrelock", "f_link",
            "v_lock", "v_wrelock", "v_link", "t_plock", "t_wrelock", "t_lock", "z_lock"}

varsF == <<pc, L, p, q, ev, sg, h, tog, mq>>

\* With FIFO a task at a locked step goes only when it is first in the queue.
First(t) == pc[t] \in LockPcs => (~FIFO \/ (mq # <<>> /\ Head(mq) = t))

\* After a step of t: t leaves the queue when it moved on and queues at the
\* end when it got to a locked step.
MqAfter(t) ==
    LET m1 == IF pc'[t] # pc[t] THEN SelectSeq(mq, LAMBDA x : x # t) ELSE mq
    IN IF pc'[t] \in LockPcs /\ t \notin Range(m1) THEN Append(m1, t) ELSE m1

InitF == Init /\ mq = <<>>

NextF ==
    \/ \E t \in Tasks :
          /\ First(t)
          /\ TaskStep(t) \/ \E k \in EnvKinds : EnvStep(t, k)
          /\ tog' = [tog EXCEPT ![t] = IF Parity THEN 1 - @ ELSE @]
          /\ mq' = MqAfter(t)
    \/ Finished /\ UNCHANGED mq

SpecF == InitF /\ [][NextF]_varsF

\* The fairness of Pipe with the queue: a task at a locked step can step
\* when it is first.
CanStepF(t) == CanStep(t) /\ First(t)

FairnessF ==
    \A t \in Tasks :
        /\ []<>(~CanStepF(t)) \/ ([]<>(tog[t] = 0) /\ []<>(tog[t] = 1))
        /\ \A k \in EnvKinds \ Unfair : []<>(~CanEnv(t, k))

LiveSpecF == SpecF /\ FairnessF

CanStepFOK == \A t \in Tasks : CanStepF(t) <=> ENABLED (First(t) /\ TaskStep(t))

\* The queue holds the tasks at locked steps, each once.
MqOK == /\ Range(mq) = {t \in Tasks : pc[t] \in LockPcs}
        /\ Len(mq) = Cardinality(Range(mq))

\* Witnesses.
NeverQueuedBehind == Len(mq) < 2
\* A sleeper for room saw room and waits behind the splice at the lock.
NeverBehindSplice ==
    ~\E i, j \in DOMAIN mq : i < j /\ Role[mq[i]].k = "f" /\ Role[mq[j]].k \in {"w", "v", "t"}

=============================================================================
