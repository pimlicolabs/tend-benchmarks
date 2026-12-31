## How we review declarative configuration

Each case includes an AI review of how the three configurations express the
same requirements. Read it alongside the files and the v1 to v2 diff.
The review describes design choices. We give no points or overall grade.

- **Desired state.** Identify what the tool can enforce directly. A package
  declared present and a file declared absent both state a desired outcome.
  Ansible's `state: absent`, pyinfra's `present=False` and removal through
  tend's tracked state are equally valid. Say what the author must retain
  in the config and what depends on stored history.
- **Changes and ordering.** Explain what triggers a reload, restart or build
  and how the config expresses dependencies. A handler or a conditional
  operation can express a change just as a resource trigger can.
- **Commands.** When the author supplies a command, describe what checks the
  current state and when the command runs. Distinguish a read-only probe
  from a command that mutates the host. A count alone cannot tell us this.
- **Limits.** Identify behavior the config cannot preview, enforce or repair.
  Keep claims tied to the particular code and tool versions in the run.

Keep the three descriptions under `rationale` in `judgements.json` in sync
with the implementations. Use `notes.json` for details, workarounds and
known limitations. The results tables come solely from the recorded steps.
