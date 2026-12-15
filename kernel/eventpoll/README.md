# epoll

Models of fs/eventpoll.c.

| Model | What it models | Status |
|---|---|---|
| [`mainline/`](mainline/) | the list of the epitems that watch a file: its head, file->f_ep and what file->f_lock does for them, under EPOLL_CTL_ADD and EPOLL_CTL_DEL, close() of a watched file and of an eventpoll, and the reverse path check list and loop check of a nested EPOLL_CTL_ADD | mainline, at 4ee2c390d71c |

The layouts are described where they are defined, in
[`mainline/tla/EpollMain.tla`](mainline/tla/EpollMain.tla).
