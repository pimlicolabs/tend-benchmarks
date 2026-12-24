# Authoring cases and implementations

Read `README.md` for what the benchmark measures and `CASES.md` for the cases.

## Layout of a case

```
cases/<id>/
  case.json        {"title", "summary", "tags": [...]}  (fleet: {"fleet_of": "baseline", ...})
  spec.md          the tool-agnostic definition: v1, v2, drift, notes
  verify.sh        checks the end state:  verify.sh v1|v2
  drift.sh         hand edits made after v1 is applied
  reference.sh     plain bash that produces the state (validates verify.sh; not benchmarked)
  files/           inputs every implementation copies, such as public keys (optional)
  tend/v1/ tend/v2/          *.hcl, plus files and templates
  ansible/v1/ ansible/v2/    playbook.yml, plus templates/ and files/
  pyinfra/v1/ pyinfra/v2/    deploy.py, plus templates/ and files/
```

`v2/` is a full copy of `v1/` edited the way a person would edit their
config to reach the v2 state, including whatever the tool needs to remove
what v1 created. Applying v2 always happens on a host in the v1 state.

## Scripts

All case scripts run on the target as root, fed through `sudo bash -s -- <arg>`,
so they cannot read other files from the case directory.

- `verify.sh v1|v2` prints one line per check, `ok: <what>` or `FAIL: <what>`,
  and exits non-zero when any check fails. It checks only the observable end
  state, never how it was reached: no tool-specific paths, markers or state
  files; where the spec allows several equivalent forms (root's crontab or
  `/etc/cron.d`), it accepts each. v2 checks include the removals. It must not
  change the host and should finish in seconds.
- `drift.sh` makes the case's hand edits. Every edit must make `verify.sh v1`
  fail, so that "drift fixed" is measurable. It must never break ssh for `bench`.
- `reference.sh v1|v2` sets the state up imperatively (v2 runs on a host in
  the v1 state). It exists to prove that the spec is achievable and that
  `verify.sh` accepts it.

Validate a case on a dev droplet:

```sh
./bench dev up spec-<id>                        # prints the address
./bench verify <id> v1 spec-<id>                # must FAIL on a fresh host
./bench sh spec-<id> cases/<id>/reference.sh v1
./bench verify <id> v1 spec-<id>                # PASS
./bench drift <id> spec-<id> && ./bench verify <id> v1 spec-<id>   # FAIL
./bench sh spec-<id> cases/<id>/reference.sh v1 && ./bench verify <id> v1 spec-<id>  # PASS
./bench sh spec-<id> cases/<id>/reference.sh v2
./bench verify <id> v2 spec-<id>                # PASS
./bench dev down spec-<id>
```

## Implementations

How each tool runs (the harness passes connection and privilege settings;
implementations never set them):

| tool | entry | apply | dry run |
|---|---|---|---|
| tend | `*.hcl` in the directory | `tend apply -c <dir> --host bench@<ip> -y` | `tend plan --detailed-exitcode` |
| ansible | `playbook.yml` (`hosts: all`) | `ansible-playbook -i <ip>, -u bench playbook.yml` with `tools/ansible/ansible.cfg` (become, pipelining) | `--check --diff` |
| pyinfra | `deploy.py` | `pyinfra <ip> deploy.py --ssh-user bench --sudo -y` | `--dry --diff` |

Rules, the same for every tool:

- Write it the way an experienced practitioner of that tool would write it
  for production: idiomatic, clear, using the tool's own building blocks.
  No golfing to cut lines, no padding, no clever tricks a practitioner
  would not use. Comments only where a practitioner would put them (they are
  not counted).
- Only what ships with the tool: tend's built-in resource types and its own
  providers (`docker`, `postgres`; the harness passes `--provider` for those a
  config declares); Ansible's
  `ansible.builtin` and the collections bundled in the `ansible` package
  (`community.general`, `ansible.posix`, `community.docker`,
  `community.postgresql`, ...), no Galaxy roles; pyinfra's own operations and
  facts, no extra packages.
- One entry point plus the files it needs (templates, static files). No
  roles or module layouts for a single-purpose config.
- Values a case gets from the environment (`BENCH_DB_PASSWORD`) are read
  from the environment.
- Where the tool has no building block for something, use its escape hatch
  (tend `exec`, Ansible `command`/`shell`, pyinfra `server.shell`) the way a
  practitioner would: guarded so it is idempotent. Record the missing
  primitive as a gap.

Test with the scenario the benchmark runs:

```sh
./bench dev up <id>-<tool>
./bench scenario <tool> <id> <id>-<tool> --reset --logdir /tmp/.../logs
```

Every property in its summary should be true. When one cannot be true for
the tool without code a practitioner would not write (Ansible's check mode
cannot preview a first deploy that installs a package and then configures
it; a tool cannot see a kind of drift), leave it false and say why. Destroy
the droplet when done: `./bench dev down <id>-<tool>`.

Useful: `./bench apply|check <tool> <id> v1|v2 <host>`, `./bench verify`,
`./bench drift`, `./bench ssh <host> <cmd>`, `./bench sh <host> <script>`.
