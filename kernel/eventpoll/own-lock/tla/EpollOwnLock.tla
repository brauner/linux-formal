----------------------------- MODULE EpollOwnLock -----------------------------
(***************************************************************************)
(* The list of the epitems that watch a file with a lock of its own, on    *)
(* top of 4ee2c390d71c, at the level of ../../mainline/tla/EpollMain.tla   *)
(* and with its layouts and properties.                                    *)
(*                                                                         *)
(* struct epitems_head carries a spinlock that serializes every change of  *)
(* its list; epoll doesn't take file->f_lock at all.  The head lives as    *)
(* long as the file that points at it:                                     *)
(*   - an eventpoll file has its head in its struct eventpoll and f_ep     *)
(*     points at it from the start;                                        *)
(*   - any other file gets one from the first EPOLL_CTL_ADD, which         *)
(*     installs it in f_ep with a cmpxchg() and frees its own if another   *)
(*     ADD was quicker;                                                    *)
(*   - nobody changes f_ep again until __fput(): eventpoll_release_file()  *)
(*     empties the list, clears f_ep and frees the head.                   *)
(* Everybody who touches a head holds its file: EPOLL_CTL_ADD and DEL by   *)
(* fdget(), ep_remove() by epi_fget(), eventpoll_release_file() is         *)
(* __fput() itself, and a head on the reverse path check list has its file *)
(* pinned by list_file().  So a head is never freed under anybody, there   *)
(* is no dead head to recheck for, and unlist_file() only unlinks the head *)
(* from the check list.                                                    *)
(*                                                                         *)
(* Memory as in EpollMain: struct file SLAB_TYPESAFE_BY_RCU (any access to *)
(* a freed file is a bug), epitems_head kmem_cache_free() at once, struct  *)
(* epitem and struct eventpoll kfree_rcu().                                *)
(*                                                                         *)
(* Every lock, barrier and recheck is a switch, a FIX_ constant.           *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANTS
    Layout,             \* the name of the layout (see Layouts)
    MaxDepth,           \* how deep the RCU walks of the path checks go
    FIX_ATTACH_LOCK,    \* ep_attach_file() takes head->lock
    FIX_INSTALL,        \* ep_attach_file() installs its head with cmpxchg(), not a store
    FIX_REMOVE_LOCK,    \* ep_remove_file() takes head->lock
    FIX_RELEASE_LOCK,   \* eventpoll_release_file() takes head->lock to find the first epitem
    FIX_SENTINEL,       \* the check list ends in EP_UNACTIVE_PTR, not NULL (a1e9718b406b)
    FIX_LIST_PIN,       \* list_file() pins the file, unlist_file() drops it (8b7e8245e229)
    FIX_EPI_FGET,       \* ep_remove() pins the file with epi_fget() (a6dc643c6931); off: epi->dying
    FIX_EPI_RCU,        \* epitems are freed with kfree_rcu()
    FIX_EP_RCU,         \* struct eventpoll is freed with kfree_rcu() (07712db80857)
    FIX_RCU_READ,       \* the lockless walks run under rcu_read_lock()
    FIX_TEP_MTX,        \* ep_register_epitem() holds tep->mtx while it links into tep->refs
    TRACK_HIST          \* record the witnesses

NULL == "null"
END == "end"            \* EP_UNACTIVE_PTR
NoTask == "none"

(* ---- layouts ----------------------------------------------------------- *)

Add(e, f) == <<"add", e, f>>
Del(e, f) == <<"del", e, f>>
Close(f) == <<"close", f, f>>

\* eps: eventpoll files (an ep and its file share the name), plain: other files,
\* heads: the epitems_head slab, epis: the epitem slab (the first ones are the
\* epitems of init), init: <<ep, file>> registered at the start, ihead: the
\* heads of the plain files watched at the start, prog: what each task does
Lay(eps, plain, heads, epis, init, ihead, prog) ==
    [eps |-> eps, plain |-> plain, heads |-> heads, epis |-> epis,
     init |-> init, ihead |-> ihead, prog |-> prog]

Layouts == [
    \* two EPOLL_CTL_ADDs of one file: installing f_ep, the list changes
    two_add |-> Lay({"e1", "e2"}, {"f1"}, {"h1", "h2"}, <<"i1", "i2">>, <<>>, {},
                    ("A" :> <<Add("e1", "f1")>>) @@ ("B" :> <<Add("e2", "f1")>>)),
    \* an ADD and a DEL next to another DEL of the same file
    add_del |-> Lay({"e1", "e2"}, {"f1"}, {"h1", "h2", "h3"}, <<"i0", "i1">>,
                    <<<<"e2", "f1">>>>, {<<"f1", "h1">>},
                    ("A" :> <<Add("e1", "f1"), Del("e1", "f1")>>) @@ ("B" :> <<Del("e2", "f1")>>)),
    \* close() of a watched file next to close() of one watcher and a DEL by the other
    close_watched |-> Lay({"e1", "e2"}, {"f1"}, {"h1"}, <<"i1", "i2">>,
                    <<<<"e1", "f1">>, <<"e2", "f1">>>>, {<<"f1", "h1">>},
                    ("A" :> <<Close("f1")>>) @@ ("B" :> <<Close("e1")>>) @@ ("C" :> <<Del("e2", "f1")>>)),
    \* an eventpoll watched by another, both closed (a6dc643c6931)
    close_epoll |-> Lay({"e1", "e2"}, {}, {"h1"}, <<"i1">>, <<<<"e1", "e2">>>>, {},
                    ("A" :> <<Close("e1")>>) @@ ("B" :> <<Close("e2")>>)),
    \* ADD into a watched ep lists the new file; a DEL takes it out before
    \* the list is cleared (a1e9718b406b)
    listed_del |-> Lay({"e1", "e2"}, {"f1"}, {"h1", "h2"}, <<"i0", "i1">>,
                    <<<<"e2", "e1">>>>, {},
                    ("A" :> <<Add("e1", "f1")>>) @@ ("B" :> <<Del("e1", "f1")>>)),
    \* ADD of an ep: the loop check lists the files below it; close() and a
    \* DEL of such a file meanwhile (8b7e8245e229, a1e9718b406b)
    walk_close |-> Lay({"e1", "e2"}, {"f1"}, {"h1"}, <<"i0", "i1">>,
                    <<<<"e2", "f1">>>>, {<<"f1", "h1">>},
                    ("A" :> <<Add("e1", "e2")>>) @@ ("B" :> <<Close("f1")>>) @@ ("C" :> <<Del("e2", "f1")>>)),
    \* the upward walk of the loop check reads an ep that close() frees
    upward |-> Lay({"e1", "e2", "e3"}, {}, {"h1"}, <<"i0", "i1">>, <<<<"e2", "e1">>>>, {},
                    ("A" :> <<Add("e1", "e3")>>) @@ ("B" :> <<Close("e2")>>)),
    \* ADD into an unwatched ep without the full check, next to the ADD of
    \* that ep into another
    fast_add |-> Lay({"e1", "e2"}, {"f1"}, {"h1", "h2"}, <<"i1", "i2">>, <<>>, {},
                    ("A" :> <<Add("e1", "f1")>>) @@ ("B" :> <<Add("e2", "e1")>>)),
    \* the loop check reaches f1 twice, through e2 and through e3
    diamond |-> Lay({"e1", "e2", "e3"}, {"f1"}, {"h1"}, <<"i0", "i1", "i2", "i3">>,
                    <<<<"e2", "f1">>, <<"e2", "e3">>, <<"e3", "f1">>>>, {<<"f1", "h1">>},
                    ("A" :> <<Add("e1", "e2")>>)),
    \* the last watcher goes while the head is listed, and the file is added
    \* to another ep (a new head in mainline) before the list is cleared
    readd_listed |-> Lay({"e1", "e2", "e3"}, {"f1"}, {"h1", "h2", "h3"}, <<"i0", "i1", "i2">>,
                    <<<<"e2", "e1">>>>, {},
                    ("A" :> <<Add("e1", "f1")>>) @@
                    ("B" :> <<Del("e1", "f1"), Add("e3", "f1"), Del("e3", "f1")>>) @@
                    ("C" :> <<Close("f1")>>)),
    \* everything at once: an ep added into a watched ep while files below it
    \* go away, are added back, and the watcher closes
    big |-> Lay({"e1", "e2", "e3"}, {"f1", "f2"}, {"h1", "h2", "h3", "h4"},
                    <<"i0", "i1", "i2", "i3", "i4">>,
                    <<<<"e2", "f1">>, <<"e2", "f2">>, <<"e3", "e1">>>>, {<<"f1", "h1">>, <<"f2", "h2">>},
                    ("A" :> <<Add("e1", "e2")>>) @@ ("B" :> <<Del("e2", "f1"), Add("e2", "f1")>>) @@
                    ("C" :> <<Close("f2")>>) @@ ("D" :> <<Close("e3")>>)),
    \* every file closed at once, an ep watching the other and both a file
    close_all |-> Lay({"e1", "e2"}, {"f1"}, {"h1"}, <<"i0", "i1", "i2">>,
                    <<<<"e1", "f1">>, <<"e2", "f1">>, <<"e1", "e2">>>>, {<<"f1", "h1">>},
                    ("A" :> <<Close("e1")>>) @@ ("B" :> <<Close("e2")>>) @@ ("C" :> <<Close("f1")>>)),
    \* two full checks one after the other on epnested_mutex, the second
    \* listing a file a closing watcher is removed from, next to a DEL and
    \* close() of a file the first one listed
    wide |-> Lay({"e1", "e2", "e3"}, {"f1", "f2"}, {"h1", "h2", "h3", "h4"},
                    <<"i0", "i1", "i2", "i3", "i4">>,
                    <<<<"e2", "f1">>, <<"e3", "e2">>, <<"e1", "f2">>>>, {<<"f1", "h1">>, <<"f2", "h2">>},
                    ("A" :> <<Add("e1", "e2")>>) @@ ("B" :> <<Add("e2", "f2")>>) @@
                    ("C" :> <<Del("e2", "f1"), Close("f1")>>) @@ ("D" :> <<Close("e1")>>)),
    \* ADD and DEL over and over, with close() of the file
    churn |-> Lay({"e1", "e2"}, {"f1"}, {"h1", "h2", "h3", "h4"}, <<"i1", "i2", "i3">>, <<>>, {},
                    ("A" :> <<Add("e1", "f1"), Del("e1", "f1"), Add("e1", "f1")>>) @@
                    ("B" :> <<Add("e2", "f1"), Del("e2", "f1")>>) @@ ("C" :> <<Close("f1")>>))
]

L0 == Layouts[Layout]
Eps == L0.eps
Plain == L0.plain
Files == Eps \cup Plain
Heads == L0.heads
EpiSeq == L0.epis
EpiIds == {EpiSeq[k] : k \in 1..Len(EpiSeq)}
Init0 == L0.init
Prog == L0.prog
Tasks == DOMAIN Prog
Lists == Heads \cup Eps                 \* the list heads: epitems_head and ep->refs
IsEpoll(f) == f \in Eps
Term == IF FIX_SENTINEL THEN END ELSE NULL

IHead(f) == IF \E p \in L0.ihead : p[1] = f THEN (CHOOSE p \in L0.ihead : p[1] = f)[2] ELSE NULL
Watched0(f) == \E k \in 1..Len(Init0) : Init0[k][2] = f
ListOf0(k) == IF IsEpoll(Init0[k][2]) THEN Init0[k][2] ELSE IHead(Init0[k][2])
EpisOf0(e) == {EpiSeq[k] : k \in {j \in 1..Len(Init0) : Init0[j][1] = e}}

ASSUME /\ Eps \cap Plain = {} /\ Heads \cap Eps = {}
       /\ Len(EpiSeq) >= Len(Init0)
       /\ \A f \in Plain : Watched0(f) => IHead(f) \in Heads

(* ---- state --------------------------------------------------------------- *)

VARIABLES
    file,   \* [Files -> [st: live|dying|freed, ref, fd, fep]]: f_ref, the descriptor, f_ep
    head,   \* [Heads -> [st: free|live|freed, next, file]]: epitems_head
    lst,    \* [Lists -> [items, mut, lock]]: the epitems on a list, the tasks changing
            \* it, head->lock (its holder)
    ep,     \* [Eps -> [st: live|rcu|freed, ref, mtx, tree]]: refcount, ep->mtx, the rbtree
    epi,    \* [EpiIds -> [st: free|live|rcu|freed, ep, file, dying]]
    gpw,    \* [EpiIds \cup Eps -> SUBSET Tasks]: readers an RCU-freed object waits for
    nested, \* epnested_mutex: its holder
    rcu,    \* [Tasks -> BOOLEAN]: in an RCU read-side section
    pc,     \* [Tasks -> label]
    reg,    \* [Tasks -> registers]
    bad,    \* what went wrong (see the properties)
    hist    \* witnesses

vars == <<file, head, lst, ep, epi, gpw, nested, rcu, pc, reg, bad, hist>>

Reg0 == [ip |-> 1, e |-> NULL, f |-> NULL, full |-> FALSE,
         i |-> NULL, ee |-> NULL, ff |-> NULL, h |-> NULL, single |-> FALSE,
         tofree |-> NULL, pin |-> NULL, rm |-> NULL, rf |-> NULL, at |-> NULL,
         ctx |-> NULL, cur |-> NULL, nxt |-> NULL, pf |-> NULL,
         wl |-> {}, stack |-> <<>>, visited |-> {}, todo |-> {}, owe |-> {}, fp |-> NULL]

Init ==
    /\ file = [f \in Files |->
                 [st |-> "live", ref |-> 1, fd |-> TRUE,
                  fep |-> IF IsEpoll(f) THEN f ELSE IHead(f)]]
    /\ head = [h \in Heads |->
                 [st |-> IF \E p \in L0.ihead : p[2] = h THEN "live" ELSE "free",
                  next |-> NULL, file |-> NULL]]
    /\ lst = [l \in Lists |-> [items |-> {EpiSeq[k] : k \in {j \in 1..Len(Init0) : ListOf0(j) = l}},
                               mut |-> {}, lock |-> NoTask]]
    /\ ep = [e \in Eps |-> [st |-> "live", ref |-> 1 + Cardinality(EpisOf0(e)),
                            mtx |-> NoTask, tree |-> EpisOf0(e)]]
    /\ epi = [i \in EpiIds |->
                 IF \E k \in 1..Len(Init0) : EpiSeq[k] = i
                 THEN LET k == CHOOSE k \in 1..Len(Init0) : EpiSeq[k] = i IN
                      [st |-> "live", ep |-> Init0[k][1], file |-> Init0[k][2], dying |-> FALSE]
                 ELSE [st |-> "free", ep |-> NULL, file |-> NULL, dying |-> FALSE]]
    /\ gpw = [x \in EpiIds \cup Eps |-> {}]
    /\ nested = NoTask
    /\ rcu = [t \in Tasks |-> FALSE]
    /\ pc = [t \in Tasks |-> "next"]
    /\ reg = [t \in Tasks |-> Reg0]
    /\ bad = {}
    /\ hist = {}

(* ---- memory ------------------------------------------------------------- *)

OkF(f) == file[f].st # "freed"
OkH(h) == head[h].st = "live"
OkE(e, t) == ep[e].st = "live" \/ (ep[e].st = "rcu" /\ t \in gpw[e])
OkI(i, t) == epi[i].st = "live" \/ (epi[i].st = "rcu" /\ t \in gpw[i])

\* the accesses of one step by t: files F, lists L (heads or eps), epitems I
Acc(t, F, L, I) ==
       {"uaf_file" : x \in {y \in F \cap Files : ~OkF(y)}}
    \cup {"uaf_head" : x \in {y \in L \cap Heads : ~OkH(y)}}
    \cup {"uaf_ep" : x \in {y \in L \cap Eps : ~OkE(y, t)}}
    \cup {"uaf_epi" : x \in {y \in I \cap EpiIds : ~OkI(y, t)}}

Readers == {u \in Tasks : rcu[u]}
Hist(s) == IF TRACK_HIST THEN hist \cup s ELSE hist

\* kmem_cache_free() of a head; freeing a head that isn't live is caught by Acc
FreeHead(hd, h) == IF h = NULL THEN hd ELSE [hd EXCEPT ![h].st = "freed"]

\* fput() of the files in S: the ones whose last reference goes are dying and
\* their __fput() is owed by the task
PutFiles(fl, S) == [x \in Files |-> IF x \in S
                       THEN [fl[x] EXCEPT !.ref = @ - 1, !.st = IF fl[x].ref = 1 THEN "dying" ELSE @]
                       ELSE fl[x]]
Last(fl, S) == {x \in S : fl[x].ref = 1}

RcuOn(t) == IF FIX_RCU_READ THEN [rcu EXCEPT ![t] = TRUE] ELSE rcu
RcuOff(t) == /\ rcu' = [rcu EXCEPT ![t] = FALSE]
             /\ gpw' = [x \in DOMAIN gpw |-> gpw[x] \ {t}]

EpiGone == IF FIX_EPI_RCU THEN "rcu" ELSE "freed"
EpGone == IF FIX_EP_RCU THEN "rcu" ELSE "freed"

Goto(t, l) == pc' = [pc EXCEPT ![t] = l]

(* ---- the tasks ------------------------------------------------------------ *)

\* the next owed __fput(), or the next syscall of the program
Dispatch(t) ==
    /\ pc[t] = "next"
    /\ LET r == reg[t] IN
       IF r.owe # {} THEN
          LET f == CHOOSE x \in r.owe : TRUE IN
          /\ reg' = [reg EXCEPT ![t] = [Reg0 EXCEPT !.ip = r.ip, !.owe = r.owe \ {f}, !.fp = f]]
          /\ Goto(t, "fp_er0")
       ELSE IF r.ip > Len(Prog[t]) THEN
          /\ Goto(t, "done")
          /\ UNCHANGED reg
       ELSE
          LET op == Prog[t][r.ip] IN
          /\ reg' = [reg EXCEPT ![t] = [Reg0 EXCEPT !.ip = r.ip + 1, !.owe = r.owe, !.e = op[2], !.f = op[3]]]
          /\ Goto(t, CASE op[1] = "add" -> "ad_get" [] op[1] = "del" -> "dl_get" [] OTHER -> "cz")
    /\ UNCHANGED <<file, head, lst, ep, epi, gpw, nested, rcu, bad, hist>>

\* close(): the descriptor's reference goes
CloseFd(t) ==
    /\ pc[t] = "cz"
    /\ LET f == reg[t].f IN
       IF file[f].fd
       THEN /\ file' = [PutFiles(file, {f}) EXCEPT ![f].fd = FALSE]
            /\ reg' = [reg EXCEPT ![t].owe = @ \cup Last(file, {f})]
       ELSE UNCHANGED <<file, reg>>
    /\ Goto(t, "next")
    /\ UNCHANGED <<head, lst, ep, epi, gpw, nested, rcu, bad, hist>>

\* ---- EPOLL_CTL_ADD: do_epoll_ctl_file() ----

\* fdget() of the epoll file and of the target
AdGet(t) ==
    /\ pc[t] = "ad_get"
    /\ LET e == reg[t].e  f == reg[t].f IN
       IF file[e].fd /\ file[f].fd
       THEN /\ file' = [file EXCEPT ![e].ref = @ + 1, ![f].ref = @ + 1]
            /\ Goto(t, "ad_lock")
       ELSE /\ UNCHANGED file
            /\ Goto(t, "next")
    /\ UNCHANGED <<head, lst, ep, epi, gpw, nested, rcu, reg, bad, hist>>

\* ep_ctl_lock(): ep->mtx, then the full check if ep is watched (its own
\* head's list isn't empty) or the target is an eventpoll (ep->gen ==
\* loop_check_gen is left out)
AdLock(t) ==
    /\ pc[t] = "ad_lock"
    /\ LET e == reg[t].e  f == reg[t].f
           full == lst[e].items # {} \/ IsEpoll(f) IN
       /\ ep[e].mtx = NoTask
       /\ bad' = bad \cup Acc(t, {e}, {e}, {})
       /\ IF full
          THEN /\ reg' = [reg EXCEPT ![t].full = TRUE]
               /\ Goto(t, "ad_nest")
               /\ UNCHANGED ep
          ELSE /\ ep' = [ep EXCEPT ![e].mtx = t]
               /\ Goto(t, "ad_find")
               /\ UNCHANGED reg
    /\ UNCHANGED <<file, head, lst, epi, gpw, nested, rcu, hist>>

\* epnested_mutex; ep_loop_check() if the target is an eventpoll
AdNest(t) ==
    /\ pc[t] = "ad_nest"
    /\ nested = NoTask
    /\ nested' = t
    /\ LET f == reg[t].f IN
       /\ reg' = [reg EXCEPT ![t].ctx = Term,
                             ![t].stack = IF IsEpoll(f) THEN <<[ep |-> f, in |-> FALSE, todo |-> {}]>> ELSE <<>>]
       /\ Goto(t, IF IsEpoll(f) THEN "lc" ELSE "ad_relock")
    /\ UNCHANGED <<file, head, lst, ep, epi, gpw, rcu, bad, hist>>

\* list_file(): the new file and head functions, the new check list, the accesses
ListFile(t, g, ctx) ==
    LET h == file[g].fep
        none == [file |-> file, head |-> head, ctx |-> ctx, bad |-> Acc(t, {g}, {h}, {}), hist |-> {}] IN
    IF h \notin Heads THEN [none EXCEPT !.bad = @ \cup {"list_nohead"}]
    ELSE IF head[h].next # NULL THEN none
    ELSE IF FIX_LIST_PIN /\ file[g].ref = 0 THEN [none EXCEPT !.hist = {"list_skip_dying"}]
    ELSE [file |-> IF FIX_LIST_PIN THEN [file EXCEPT ![g].ref = @ + 1] ELSE file,
          head |-> [head EXCEPT ![h].next = ctx, ![h].file = IF FIX_LIST_PIN THEN g ELSE NULL],
          ctx |-> h, bad |-> Acc(t, {g}, {h}, {}), hist |-> {"listed"}]

\* ep_loop_check_proc(): walk down from the target under each ep->mtx,
\* list the files that are not eventpolls
Lc(t) ==
    /\ pc[t] = "lc"
    /\ LET r == reg[t]
           n == Len(r.stack)
           fr == r.stack[n] IN
       IF ~fr.in THEN
          IF fr.ep \in r.visited
          THEN /\ reg' = [reg EXCEPT ![t].stack = SubSeq(@, 1, n - 1)]
               /\ Goto(t, IF n = 1 THEN "uw0" ELSE "lc")
               /\ UNCHANGED <<file, head, ep, bad, hist>>
          ELSE /\ ep[fr.ep].mtx = NoTask
               /\ ep' = [ep EXCEPT ![fr.ep].mtx = t]
               /\ reg' = [reg EXCEPT ![t].visited = @ \cup {fr.ep},
                                     ![t].stack[n] = [fr EXCEPT !.in = TRUE, !.todo = ep[fr.ep].tree]]
               /\ bad' = bad \cup Acc(t, {}, {fr.ep}, {})
               /\ Goto(t, "lc")
               /\ UNCHANGED <<file, head, hist>>
       ELSE IF fr.todo = {} THEN
          /\ ep' = [ep EXCEPT ![fr.ep].mtx = NoTask]
          /\ reg' = [reg EXCEPT ![t].stack = SubSeq(@, 1, n - 1)]
          /\ Goto(t, IF n = 1 THEN "uw0" ELSE "lc")
          /\ UNCHANGED <<file, head, bad, hist>>
       ELSE
          LET i == CHOOSE x \in fr.todo : TRUE
              g == epi[i].file
              st1 == [r.stack EXCEPT ![n].todo = fr.todo \ {i}] IN
          IF IsEpoll(g) THEN
             /\ reg' = [reg EXCEPT ![t].stack = Append(st1, [ep |-> g, in |-> FALSE, todo |-> {}])]
             /\ bad' = bad \cup Acc(t, {}, {}, {i}) \cup (IF g = r.e THEN {"loop"} ELSE {})
             /\ Goto(t, "lc")
             /\ UNCHANGED <<file, head, ep, hist>>
          ELSE
             LET x == ListFile(t, g, r.ctx) IN
             /\ file' = x.file
             /\ head' = x.head
             /\ reg' = [reg EXCEPT ![t].stack = st1, ![t].ctx = x.ctx]
             /\ bad' = bad \cup x.bad \cup Acc(t, {}, {}, {i})
             /\ hist' = Hist(x.hist)
             /\ Goto(t, "lc")
             /\ UNCHANGED ep
    /\ UNCHANGED <<lst, epi, gpw, nested, rcu>>

\* ep_get_upwards_depth_proc(): walk up from ep through ep->refs under RCU
Uw0(t) ==
    /\ pc[t] = "uw0"
    /\ LET e == reg[t].e IN
       /\ rcu' = RcuOn(t)
       /\ reg' = [reg EXCEPT ![t].wl = {<<x, 1>> : x \in lst[e].items}]
       /\ bad' = bad \cup Acc(t, {}, {e}, {})
    /\ Goto(t, "uw")
    /\ UNCHANGED <<file, head, lst, ep, epi, gpw, nested, hist>>

\* one step of an RCU walk: an epitem, its ep, the epitems on that ep's refs
WalkStep(t, next) ==
    LET r == reg[t] IN
    IF r.wl = {} THEN
       /\ RcuOff(t)
       /\ Goto(t, next)
       /\ UNCHANGED <<reg, bad>>
    ELSE
       LET w == CHOOSE x \in r.wl : TRUE
           i == w[1]
           x == epi[i].ep IN
       /\ reg' = [reg EXCEPT ![t].wl = (@ \ {w}) \cup
                     (IF w[2] < MaxDepth THEN {<<j, w[2] + 1>> : j \in lst[x].items} ELSE {})]
       /\ bad' = bad \cup Acc(t, {}, {x}, {i})
       /\ UNCHANGED <<pc, rcu, gpw>>

Uw(t) ==
    /\ pc[t] = "uw"
    /\ WalkStep(t, "ad_relock")
    /\ UNCHANGED <<file, head, lst, ep, epi, nested, hist>>

AdRelock(t) ==
    /\ pc[t] = "ad_relock"
    /\ LET e == reg[t].e IN
       /\ ep[e].mtx = NoTask
       /\ ep' = [ep EXCEPT ![e].mtx = t]
       /\ bad' = bad \cup Acc(t, {}, {e}, {})
    /\ Goto(t, "ad_find")
    /\ UNCHANGED <<file, head, lst, epi, gpw, nested, rcu, reg, hist>>

\* ep_find(); ep_alloc_epitem()
AdFind(t) ==
    /\ pc[t] = "ad_find"
    /\ LET e == reg[t].e  f == reg[t].f IN
       IF \E x \in ep[e].tree : epi[x].file = f
       THEN /\ Goto(t, "ad_unlock")
            /\ UNCHANGED <<epi, reg, bad>>
       ELSE IF ~\E x \in EpiIds : epi[x].st = "free"
       THEN /\ bad' = bad \cup {"pool"}
            /\ Goto(t, "stuck")
            /\ UNCHANGED <<epi, reg>>
       ELSE LET i == CHOOSE x \in EpiIds : epi[x].st = "free" IN
            /\ epi' = [epi EXCEPT ![i] = [st |-> "live", ep |-> e, file |-> f, dying |-> FALSE]]
            /\ reg' = [reg EXCEPT ![t].i = i, ![t].ee = e, ![t].ff = f, ![t].at = "ad_ins",
                                  ![t].h = IF IsEpoll(f) THEN f ELSE NULL]
            /\ Goto(t, IF IsEpoll(f) THEN (IF FIX_TEP_MTX THEN "ad_tep" ELSE "at3") ELSE "at1")
            /\ bad' = bad \cup Acc(t, {}, {e}, {})
    /\ UNCHANGED <<file, head, lst, ep, gpw, nested, rcu, hist>>

\* ep_register_epitem(): tep->mtx
AdTep(t) ==
    /\ pc[t] = "ad_tep"
    /\ LET f == reg[t].f IN
       /\ ep[f].mtx = NoTask
       /\ ep' = [ep EXCEPT ![f].mtx = t]
       /\ bad' = bad \cup Acc(t, {}, {f}, {})
    /\ Goto(t, "at3")
    /\ UNCHANGED <<file, head, lst, epi, gpw, nested, rcu, reg, hist>>

\* ---- ep_attach_file() ----

\* READ_ONCE(file->f_ep): the head, or none yet
At1(t) ==
    /\ pc[t] = "at1"
    /\ LET f == reg[t].ff  h == file[f].fep IN
       /\ reg' = [reg EXCEPT ![t].h = h]
       /\ Goto(t, IF h = NULL THEN "at2" ELSE "at3")
       /\ bad' = bad \cup Acc(t, {f}, {}, {})
    /\ UNCHANGED <<file, head, lst, ep, epi, gpw, nested, rcu, hist>>

\* kmem_cache_alloc(ephead_cache) and cmpxchg(&file->f_ep, NULL, head): the
\* loser frees its head and takes the winner's
At2(t) ==
    /\ pc[t] = "at2"
    /\ LET f == reg[t].ff  cur == file[f].fep IN
       IF ~\E x \in Heads : head[x].st = "free"
       THEN /\ bad' = bad \cup {"pool"}
            /\ Goto(t, "stuck")
            /\ UNCHANGED <<file, head, lst, reg, hist>>
       ELSE LET h == CHOOSE x \in Heads : head[x].st = "free"
                won == ~FIX_INSTALL \/ cur = NULL IN
            /\ head' = [head EXCEPT ![h] = [st |-> "live", next |-> NULL, file |-> NULL]]
            /\ lst' = [lst EXCEPT ![h].items = {}, ![h].mut = {}]
            /\ file' = IF won THEN [file EXCEPT ![f].fep = h] ELSE file
            /\ reg' = [reg EXCEPT ![t].h = IF won THEN h ELSE cur, ![t].tofree = IF won THEN NULL ELSE h]
            /\ bad' = bad \cup Acc(t, {f}, {}, {})
            /\ hist' = Hist(IF won THEN {} ELSE {"attach_lost"})
            /\ Goto(t, "at3")
    /\ UNCHANGED <<ep, epi, gpw, nested, rcu>>

\* spin_lock(&head->lock), start the add
At3(t) ==
    /\ pc[t] = "at3"
    /\ LET l == reg[t].h IN
       /\ FIX_ATTACH_LOCK => lst[l].lock = NoTask
       /\ lst' = [lst EXCEPT ![l].mut = @ \cup {t}, ![l].lock = IF FIX_ATTACH_LOCK THEN t ELSE @]
       /\ bad' = bad \cup Acc(t, {}, {l}, {})
    /\ Goto(t, "at4")
    /\ UNCHANGED <<file, head, ep, epi, gpw, nested, rcu, reg, hist>>

\* hlist_add_head_rcu(), spin_unlock(), free the head that lost the cmpxchg()
At4(t) ==
    /\ pc[t] = "at4"
    /\ LET r == reg[t]  l == r.h IN
       /\ lst' = [lst EXCEPT ![l].items = @ \cup {r.i}, ![l].mut = @ \ {t},
                             ![l].lock = IF FIX_ATTACH_LOCK THEN NoTask ELSE @]
       /\ head' = FreeHead(head, r.tofree)
       /\ bad' = bad \cup Acc(t, {}, {l, r.tofree}, {})
       /\ reg' = [reg EXCEPT ![t].tofree = NULL]
       /\ Goto(t, r.at)
    /\ UNCHANGED <<file, ep, epi, gpw, nested, rcu, hist>>

\* the rest of ep_register_epitem(): list_file() for the full check, the
\* rbtree insert, tep->mtx released, ep_get()
AdIns(t) ==
    /\ pc[t] = "ad_ins"
    /\ LET r == reg[t]  e == r.e  f == r.f
           x == IF r.full /\ ~IsEpoll(f) THEN ListFile(t, f, r.ctx)
                ELSE [file |-> file, head |-> head, ctx |-> r.ctx, bad |-> {}, hist |-> {}] IN
       /\ file' = x.file
       /\ head' = x.head
       /\ ep' = IF IsEpoll(f) /\ FIX_TEP_MTX
                THEN [ep EXCEPT ![e].tree = @ \cup {r.i}, ![e].ref = @ + 1, ![f].mtx = NoTask]
                ELSE [ep EXCEPT ![e].tree = @ \cup {r.i}, ![e].ref = @ + 1]
       /\ bad' = bad \cup x.bad \cup Acc(t, {}, {e}, {})
                     \cup (IF ~r.full /\ lst[e].items # {} THEN {"fastadd"} ELSE {})
       /\ hist' = Hist(x.hist)
       /\ reg' = [reg EXCEPT ![t].ctx = x.ctx, ![t].cur = x.ctx]
       /\ Goto(t, IF r.full THEN "rp" ELSE "ad_unlock")
    /\ UNCHANGED <<lst, epi, gpw, nested, rcu>>

\* reverse_path_check(): per listed head, an RCU walk up from it
Rp(t) ==
    /\ pc[t] = "rp"
    /\ LET c == reg[t].cur IN
       IF c \notin Heads
       THEN /\ Goto(t, "ad_unlock")
            /\ UNCHANGED <<rcu, reg, bad>>
       ELSE /\ rcu' = RcuOn(t)
            /\ reg' = [reg EXCEPT ![t].wl = {<<x, 1>> : x \in lst[c].items}]
            /\ bad' = bad \cup Acc(t, {}, {c}, {})
            /\ Goto(t, "rp_walk")
    /\ UNCHANGED <<file, head, lst, ep, epi, gpw, nested, hist>>

RpWalk(t) ==
    /\ pc[t] = "rp_walk"
    /\ WalkStep(t, "rp_next")
    /\ UNCHANGED <<file, head, lst, ep, epi, nested, hist>>

\* p = p->next
RpNext(t) ==
    /\ pc[t] = "rp_next"
    /\ LET c == reg[t].cur IN
       /\ reg' = [reg EXCEPT ![t].cur = head[c].next]
       /\ bad' = bad \cup Acc(t, {}, {c}, {})
    /\ Goto(t, "rp")
    /\ UNCHANGED <<file, head, lst, ep, epi, gpw, nested, rcu, hist>>

\* ep_ctl_unlock(): ep->mtx, then the check list
AdUnlock(t) ==
    /\ pc[t] = "ad_unlock"
    /\ LET e == reg[t].e IN
       /\ ep' = [ep EXCEPT ![e].mtx = NoTask]
       /\ bad' = bad \cup Acc(t, {}, {e}, {})
    /\ Goto(t, IF reg[t].full THEN "cl" ELSE "ad_put")
    /\ reg' = [reg EXCEPT ![t].cur = reg[t].ctx]
    /\ UNCHANGED <<file, head, lst, epi, gpw, nested, rcu, hist>>

\* clear_tfile_check_list(): unlist_file() of every head on the list, which
\* only unlinks it and drops the pin on its file; then epnested_mutex
Cl(t) ==
    /\ pc[t] = "cl"
    /\ LET c == reg[t].cur IN
       IF c \notin Heads THEN
          /\ nested' = NoTask
          /\ Goto(t, "ad_put")
          /\ UNCHANGED <<file, head, reg, bad>>
       ELSE
          LET put == IF head[c].file \in Files THEN {head[c].file} ELSE {} IN
          /\ head' = [head EXCEPT ![c].next = NULL, ![c].file = NULL]
          /\ file' = PutFiles(file, put)
          /\ reg' = [reg EXCEPT ![t].cur = head[c].next, ![t].owe = @ \cup Last(file, put)]
          /\ bad' = bad \cup Acc(t, {}, {c}, {})
          /\ Goto(t, "cl")
          /\ UNCHANGED nested
    /\ UNCHANGED <<lst, ep, epi, gpw, rcu, hist>>

\* fdput() of both files
AdPut(t) ==
    /\ pc[t] = "ad_put"
    /\ LET r == reg[t]  S == {r.e, r.f} IN
       /\ file' = PutFiles(file, S)
       /\ reg' = [reg EXCEPT ![t] = [Reg0 EXCEPT !.ip = r.ip, !.owe = r.owe \cup Last(file, S)]]
    /\ Goto(t, "next")
    /\ UNCHANGED <<head, lst, ep, epi, gpw, nested, rcu, bad, hist>>

\* ---- EPOLL_CTL_DEL ----

DlGet(t) ==
    /\ pc[t] = "dl_get"
    /\ LET e == reg[t].e  f == reg[t].f IN
       IF file[e].fd /\ file[f].fd
       THEN /\ file' = [file EXCEPT ![e].ref = @ + 1, ![f].ref = @ + 1]
            /\ Goto(t, "dl_lock")
       ELSE /\ UNCHANGED file
            /\ Goto(t, "next")
    /\ UNCHANGED <<head, lst, ep, epi, gpw, nested, rcu, reg, bad, hist>>

\* ep->mtx, ep_find(), ep_remove()
DlLock(t) ==
    /\ pc[t] = "dl_lock"
    /\ LET e == reg[t].e  f == reg[t].f IN
       /\ ep[e].mtx = NoTask
       /\ ep' = [ep EXCEPT ![e].mtx = t]
       /\ bad' = bad \cup Acc(t, {}, {e}, {})
       /\ IF \E x \in ep[e].tree : epi[x].file = f
          THEN /\ reg' = [reg EXCEPT ![t].i = CHOOSE x \in ep[e].tree : epi[x].file = f,
                                     ![t].ee = e, ![t].rm = "dl_unlock"]
               /\ Goto(t, "rm1")
          ELSE /\ Goto(t, "dl_unlock")
               /\ UNCHANGED reg
    /\ UNCHANGED <<file, head, lst, epi, gpw, nested, rcu, hist>>

\* ep->mtx released, fdput() of both files
DlUnlock(t) ==
    /\ pc[t] = "dl_unlock"
    /\ LET r == reg[t]  S == {r.e, r.f} IN
       /\ ep' = [ep EXCEPT ![r.e].mtx = NoTask]
       /\ file' = PutFiles(file, S)
       /\ reg' = [reg EXCEPT ![t] = [Reg0 EXCEPT !.ip = r.ip, !.owe = r.owe \cup Last(file, S)]]
       /\ bad' = bad \cup Acc(t, {}, {r.e}, {})
    /\ Goto(t, "next")
    /\ UNCHANGED <<head, lst, epi, gpw, nested, rcu, hist>>

\* ---- ep_remove(): ep->mtx (reg.ee) held, epitem reg.i ----

\* epi_fget(), or the lockless look at epi->dying of the code before a6dc643c6931
Rm1(t) ==
    /\ pc[t] = "rm1"
    /\ LET r == reg[t]  i == r.i  g == epi[i].file IN
       IF FIX_EPI_FGET THEN
          /\ bad' = bad \cup Acc(t, {g}, {}, {i})
          /\ IF file[g].ref = 0
             THEN /\ Goto(t, r.rm)
                  /\ hist' = Hist({"epi_fget_fail"})
                  /\ UNCHANGED <<file, reg>>
             ELSE /\ file' = [file EXCEPT ![g].ref = @ + 1]
                  /\ reg' = [reg EXCEPT ![t].pin = g, ![t].ff = g, ![t].rf = "rm2"]
                  /\ Goto(t, "rf0")
                  /\ UNCHANGED hist
       ELSE
          /\ bad' = bad \cup Acc(t, {}, {}, {i})
          /\ IF epi[i].dying
             THEN /\ Goto(t, r.rm)
                  /\ hist' = Hist({"epi_dying"})
                  /\ UNCHANGED reg
             ELSE /\ reg' = [reg EXCEPT ![t].ff = g, ![t].rf = "rm2"]
                  /\ Goto(t, "rm_dy")
                  /\ UNCHANGED hist
          /\ UNCHANGED file
    /\ UNCHANGED <<head, lst, ep, epi, gpw, nested, rcu>>

\* the code before a6dc643c6931 on this protocol: head->lock, epi->dying
\* again, ep_remove_file()
RmDy(t) ==
    /\ pc[t] = "rm_dy"
    /\ LET r == reg[t]  g == r.ff  h == file[g].fep IN
       /\ h # NULL
       /\ FIX_REMOVE_LOCK => lst[h].lock = NoTask
       /\ bad' = bad \cup Acc(t, {g}, {h}, {r.i})
       /\ IF epi[r.i].dying
          THEN /\ Goto(t, r.rm)
               /\ UNCHANGED <<lst, reg>>
          ELSE /\ lst' = [lst EXCEPT ![h].mut = @ \cup {t}, ![h].lock = IF FIX_REMOVE_LOCK THEN t ELSE @]
               /\ reg' = [reg EXCEPT ![t].h = h]
               /\ Goto(t, "rf1")
    /\ UNCHANGED <<file, head, ep, epi, gpw, nested, rcu, hist>>

\* ep_remove_epi(), ep_put() (WARN_ON_ONCE), fput() of the pin
Rm2(t) ==
    /\ pc[t] = "rm2"
    /\ LET r == reg[t]  e == r.ee  i == r.i
           put == IF r.pin \in Files THEN {r.pin} ELSE {} IN
       /\ ep' = [ep EXCEPT ![e].tree = @ \ {i}, ![e].ref = @ - 1]
       /\ epi' = [epi EXCEPT ![i].st = EpiGone]
       /\ gpw' = [gpw EXCEPT ![i] = Readers]
       /\ file' = PutFiles(file, put)
       /\ reg' = [reg EXCEPT ![t].pin = NULL, ![t].owe = @ \cup Last(file, put)]
       /\ bad' = bad \cup Acc(t, {}, {e}, {i}) \cup (IF ep[e].ref = 1 THEN {"warn"} ELSE {})
       /\ Goto(t, r.rm)
    /\ UNCHANGED <<head, lst, nested, rcu, hist>>

\* ---- ep_remove_file(): ep->mtx held; file reg.ff, epitem reg.i ----

Rf0(t) ==
    /\ pc[t] = "rf0"
    /\ LET r == reg[t]  g == r.ff  h == file[g].fep IN
       IF h = NULL THEN
          /\ bad' = bad \cup Acc(t, {g}, {}, {}) \cup {"nohead"}
          /\ Goto(t, r.rf)
          /\ UNCHANGED <<lst, reg>>
       ELSE
          /\ FIX_REMOVE_LOCK => lst[h].lock = NoTask
          /\ lst' = [lst EXCEPT ![h].mut = @ \cup {t}, ![h].lock = IF FIX_REMOVE_LOCK THEN t ELSE @]
          /\ reg' = [reg EXCEPT ![t].h = h]
          /\ bad' = bad \cup Acc(t, {g}, {h}, {})
          /\ Goto(t, "rf1")
    /\ UNCHANGED <<file, head, ep, epi, gpw, nested, rcu, hist>>

\* hlist_del_rcu(), spin_unlock(): the head stays, so does f_ep
Rf1(t) ==
    /\ pc[t] = "rf1"
    /\ LET r == reg[t]  h == r.h IN
       /\ lst' = [lst EXCEPT ![h].items = @ \ {r.i}, ![h].mut = @ \ {t},
                             ![h].lock = IF FIX_REMOVE_LOCK THEN NoTask ELSE @]
       /\ bad' = bad \cup Acc(t, {}, {h}, {})
       /\ hist' = Hist(IF lst[h].items = {r.i} /\ h \in Heads /\ head[h].next # NULL
                       THEN {"del_listed"} ELSE {})
       /\ Goto(t, r.rf)
    /\ UNCHANGED <<file, head, ep, epi, gpw, nested, rcu, reg>>

\* ---- __fput(reg.fp) ----

\* eventpoll_release(): the lockless look at f_ep
FpEr0(t) ==
    /\ pc[t] = "fp_er0"
    /\ LET f == reg[t].fp IN
       /\ Goto(t, IF file[f].fep # NULL THEN "fp_er1" ELSE IF IsEpoll(f) THEN "cp1" ELSE "fp_free")
       /\ bad' = bad \cup Acc(t, {f}, {}, {})
    /\ UNCHANGED <<file, head, lst, ep, epi, gpw, nested, rcu, reg, hist>>

\* eventpoll_release_file(): head->lock, the first epitem; once the list is
\* empty, f_ep is cleared and the head of a file that isn't an eventpoll is
\* freed
FpEr1(t) ==
    /\ pc[t] = "fp_er1"
    /\ LET f == reg[t].fp  h == file[f].fep IN
       /\ h # NULL
       /\ FIX_RELEASE_LOCK => lst[h].lock = NoTask
       /\ IF lst[h].items # {}
          THEN LET i == CHOOSE x \in lst[h].items : TRUE IN
               /\ reg' = [reg EXCEPT ![t].i = i]
               /\ epi' = IF FIX_EPI_FGET THEN epi ELSE [epi EXCEPT ![i].dying = TRUE]
               /\ bad' = bad \cup Acc(t, {f}, {h}, {i})
               /\ hist' = Hist({"release_slow"})
               /\ Goto(t, "fp_er2")
               /\ UNCHANGED <<file, head>>
          ELSE /\ file' = [file EXCEPT ![f].fep = NULL]
               /\ head' = IF h \in Heads THEN FreeHead(head, h) ELSE head
               /\ bad' = bad \cup Acc(t, {f}, {h}, {})
               /\ hist' = Hist(IF h \in Heads THEN {"head_free_release"} ELSE {})
               /\ Goto(t, IF IsEpoll(f) THEN "cp1" ELSE "fp_free")
               /\ UNCHANGED <<epi, reg>>
    /\ UNCHANGED <<lst, ep, gpw, nested, rcu>>

\* epi->ep; ep->mtx; ep_remove_file()
FpEr2(t) ==
    /\ pc[t] = "fp_er2"
    /\ LET r == reg[t]  i == r.i  e == epi[i].ep IN
       /\ ep[e].mtx = NoTask
       /\ ep' = [ep EXCEPT ![e].mtx = t]
       /\ reg' = [reg EXCEPT ![t].ee = e, ![t].ff = r.fp, ![t].rf = "fp_er3"]
       /\ bad' = bad \cup Acc(t, {}, {e}, {i})
    /\ Goto(t, "rf0")
    /\ UNCHANGED <<file, head, lst, epi, gpw, nested, rcu, hist>>

\* ep_remove_epi(), ep->mtx released, ep_put() and ep_free()
FpEr3(t) ==
    /\ pc[t] = "fp_er3"
    /\ LET r == reg[t]  e == r.ee  i == r.i  last == ep[e].ref = 1 IN
       /\ ep' = [ep EXCEPT ![e].tree = @ \ {i}, ![e].ref = @ - 1, ![e].mtx = NoTask,
                           ![e].st = IF last THEN EpGone ELSE @]
       /\ epi' = [epi EXCEPT ![i].st = EpiGone]
       /\ gpw' = [gpw EXCEPT ![i] = Readers, ![e] = IF last THEN Readers ELSE @]
       /\ bad' = bad \cup Acc(t, {}, {e}, {i})
                     \cup (IF last /\ ep[e].tree # {i} THEN {"warn"} ELSE {})
       /\ hist' = Hist(IF last THEN {"ep_free_by_release"} ELSE {})
    /\ Goto(t, "fp_er1")
    /\ UNCHANGED <<file, head, lst, nested, rcu, reg>>

\* ep_eventpoll_release() -> ep_clear_and_put(): ep->mtx, the tree
Cp1(t) ==
    /\ pc[t] = "cp1"
    /\ LET e == reg[t].fp IN
       /\ ep[e].mtx = NoTask
       /\ ep' = [ep EXCEPT ![e].mtx = t]
       /\ reg' = [reg EXCEPT ![t].todo = ep[e].tree]
       /\ bad' = bad \cup Acc(t, {}, {e}, {})
    /\ Goto(t, "cp2")
    /\ UNCHANGED <<file, head, lst, epi, gpw, nested, rcu, hist>>

\* ep_drain_tree(): ep_remove() of every epitem; then ep_put() and ep_free()
Cp2(t) ==
    /\ pc[t] = "cp2"
    /\ LET r == reg[t]  e == r.fp IN
       IF r.todo = {} THEN
          LET last == ep[e].ref = 1 IN
          /\ ep' = [ep EXCEPT ![e].mtx = NoTask, ![e].ref = @ - 1, ![e].st = IF last THEN EpGone ELSE @]
          /\ gpw' = [gpw EXCEPT ![e] = IF last THEN Readers ELSE @]
          /\ bad' = bad \cup Acc(t, {}, {e}, {}) \cup (IF last /\ ep[e].tree # {} THEN {"warn"} ELSE {})
          /\ Goto(t, "fp_free")
          /\ UNCHANGED reg
       ELSE
          LET i == CHOOSE x \in r.todo : TRUE IN
          /\ reg' = [reg EXCEPT ![t].todo = @ \ {i}, ![t].i = i, ![t].ee = e, ![t].rm = "cp2"]
          /\ Goto(t, "rm1")
          /\ UNCHANGED <<ep, gpw, bad>>
    /\ UNCHANGED <<file, head, lst, epi, nested, rcu, hist>>

\* file_free(): nothing of epoll may be left on the file: f_ep is NULL, and
\* an epitem of the file that is still alive is off every list and in the
\* hands of whoever holds its ep->mtx to finish removing it
FpFree(t) ==
    /\ pc[t] = "fp_free"
    /\ LET f == reg[t].fp IN
       /\ file' = [file EXCEPT ![f].st = "freed"]
       /\ bad' = bad \cup
             (IF \/ file[f].fep # NULL
                 \/ \E x \in EpiIds : /\ epi[x].st = "live" /\ epi[x].file = f
                                     /\ \/ ep[epi[x].ep].mtx = NoTask
                                        \/ \E l \in Lists : x \in lst[l].items
              THEN {"release_left"} ELSE {})
    /\ Goto(t, "next")
    /\ UNCHANGED <<head, lst, ep, epi, gpw, nested, rcu, reg, hist>>

Step(t) ==
    \/ Dispatch(t) \/ CloseFd(t)
    \/ AdGet(t) \/ AdLock(t) \/ AdNest(t) \/ Lc(t) \/ Uw0(t) \/ Uw(t) \/ AdRelock(t)
    \/ AdFind(t) \/ AdTep(t) \/ At1(t) \/ At2(t) \/ At3(t) \/ At4(t) \/ AdIns(t)
    \/ Rp(t) \/ RpWalk(t) \/ RpNext(t) \/ AdUnlock(t) \/ Cl(t) \/ AdPut(t)
    \/ DlGet(t) \/ DlLock(t) \/ DlUnlock(t)
    \/ Rm1(t) \/ RmDy(t) \/ Rm2(t) \/ Rf0(t) \/ Rf1(t)
    \/ FpEr0(t) \/ FpEr1(t) \/ FpEr2(t) \/ FpEr3(t) \/ Cp1(t) \/ Cp2(t) \/ FpFree(t)

Finished == /\ \A t \in Tasks : pc[t] = "done"
            /\ UNCHANGED vars

Next == (\E t \in Tasks : Step(t)) \/ Finished

Spec == Init /\ [][Next]_vars
FairSpec == Spec /\ \A t \in Tasks : WF_vars(Step(t))

(* ---- properties ------------------------------------------------------- *)

Labels == {"next", "done", "stuck", "cz", "ad_get", "ad_lock", "ad_nest", "lc", "uw0", "uw",
           "ad_relock", "ad_find", "ad_tep", "at1", "at2", "at3", "at4", "ad_ins", "rp",
           "rp_walk", "rp_next", "ad_unlock", "cl", "ad_put",
           "dl_get", "dl_lock", "dl_unlock", "rm1", "rm_dy", "rm2", "rf0", "rf1",
           "fp_er0", "fp_er1", "fp_er2", "fp_er3", "cp1", "cp2", "fp_free"}

TypeOK ==
    /\ \A t \in Tasks : pc[t] \in Labels
    /\ \A f \in Files : file[f].st \in {"live", "dying", "freed"} /\ file[f].ref \in Nat
                        /\ file[f].fep \in Lists \cup {NULL}
    /\ \A h \in Heads : head[h].st \in {"free", "live", "freed"}
    /\ \A e \in Eps : ep[e].ref \in Nat

\* nothing touches a freed or recycled head, epitem, ep or file
NoUAF == bad \cap {"uaf_file", "uaf_head", "uaf_ep", "uaf_epi"} = {}

\* changes of a list are exclusive
ListExclusive == \A l \in Lists : Cardinality(lst[l].mut) <= 1

\* an epitem is on its file's list exactly while it is registered: whenever
\* its ep->mtx is free, it is in the ep's rbtree iff it is on the list f_ep
\* points to, and on no other list; a dead epitem is on nothing
Registered ==
    \A i \in EpiIds :
       IF epi[i].st = "live"
       THEN ep[epi[i].ep].mtx = NoTask =>
               LET h == file[epi[i].file].fep IN
               /\ (i \in ep[epi[i].ep].tree) <=> (h # NULL /\ i \in lst[h].items)
               /\ \A l \in Lists : i \in lst[l].items => l = h
       ELSE /\ \A l \in Lists : i \notin lst[l].items
            /\ \A e \in Eps : i \notin ep[e].tree

\* f_ep of a live file points at a live head while the file has watchers,
\* and it points at the same head until __fput(): it is only ever set from
\* NULL (EpollMain has FepNullUnwatched instead: NULL as soon as nobody
\* watches)
Watchers(f) == {i \in EpiIds : epi[i].st = "live" /\ epi[i].file = f /\ \E l \in Lists : i \in lst[l].items}
FepWatched ==
    \A f \in Files : file[f].st # "freed" =>
       /\ Watchers(f) # {} => file[f].fep # NULL
       /\ file[f].fep \in Heads => head[file[f].fep].st = "live"
       /\ IsEpoll(f) /\ file[f].st = "live" => file[f].fep = f

\* eventpoll_release_file() leaves no epitem behind
ReleaseClean == "release_left" \notin bad

\* no head leaks: every live head is some file's f_ep, on a check list, or
\* in the hands of a task that installs, unlists or frees it
HeldHead(h) == \E t \in Tasks : h \in {reg[t].h, reg[t].tofree, reg[t].cur, reg[t].nxt, reg[t].ctx}
NoHeadLeak ==
    \A h \in Heads : head[h].st = "live" =>
       \/ \E f \in Files : file[f].st # "freed" /\ file[f].fep = h
       \/ head[h].next # NULL
       \/ HeldHead(h)

\* ep_put() in ep_remove() never drops the last reference; ep_free() finds
\* the rbtree empty
NoWarn == "warn" \notin bad

\* an EPOLL_CTL_ADD without the full check inserts into an ep nobody watches
FastAddUnwatched == "fastadd" \notin bad

\* the check list is a list: it ends in its terminator without a loop
RECURSIVE Chain(_, _)
Chain(c, n) == IF c \notin Heads THEN TRUE ELSE IF n = 0 THEN FALSE ELSE Chain(head[c].next, n - 1)
CheckListSane == \A t \in Tasks : Chain(reg[t].ctx, Cardinality(Heads))

\* the model itself: pools large enough, no impossible state
ModelOK == bad \cap {"pool", "nohead", "list_nohead", "loop"} = {}

Terminates == <>(\A t \in Tasks : pc[t] = "done")

\* witnesses (TRACK_HIST): violated when the case is reached
NoListed == "listed" \notin hist
NoDelListed == "del_listed" \notin hist
NoAttachLost == "attach_lost" \notin hist
NoEpiFgetFail == "epi_fget_fail" \notin hist
NoReleaseSlow == "release_slow" \notin hist
NoEpFreeByRelease == "ep_free_by_release" \notin hist
NoListSkipDying == "list_skip_dying" \notin hist
NoHeadFreeRelease == "head_free_release" \notin hist
=============================================================================
