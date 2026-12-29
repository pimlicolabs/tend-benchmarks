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
  commands, an explicit removal step, a handler or a trigger wired by hand.
  Someone reading the file still sees what the host will look like.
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
  next;
- ordering that matters but is only expressed by position in the file.

What does not count: language syntax (YAML, HCL, Python), comments, names,
how long the file is, and whether the tool's own module is itself implemented
with commands underneath.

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

One reading of the rubric decides three of tend's 5s (`postgres`, `users-ssh`,
`app-instances`). `restarted_by` or `reloaded_by` on a declared service was
counted as a dependency between two declarations, not as "a trigger wired by
hand": it adds no step of its own, and tend keeps the action due until it ran.
A handler, an operation under `_if=...did_change` and an `exec` with a trigger
are steps, and count, in every tool. With the strict reading, where any trigger
that is written out is a seam, those three would be 4.
