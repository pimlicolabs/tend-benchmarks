# Authoring cases and implementations

Read `README.md` for what the benchmark measures and `CASES.md` for the cases.

## Layout of a case

```
cases/<id>/
  case.json        {"title", "summary", "tags": [...]}  (see "Fleet cases" for the two kinds of fleet case)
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
config to reach the v2 state. Apply it on a host in the v1 state. Include
additions, upgrades and plain settings changes in the suite. Tag a case
`removal` in `case.json` only if v2 drops a managed resource. Replacing
the contents of an existing resource is an update. Check retained resources
as well as anything that must disappear.

## Scripts

All case scripts run on the target as root, fed through `sudo bash -s -- <arg>`,
so they cannot read other files from the case directory.

- `verify.sh v1|v2` prints one line per check, `ok: <what>` or `FAIL: <what>`,
  and exits non-zero when any check fails. It checks only the observable end
  state, never how it was reached: no tool-specific paths, markers or state
  files; where the spec allows several equivalent forms (root's crontab or
  `/etc/cron.d`), it accepts each. v2 checks include any removals. It must not
  change the host and should finish in seconds.
- `drift.sh` makes the case's hand edits. Every edit must make `verify.sh v1`
  fail, so that "drift fixed" is measurable. It must never break ssh for `bench`.
- `reference.sh v1|v2` sets the state up imperatively (v2 runs on a host in
  the v1 state). It exists to prove that the spec is achievable and that
  `verify.sh` accepts it. `./bench reference <id> v1|v2 <host>` runs it.

Validate a case on a dev droplet:

```sh
./bench dev up spec-<id>                        # prints the address
./bench verify <id> v1 spec-<id>                # must FAIL on a fresh host
./bench reference <id> v1 spec-<id>
./bench verify <id> v1 spec-<id>                # PASS
./bench drift <id> spec-<id> && ./bench verify <id> v1 spec-<id>   # FAIL
./bench reference <id> v1 spec-<id> && ./bench verify <id> v1 spec-<id>  # PASS
./bench reference <id> v2 spec-<id>
./bench verify <id> v2 spec-<id>                # PASS
./bench dev down spec-<id>
```

## Implementations

How each tool runs (the harness passes connection and privilege settings;
implementations never set them):

| tool | entry | apply | dry run |
|---|---|---|---|
| tend | `main.hcl` | `tend apply -c <dir> --host bench@<ip> -y` | `tend plan --detailed-exitcode` |
| ansible | `playbook.yml` (`hosts: all`) | `ansible-playbook -i <ip>, -u bench playbook.yml` with `tools/ansible/ansible.cfg` (become, pipelining) | `--check --diff` |
| pyinfra | `deploy.py` | `pyinfra <ip> deploy.py --ssh-user bench --sudo -y` | `--dry --diff` |

Rules, the same for every tool:

- Write it the way an experienced practitioner of that tool would write it
  for production: idiomatic, clear, using the tool's own building blocks.
  No golfing to cut lines, no padding, no clever tricks a practitioner
  would not use. A comment only gives a reason that the code cannot show, in a
  line or two next to what it explains: no header that retells the config, no
  description of what a resource, task or operation does (comments are not
  counted).
- Only what ships with the tool: tend's built-in resource types and its own
  providers (`docker`, `postgres`; the harness passes `--provider` for those a
  config declares); Ansible's
  `ansible.builtin` and the collections bundled in the `ansible` package
  (`community.general`, `ansible.posix`, `community.docker`,
  `community.postgresql`, ...), no Galaxy roles; pyinfra's own operations and
  facts, no extra packages.
- One entry point plus the files it needs (templates, static files): the
  whole config is in `main.hcl`, `playbook.yml` or `deploy.py`. tend would
  read every `.hcl` file of the directory, but the configs are compared side
  by side, so each tool has one file. No roles or module layouts for a
  single-purpose config. Two cases are not single-purpose, and there the
  tool's own layout is used: directories that a tend fleet file or `module`
  names, with one `main.hcl` in each, Ansible roles or task files kept in the
  implementation directory, Python modules or functions for pyinfra.
  - `app-instances` measures reuse: an instance is defined once, in the tool's
    own unit of reuse, and used once per instance.
  - `fleet-roles` has a part for every host and one for each role.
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

## Fleet cases

There are two kinds.

**`fleet_of`.** `{"fleet_of": "users-ssh", ...}` in `case.json` and nothing
else in the directory: the case applies v1 of the named case to
`fleet_hosts` (`bench.json`) fresh hosts at once, then again as a no-op. The
harness lists the hosts for the tool: on the command line for Ansible and
pyinfra, in a fleet file it writes for tend.

**A fleet with roles.** `fleet-roles` is the one case of this kind. It is a
whole case, with `spec.md`, the three scripts and implementations of its own,
and it runs every step of a single-host scenario, each as one command of the
tool for all its hosts. Its `case.json` names the hosts:

```json
"fleet": {
  "v1": [{"name": "web-1", "role": "web"}, {"name": "web-2", "role": "web"}, {"name": "db-1", "role": "db"}],
  "v2": [{"name": "web-1", "role": "web"}, {"name": "web-2", "role": "spare"}, {"name": "db-1", "role": "db"}],
  "drift": ["web-1", "db-1"]
}
```

- `v1` and `v2` list the same hosts in the same order, with the role each
  has in that version. The first host of a scenario gets the first name, and
  so on. A run gives the case as many targets as the list has.
- Before each command of the tool, the harness copies the implementation
  directory (`cases/<id>/<tool>/v1` or `v2`) to a working copy and writes
  `hosts.json` there, for the version that is applied: a list of
  `{"name", "address", "role"}`, as Terraform would write it. The tool runs
  in that copy. The implementation reads the file in its tool's own way and
  holds no host name or address itself. `hosts.json` is never in the
  repository.
- `drift` names the hosts that `drift.sh` runs on.

The scripts of such a case run on one host and get the fleet as arguments:

```
verify.sh    v1|v2 <name> <name>:<address>:<role>...
drift.sh     v1    <name> <name>:<address>:<role>...
reference.sh v1|v2 <name> <name>:<address>:<role>...
```

`<name>` is the host the script runs on; then comes every host of
`hosts.json` for that version. `verify.sh` runs on every host and a step is
verified when it passes on all of them. `drift.sh` runs on the hosts under
`drift`, and each of them must then fail `verify.sh v1`.

How each tool runs (the harness passes connection and privilege settings, as
for every case):

| tool | entry | apply | dry run |
|---|---|---|---|
| tend | `fleet.hcl`, with the config directories it names | `tend apply -f fleet.hcl -y --ssh-option=-l --ssh-option=bench` | `tend plan -f fleet.hcl --detailed-exitcode` |
| ansible | `playbook.yml`, and `inventory.py` if the hosts come from an inventory script | `ansible-playbook [-i inventory.py] -u bench playbook.yml` with `tools/ansible/ansible.cfg` | `--check --diff` |
| pyinfra | `inventory.py` and `deploy.py` | `pyinfra inventory.py deploy.py --ssh-user bench --sudo -y` | `--dry --diff` |

- tend's fleet file gives `ssh` the address alone; the user comes from the
  harness.
- Ansible has no inventory plugin for a list in a JSON file. The author
  chooses: an executable inventory script, `inventory.py`, which the harness
  then passes with `-i`; or a first play on `localhost` that adds the hosts
  with `add_host`, and then the harness passes no inventory. `notes.json`
  says which and why.
- Values of a group go where the tool keeps them: `vars` of a `group` in
  tend's fleet file, `group_vars/` for Ansible, `group_data/` for pyinfra.

Validate the case on three dev droplets. The commands take the hosts
comma-separated, in the order of `case.json`:

```sh
for n in 1 2 3; do ./bench dev up spec-fleet-$n & done; wait
H=spec-fleet-1,spec-fleet-2,spec-fleet-3
./bench verify fleet-roles v1 $H                 # must FAIL on every fresh host
./bench reference fleet-roles v1 $H
./bench verify fleet-roles v1 $H                 # PASS
./bench drift fleet-roles $H && ./bench verify fleet-roles v1 $H   # FAIL on web-1 and db-1
./bench reference fleet-roles v1 $H && ./bench verify fleet-roles v1 $H   # PASS
./bench reference fleet-roles v2 $H
./bench verify fleet-roles v2 $H                 # PASS
for n in 1 2 3; do ./bench dev down spec-fleet-$n; done
```

Test an implementation with its scenario, as for any case:

```sh
./bench scenario <tool> fleet-roles $H --reset --logdir <dir outside the repository>
```

`./bench apply|check <tool> fleet-roles v1|v2 $H` runs one step.

## Static metrics of files in subdirectories

`./bench static` counts every file of an implementation directory, in
subdirectories too.

- A file under a directory named `files` is a static file, and one under
  `templates` a template, at the top or inside a role or module. A file that
  a tend `templatefile()` names is a template; the path is taken from the
  directory of the `.hcl` file that names it.
- Python in an Ansible implementation (an inventory script, a plugin) counts
  as code, as pyinfra's `inventory.py` does.
- The call of a reusable unit is not a step to read: a tend `module` block,
  an Ansible `include_role`, `import_role`, `include_tasks` or
  `import_tasks`, a role under `roles:`, a call of a Python function. The
  steps inside the unit are counted, once, where they are written.
- A tend `import` or `removed` block is a step to read, and a `removed`
  block with `on_remove = "delete"` is an explicit removal step, as a
  `state: absent` task is.
- What lists hosts is not a step either: the blocks of tend's `fleet.hcl` in
  a fleet case with roles, an inventory script, pyinfra's `inventory.py`.
  Their lines and characters count as code. An Ansible `add_host` task is a
  task and counts.
