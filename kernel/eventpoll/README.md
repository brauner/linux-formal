# epoll

Models of fs/eventpoll.c.

| Model | What it models | Status |
|---|---|---|
| [`mainline/`](mainline/) | the list of the epitems that watch a file: its head, file->f_ep and what file->f_lock does for them, under EPOLL_CTL_ADD and EPOLL_CTL_DEL, close() of a watched file and of an eventpoll, and the reverse path check list and loop check of a nested EPOLL_CTL_ADD | mainline, at 4ee2c390d71c |
| [`own-lock/`](own-lock/) | the same list with a lock of its own in its head, which lives as long as the file that points at it; epoll doesn't take f_lock | proposed |

## Properties shared by the models

The two models are written at the same level of abstraction, run the
same layouts and give their properties the same names where they mean
the same thing:

| Property | Means | mainline | own-lock |
|---|---|---|---|
| `NoUAF` | nothing touches a freed head, epitem, eventpoll or a freed (and so recyclable) file; an object freed with kfree_rcu() stays readable for the RCU readers that were already in | holds | holds |
| `ListExclusive` | changes of a list are exclusive | holds, by f_lock | holds, by head->lock |
| `Registered` | whenever its ep->mtx is free, an epitem is on the list f_ep points to exactly while it is in its ep's rbtree, and on no other list; a dead epitem is on nothing | holds | holds |
| `FepWatched` | f_ep of a live file points at a live head while the file has watchers | holds | holds; an eventpoll's f_ep points at its own head from its creation on |
| `FepNullUnwatched` | f_ep is NULL as soon as nobody watches the file | holds | (not a property: f_ep stays until `__fput()`) |
| `ReleaseClean` | when a file is freed, f_ep is NULL and no epitem of it is left on a list or outside the hands of whoever holds its ep->mtx to finish removing it | holds | holds |
| `NoHeadLeak` | every live head is some file's f_ep, on a reverse path check list, or in the hands of a task that installs, unlists or frees it | holds | holds |
| `NoWarn` | the WARN_ON_ONCE(ep_put()) in ep_remove() and the rbtree check of ep_put() don't fire | holds | holds |
| `FastAddUnwatched` | an EPOLL_CTL_ADD that skips the full check inserts into an eventpoll nobody watches | holds, reading f_ep of the eventpoll | holds, reading its ep->refs |
| `CheckListSane` | the reverse path check list ends in its terminator without a loop | holds | holds |
| deadlock | in every layout all tasks end | none | none |
| `Terminates` | every task gets through under weak fairness of every task | holds | holds |

What each protection is in the two models, and whether TLC finds a
violation without it (the configurations are `no_<name>` in both
`tla/` directories):

| Switch | mainline | own-lock |
|---|---|---|
| `FIX_ATTACH_LOCK` | f_lock in ep_attach_file(): `ListExclusive` | head->lock: `ListExclusive` |
| `FIX_INSTALL` | recheck of f_ep under f_lock: `Registered` | cmpxchg() of f_ep: `Registered` |
| `FIX_REMOVE_LOCK` | f_lock in ep_remove_file(): `ListExclusive` | head->lock: `ListExclusive` |
| `FIX_RELEASE_LOCK` | f_lock around eventpoll_release_file()'s look at the first epitem: nothing breaks | head->lock there: nothing breaks |
| `FIX_ACQUIRE` | smp_load_acquire() of head->next before the list is emptied: `NoUAF` | (no free decision left) |
| `FIX_UNLIST_LOCK` | f_lock in unlist_file(): `NoHeadLeak` | (unlist_file() doesn't touch the list) |
| `FIX_UNLIST_RECHECK` | emptiness rechecked under f_lock: `NoHeadLeak` | (as above) |
| `FIX_SENTINEL` | EP_UNACTIVE_PTR ends the check list (a1e9718b406b): `NoUAF`, the tail head freed while listed; `CheckListSane` in `diamond` | `CheckListSane` in `diamond` only: a file reached twice is linked to itself |
| `FIX_LIST_PIN` | list_file() pins the file (8b7e8245e229): `NoUAF`, f_lock of a freed file | `NoUAF`, the head freed by `__fput()` while listed |
| `FIX_EPI_FGET` | epi_fget() in ep_remove() (a6dc643c6931), off is the epi->dying code before it: `NoUAF` | off: nothing breaks, the remover never publishes a NULL f_ep |
| `FIX_EPI_RCU` | kfree_rcu() of epitems: `NoUAF` | `NoUAF` (the reverse path walk) |
| `FIX_EP_RCU` | kfree_rcu() of struct eventpoll (07712db80857): `NoUAF` | `NoUAF` |
| `FIX_RCU_READ` | rcu_read_lock() in the walks: `NoUAF` | `NoUAF`; clear_tfile_check_list() needs none |
| `FIX_TEP_MTX` | tep->mtx in ep_register_epitem(): `FastAddUnwatched` | `FastAddUnwatched` |

The layouts (in both specs):

| Layout | Tasks |
|---|---|
| `two_add` | two EPOLL_CTL_ADDs of one file into two eventpolls |
| `add_del` | ADD and DEL of a file next to a DEL of it from another eventpoll |
| `close_watched` | close() of a file two eventpolls watch, next to close() of one and a DEL by the other |
| `close_epoll` | an eventpoll watched by another, both closed |
| `listed_del` | an ADD into a watched eventpoll lists the new file; a DEL takes it out before the list is cleared |
| `walk_close` | an ADD of an eventpoll: the loop check lists the file below it, which is closed and deleted meanwhile |
| `upward` | the upward walk of the loop check reads an eventpoll that close() frees |
| `fast_add` | an ADD into an unwatched eventpoll without the full check, next to the ADD of that eventpoll into another |
| `diamond` | the loop check reaches one file through two eventpolls |
| `readd_listed` | the last watcher goes while the head is listed and the file is added to another eventpoll before the list is cleared |
| `big` | an eventpoll added into a watched one while the files below it go away, are added back, and the watcher closes |
| `close_all` | every file closed at once |
| `churn` | ADD and DEL over and over, and close() of the file |
| `wide` | two full checks one after the other on epnested_mutex, the second listing a file that a closing watcher is removed from, next to a DEL and close() of a file the first one listed |

`big`, `wide`, `diamond` and `walk_close` also run with the walks
three levels deep (`deep_*`).
