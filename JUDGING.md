# Judging declarativeness

Line counts and escape-hatch counts say how much a config holds, not how it
reads. The declarativeness score is a judgement: one reviewer model reads every
implementation against this rubric and scores it from 1 to 5. The scores and
their one-paragraph reasons are in `judgements.json`; re-run the judgement
when implementations change (see "Re-running" below).

## The question

How much of this implementation states the end state, and how much spells out
the steps to reach it?

## Rubric

Read v1 and v2 of the implementation, and the spec.

- **5**: Only the end state is written. Every part of the spec maps to a
  resource, module or operation that compares and converges on its own. The
  order follows from dependencies, not from the order of the text. Removing
  something in v2 is done by deleting its declaration.
- **4**: The end state with a few procedural seams: one or two guarded shell
  commands or an explicit removal step. Someone reading the file still sees
  what the host will look like.
- **3**: A mix: the main state is declarative, but a real share of the spec
  (a third or so) is done by shell commands with hand-written guards, by
  conditions on earlier steps' results, or by removal steps.
- **2**: Mostly steps: what to run and when to skip it, with declarative
  pieces in between.
- **1**: A shell script in another syntax.

What counts against an implementation, in every tool alike:

- a shell command (`exec`, `command`/`shell`, `server.shell`), more so when its
  guard re-implements a check the tool could have made;
- a removal written as its own step (`state: absent`, `present=False`, an
  `exec` whose command deletes), because the end state of v2 then depends on
  what v1 was;
- logic about the run rather than the host: conditions on whether an earlier
  step changed something, check-mode switches, facts read to decide what to do
  next (a restart or reload tied to a change is not one: see below);
- ordering that matters but is only expressed by position in the file.

What does not count: language syntax (YAML, HCL, Python), comments, names,
how long the file is, and whether the tool's own module is itself implemented
with commands underneath.

A restart or reload that is tied to a change does not count either, in any
tool: `restarted_by`, `reloaded_by` or `triggered_by` on a tend resource,
`notify` with a handler in Ansible, an operation under `_if=...did_change` in
pyinfra. No tool can know which files a service reads, or whether a change
needs a reload or a restart, so the author has to write that relation, and
each tool has its spelling for it. The same holds for the other actions a tool
has an operation for, such as `daemon_reload` or `apt.update`. What is
triggered still counts as what it is: an `exec`, a `command` or `shell` task
among the handlers and a `server.shell` under `_if` are shell commands. A
condition on an earlier step that decides anything else, such as whether a
download or a build runs, is still logic about the run. The exemption goes by
what is triggered, not by how it is spelled: `triggered_by` on an `exec` that
builds something is run logic like `when: checkout is changed`. A test of the
config before a reload (`nginx -t`) counts once, as the shell command it is.

Judge each tool by what it offers: a shell command is a shell command whether
the tool lacks a primitive or the author did not use one, but say which it is.

## Re-running

The judgement was made by one agent (`claude-fable-5-2`, high effort) with
this file, each case's `spec.md` and the six implementation directories as its
only input. It was told the scores would be published next to the measured
numbers and to apply the same rubric to every tool. To re-run, give a fresh
agent the same inputs and ask for `judgements.json` in the shape
`{case: {tool: {score, rationale}}}`.

When only some implementations change, only their scores are replaced, so a
new judge does not move the score of code that is the same. For tend main
`195d6397c367`, an Opus 5.6 agent (`claude-opus-5-6`) scored all 36 without
seeing the published scores, and the eight tend implementations that had
changed took its scores. It gave the unchanged Ansible, pyinfra and tend code
the published score everywhere but in four cases, where it gave pyinfra 3
instead of 4 (`baseline`, `binary-service`, `docker-compose`, `swap-sysctl`).
Those stay at 4.

For tend v0.4.0 one `claude-fable-5-2` agent scored 12 implementations: the
six tend ones whose code had changed, and the three tools of the two new cases,
`app-instances` and `fleet-roles`. It read this file, the specs and the code,
wrote its scores, and only then read the published scores and the authors'
notes; it changed nothing after that. The other 30 scores stay. Three tend
scores went up (`baseline` 3 to 4, `postgres` 3 to 5, `users-ssh` 4 to 5;
`binary-service`, `git-deploy` and `nginx-site` stay at 4).

Decided on 2026-12-29: a restart or reload tied to a change is no seam, in any
tool (the paragraph in the rubric). Scores made before that counted such a
relation against Ansible and pyinfra and, in older scores, against tend. A
fresh `claude-fable-5-2` agent (high effort) then scored the 25 implementations
whose code has such a relation, with the changed rubric, the specs and the code
as its only input, and compared with the published scores afterwards. 24 of its
25 scores are the published ones: in no Ansible or pyinfra implementation was
the relation the only seam (each also has a removal step, a shell command or a
fact read to decide what to do). Their texts were replaced by its texts.

It gave `firewall` for tend 5 instead of 4. The published 4 rests on the
default policies being lines of `/etc/default/ufw` (`file_line`) and not
arguments of the firewall resource; the new judge does not count a line edit,
which the rubric's list does not name, and points to `postgres` for tend, which
has 5 with the same construction. That score stays at 4, as the four pyinfra
scores above did, because the difference is not the rule's. It is the one open
question of this round.

For tend v0.6.0 a fresh reviewer scored the updated tend implementations of
`docker-compose` and `postgres` using the rubric, the specs and the v1 and v2
files. Both kept their score of 5. Pinning the providers adds no commands,
conditions or removal steps.
