# The epitems of a watched file with a lock of their own

Status: proposed, on top of 4ee2c390d71c in the vfs tree.

epoll doesn't take `file->f_lock` anymore. struct epitems_head carries a
spinlock for its list, and the head lives as long as the file that
points at it:

- an eventpoll has its head in its struct eventpoll, and f_ep points at
  it from its creation;
- any other file gets one from its first EPOLL_CTL_ADD: racing ADDs
  install theirs in f_ep with cmpxchg() and the losers free theirs;
- f_ep doesn't change again until `__fput()`, where
  eventpoll_release_file() empties the list, clears f_ep and frees the
  head.

Everybody who touches a head holds its file: EPOLL_CTL_ADD and DEL by
fdget(), ep_remove() by epi_fget(), eventpoll_release_file() is
`__fput()` itself, and a head on the reverse path check list has its
file pinned by list_file(). So a head is never freed under anybody,
there is no dead head to recheck for, unlist_file() only unlinks the head
and drops the pin, and clear_tfile_check_list() needs no RCU read-side
section.

| Method | Directory | What it covers |
|---|---|---|
| TLA+ (TLC) | [`tla/`](tla/) | the same tasks, steps, memory and layouts as [`../mainline/tla/`](../mainline/), with the protocol above |

What is modelled and what is left out is the same as in
[`../mainline/README.md`](../mainline/README.md), and so are the
property names, see [`../README.md`](../README.md). `FepNullUnwatched`
has no counterpart: here f_ep stays until `__fput()`.

## Results

All 54 configurations come out as expected, see
[`tla/RESULTS.txt`](tla/RESULTS.txt) and [`tla/traces/`](tla/traces/):

- with every protection on, all properties hold in all 14 layouts, also
  with the walks three levels deep, and every task gets through under
  weak fairness;
- head->lock around the add and the del (`ListExclusive`), the cmpxchg()
  that installs f_ep (`Registered`), the pin of list_file(), now also on
  the head (`NoUAF`: `__fput()` frees a listed head without it), the RCU
  freeing of epitems and eventpolls and the RCU read-side sections of the
  walks (`NoUAF`) and tep->mtx (`FastAddUnwatched`) are load-bearing;
- EP_UNACTIVE_PTR is load-bearing only for list_file()'s "already
  listed" test (`no_sentinel_diamond`: a file the loop check reaches
  twice is linked to itself); nothing frees a head on the list anymore
  (`no_sentinel` passes);
- as in mainline, the lock around eventpoll_release_file()'s look at the
  first epitem breaks nothing when taken away;
- with epi_fget() replaced by the epi->dying scheme of the code before
  a6dc643c6931 (`no_epi_fget`, `no_epi_fget_plain`) every property still
  holds: the remover never publishes a NULL f_ep, so `__fput()` can't
  skip eventpoll_release_file() under it, and eventpoll_release_file()
  frees nothing before it got every epitem off the list under the
  remover's ep->mtx. epi_fget() stays; it is just no longer what makes
  ep_remove() memory safe.

## Running it

As in [`../mainline/README.md`](../mainline/README.md).
