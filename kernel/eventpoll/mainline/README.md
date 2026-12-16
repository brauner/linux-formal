# The epitems of a watched file in mainline

Status: mainline.

Tree: 4ee2c390d71c in the vfs tree (2026-12-11). What matters here is
in fs/eventpoll.c since 319c15174757 ("epoll: take epitem list out of
struct file"), with a6dc643c6931, a1e9718b406b and 8b7e8245e229 on
top.

A watched file has `file->f_ep` pointing at the list of its epitems. For
an eventpoll the list is `ep->refs` in its struct eventpoll; any other
file gets a struct epitems_head from its first EPOLL_CTL_ADD, which is
freed by whoever empties it, unless it sits on the reverse path check
list of an EPOLL_CTL_ADD in flight: then unlist_file() frees it.
`file->f_lock` serializes installing and clearing f_ep with every change
of the list, and the decision who frees the head.

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/) | EPOLL_CTL_ADD (ep_ctl_lock(), the loop check's walk down under each ep->mtx and up under RCU, ep_attach_file(), list_file(), reverse_path_check(), clear_tfile_check_list() and unlist_file()), EPOLL_CTL_DEL (ep_remove() with epi_fget(), ep_remove_file()), close() of a watched file (`__fput()`, eventpoll_release() and eventpoll_release_file()) and of an eventpoll (ep_clear_and_put()), with the reference count of every file, kfree_rcu() of epitems and eventpolls and RCU readers, in 14 layouts |

## What is modelled

- Files: a reference count, the descriptor, f_ep and f_lock. A file whose
  last reference goes is dying; whoever dropped it runs its `__fput()`
  after its syscall, as task work does. A freed file can be a new file at
  once (SLAB_TYPESAFE_BY_RCU), so any access to it is a bug.
- Heads: the struct epitems_head slab (kmem_cache_free() at once), the
  list, `next` and the pinned `file`; the list of an eventpoll lives in
  its struct eventpoll.
- struct eventpoll: refcount, ep->mtx, the rbtree, kfree_rcu() in
  ep_free(). struct epitem: kfree_rcu(), and the epi->dying flag of the
  code before a6dc643c6931 for `FIX_EPI_FGET` off.
- epnested_mutex; the downward walk of ep_loop_check_proc() under each
  visited ep->mtx with list_file() on its leaves; the upward walk of
  ep_get_upwards_depth_proc() and the walk of reverse_path_check_proc()
  under rcu_read_lock(), one epitem and one eventpoll per step, to depth
  2.
- Tasks run fixed programs of EPOLL_CTL_ADD, EPOLL_CTL_DEL and close();
  every shared access is its own step where something could get between
  two accesses, and the critical sections of f_lock are more than one
  step so that the switches that take the lock away show their races.

## What is left out, and why

- `ep->gen == loop_check_gen` in ep_ctl_lock(): it decides whether an
  ADD runs the full check while another check is in flight; the checks
  themselves are serialized by epnested_mutex and it doesn't touch f_ep
  or f_lock.
- Path counting and ELOOP: the layouts have no loops and no path comes
  near a limit, so reverse_path_check() never fails and ep_insert()'s
  rollback through ep_remove() isn't modelled.
- ep_poll_callback(), the ready list, poll registration and wakeup
  sources: none of them touches f_ep or f_lock.
- Allocation failures (-ENOMEM) and EPOLL_CTL_MOD.
- Memory ordering: the model is sequentially consistent. The one
  barrier of the protocol, the smp_load_acquire() of `head->next`, is
  modelled as the order of two steps (`FIX_ACQUIRE`).

## Results

All 59 configurations come out as expected, see
[`tla/RESULTS.txt`](tla/RESULTS.txt), the traces of the violations in
[`tla/traces/`](tla/traces/), and the shared table in
[`../README.md`](../README.md). In short:

- with every protection on, all properties hold in all 14 layouts, also
  with the walks three levels deep, and every task gets through under
  weak fairness;
- every lock, barrier and recheck is load-bearing but one: f_lock around
  eventpoll_release_file()'s look at the first epitem of its list
  (`no_release_lock` passes), since a concurrent ep_remove() bails in
  epi_fget() and nobody else can change the list of a file in
  `__fput()`;
- with their switches off TLC finds the three races fixed in the last
  year: `no_epi_fget` is a6dc643c6931 (the remover's transient NULL f_ep
  lets `__fput()` of the watched eventpoll skip eventpoll_release_file()
  and free it under the remover), `no_sentinel` is a1e9718b406b (the
  tail head of a NULL-terminated check list freed by the last DEL while
  listed) and `no_list_pin` is 8b7e8245e229 (unlist_file() locks f_lock of
  a file closed under it);
- no new bug.

## Running it

    ln -s "$(git rev-parse --show-toplevel)/tools/tla2tools.jar" tla/
    cd tla && ./gen-cfgs.py && JOBS=2 ./check-all.sh 4
    ./collect-traces.sh

`check.sh <config> [workers]` runs one configuration; TLC_HEAP,
TLC_METADIR and TLC_FP override its defaults.
