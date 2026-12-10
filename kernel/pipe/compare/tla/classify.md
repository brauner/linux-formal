# Classified differences between the models

Every difference `diff.py` reports between two models has a line here,
keyed `<layout>:<model a>-<model b>`; one that hasn't is marked NEW.

- (a) intended: a behaviour the series or the design changes on purpose,
  with the commit (subject at work.pipe.mutex.legible a5847e22f0ed);
- (b) unintended: a behavioural change nobody asked for, with the trace
  and the code path (file:line at both SHAs); this is what the comparison
  is for;
- (c) model artifact: a difference the code doesn't have, with why.

## Differences found by diff.py

| Key | Class | What and why |
|---|---|---|

## Intended changes outside the models

The series changes these on purpose where no model looks; they are here so
that the list of intended changes is complete.

| Key | Class | What and why |
|---|---|---|
| `outside:private-pipe-charge` | (a) | "pipe: don't charge the private pipe of a task to its user": sendfile() and copy_file_range() through the private pipe no longer fail with -ENOMEM once the user is at fs.pipe-user-pages-hard |
| `outside:private-pipe-splice-read` | (a) | "splice: read into the private pipe when filling a pipe from a file": splice() from a file or a socket into a pipe reads into the task's private pipe first and moves the buffers over, so ->splice_read() never runs with the user pipe locked; modelled as such in the series (`F_*`), listed here for its effect on the private pipe's users |
