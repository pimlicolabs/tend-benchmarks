# Configuration management benchmarks for tend, Ansible and pyinfra

[View the benchmark results](https://tendctl.dev/benchmarks/) or
[compare the configs side by side](https://tendctl.dev/benchmarks/#configs).
We measure how long [tend](https://tendctl.dev/), Ansible and pyinfra take
to configure Ubuntu 24.04 servers, run again with nothing to change, repair
drift and apply config edits. Seven edits add or update resources. Seven
also remove something.

Each tool runs on fresh DigitalOcean droplets. The same scripts check the
result for all three tools. Fourteen cases exercise a full sequence of
changes, including one on a fleet of three. A separate fleet case measures
just the first deploy and a second apply across three hosts.

See [what is measured](https://github.com/pimlicolabs/tend-benchmarks#what-is-measured)
and the [caveats](https://github.com/pimlicolabs/tend-benchmarks#caveats)
before drawing conclusions from the timings.

## Run the benchmarks

Needs `doctl` (authenticated), `uv`, `rsync`, `ssh` and Python 3.11+ on the
machine that starts the run, and a clone of tend at the path in `bench.json`
(`~/tend-workspace/tendctl`). Go is downloaded to `.tools/` at the version tend's `go.mod` asks
for; the benchmark makes its own ssh key in `.state/` on first use.

```sh
./bench tools install                  # once per machine: pinned Ansible and pyinfra, tend built from its repo
./bench run --label baseline           # droplets up, every case x tool x repetition, droplets down
./bench site                           # results web app in web/dist/
python3 -m http.server -d web/dist 8000
```

The [public benchmarks](https://tendctl.dev/benchmarks/) show the newest
tend release we have measured. Each case includes the files, notes and
measurements for that run. If the configs have since changed, Configs marks the
new files as unmeasured.

To benchmark another tend version, run
`./bench run --tend-ref <ref> --label tend-<version>` and then `./bench site`.
The current configs need a tend ref that includes
[package and port lists](https://github.com/pimlicolabs/tendctl/pull/123).
When you have several runs locally, the header
lets you select two to compare. Keep the implementations, droplet sizes
and other tools' versions fixed to isolate the effect of a tend change.

If only tend and its implementations changed, add `--reuse <run>`: it runs
tend alone and takes Ansible's and
pyinfra's scenarios from that run. It refuses when their implementations,
the specs, the scripts, the steps, preview isolation, the versions or the Ubuntu image differ.
The site says when they were measured. The tools were then not timed on the
same day: four days apart, Ansible's and pyinfra's own totals differed by up
to 9%, so do not read more into a smaller difference.

When a tend release adds a resource that replaces a workaround here (see
the individual case notes), update the tend implementation in a
commit of its own and re-run. Each run records the commit of this repository
it ran from, shown on the Runs page, so runs before and after the change
are not mistaken for the same comparison.

To preview the public site with existing results, run `./bench site --release`
and serve `web/dist/` as above. The release build uses Node.js to render the
overview into HTML. Use a full clone of this repository and fetch
the tags in the tend checkout named in `bench.json`. On a fresh checkout run
`./bench tools install --tool ansible` first to count tasks in the current
playbooks. The release build selects the last run of the highest measured
`vMAJOR.MINOR.PATCH` tag. It requires committed configs and a complete, clean
run. The local build includes all runs in `results/`.

## What is measured

The fourteen full cases each have an initial config (v1), hand edits on the
host (drift) and a revised config (v2). Seven revisions add or change things
without dropping a managed resource. They include a package addition, a
Docker image upgrade, a new database and kernel tuning. Seven revisions
also remove something, from one firewall rule to a whole service. A change
to the contents of a checkout counts as a revision, because the checkout
itself remains managed. `CASES.md` lists the workloads.

In a full run, every tool runs every case three times. Each fresh preview
uses a separate, freshly prepared target or fleet. The first deploy starts
on another clean installation, even if the preview failed. All later steps
in that repetition use the deployment hosts.

| step | what it does | what it shows |
|---|---|---|
| Preview on a fresh host | dry run of v1 (`tend plan`, `ansible-playbook --check`, `pyinfra --dry`) | can the tool show a first deploy before making it |
| First deploy | apply v1, then `verify.sh v1` | whether the host meets the spec on first deploy |
| No-op apply | apply v1 again | idempotency (nothing may change) and the cost of a run with nothing to do |
| Clean check | dry run of v1 on the converged host | the baseline for the drift check: it should report nothing |
| Drift check | `drift.sh` edits the host by hand (and `verify.sh v1` must then fail), then a dry run | whether the completed plan reports more changes than on the clean host |
| Drift repair | apply v1, then `verify.sh v1` | does applying undo them |
| Change | apply v2, then `verify.sh v2` | time to apply an edit and whether the result meets the revised spec |
| No-op after the change | apply v2 again | idempotency of the edited config |

Most cases are one piece of a server. Two look at how a config is organised:

- **`app-instances`**: one small service, defined once and run as three
  instances on one host, each with its own user, page, port and unit. It
  shows what each tool offers to write something once and use it several
  times (a tend module, an Ansible role, a pyinfra function), and what an edit
  costs then: one line that must reach every instance, one instance that
  moves, one that is new, one that goes away whole.
- **`fleet-roles`**: three hosts from a JSON file as Terraform would write it,
  each with a role. It shows how each tool takes its hosts from data, gives
  a group its own config and values, tells hosts about each other, and what
  happens on a host that leaves its role. It runs all the steps above, each
  as one command of the tool for the three hosts, and `verify.sh` runs on
  every host.

The shorter **`fleet`** case runs only the first deploy and repeat of
`users-ssh` v1 on three fresh hosts. It reuses that case's implementations.

In both, every tool gets the three hosts in one command and works on them side
by side. In `fleet` the harness lists them: for Ansible and pyinfra on the
command line, for tend in a fleet file that it writes, with the same config
directory for each host. In `fleet-roles` each implementation reads the same
`hosts.json` in its tool's own way.

### Reading the results

- **Verified applies.** A first deploy, repair or config edit counts when
  the command succeeds and `verify.sh` passes on every target. The fractions
  count attempts, including repetitions. With three repetitions there are
  45 first deploys, 42 repairs and 42 edits per tool. The harness stops
  after an unverified apply. Skipped steps have no result.
- **Repeat applies.** We count completed runs that report zero changes.
  These are the tools' own reports. They can miss unreported writes.
- **Previews.** We count completed fresh and post-drift previews, and empty
  clean previews. We also count how often the reported changes increased
  after drift, only for pairs with both counts available and drift verified
  on the host. A command can show a partial diff before it stops. A higher
  count alone cannot tell us which edits a plan caught.

### Reading the timings

Only the tool command is timed. Host setup, verification and deliberate
drift are outside that interval. Applies must pass verification. Repeat
applies and clean previews must report zero changes. Other previews must
finish. Each row shows the median and range of eligible times for one case.
The overview includes a case in a step's summary only if every tool has
eligible timings for all repetitions of that step.

The default is the median of case medians for twelve single-host workloads.
The 100-file test and both three-host tests have separate views. Select
all cases to include them, or compare edits with and without removal.
These groups contain different workloads, so their difference cannot
isolate the cost of deleting a resource. The optional sum of case medians
is sensitive to individual slow cases. The run history uses sums of
available medians for shared cases.

Each run records command times, exit status, reported changes, verification
and CPU steal on the controller and targets. A dash means no observation.

### Reading the configs

Static metrics, from the implementation files (`./bench static`):

- **Lines**: non-blank, non-comment lines of code (HCL, YAML, Python) and
  templates. Static files copied unchanged (scripts, keys, HTML) are counted
  separately, since they are the same for every tool.
- **Characters**: non-whitespace characters of code and templates, a check
  against trading lines for longer ones.
- **Steps to read**: resources (tend), tasks and handlers (Ansible),
  operations (pyinfra). The call of a module, role, task file or function is
  not one: the steps inside it are counted, once, where they are written. Nor
  is what lists hosts (a fleet file, an inventory); its lines do count.
- **Shell escape hatches**: tend `exec`, Ansible `command`/`shell`/`raw`/`script`,
  pyinfra `server.shell`/`server.script`. Each is a place where the tool knows
  nothing about the state and the author has to make it idempotent.
- **Edit size**: lines added plus removed from v1 to v2.
- **Explicit removal steps** in v2: `state: absent` tasks, `present=False`
  operations, tend `removed` blocks with `on_remove = "delete"`, and shell
  commands that remove something. Explicit absence is a desired state.
  This count describes the edit. We discuss how each config works in the
  individual case reviews.

## Fairness

- **Same machines, rotated.** A run has three lanes, each a controller
  droplet with a pool of three targets, all the same size (`s-1vcpu-2gb`) in
  the same region (`fra1`). Every controller has every tool. In repetition
  *r*, lane *i* runs tool (*i* + *r*) mod 3 for every case, so over three
  repetitions each tool runs once on each lane: a slow droplet slows every
  tool equally. The lanes run at the same time, so the tools share the time of
  day. Each droplet's speed is recorded (a SHA-256 calibration) and so is CPU
  steal during each scenario.
- **Same starting state.** Every scenario starts on a target just rebuilt from
  the same Ubuntu 24.04 image. cloud-init has finished; background jobs that
  run apt or burn CPU are stopped (apt's daily timers, unattended-upgrades,
  the droplet agent's updater, update-notifier, fwupd, man-db); the package
  lists are fresh but apt's update stamp is two hours old, so every tool that
  refreshes lists older than an hour does so once in its first deploy, as
  tend does. Every tool connects as a `bench` user with passwordless sudo
  through the same ssh client config.
- **Same checks.** `verify.sh` checks the end state only, never how it was
  reached; it is written against the spec before any implementation exists,
  and validated with a plain bash reference implementation.
- **Idiomatic code.** Each implementation was written as a strong
  practitioner of that tool would write it for production, using only what
  ships with the tool (Ansible's bundled collections, pyinfra's operations,
  tend's resource types and its own providers, `docker` and `postgres`), and
  then reviewed against the other two for
  equivalence and idiom: no strawman verbosity, no golfing. Where a tool has
  no building block for a job, its escape hatch is used and the gap recorded.
- **Recommended settings.** Ansible runs with its default ssh arguments
  (compression, ControlPersist) plus pipelining, its documented speed
  setting, and become via `ansible.cfg`; pyinfra with `--sudo` and `-y`; tend
  with `--yes`. Each Ansible run gets a fresh ssh control socket, so no step
  reuses the previous step's connection (tend and pyinfra open their own
  every run).

## Caveats

- **Noise.** One region, one droplet size, shared-CPU droplets, three
  repetitions: differences under roughly 15–20% are within the noise. Compare
  medians, and compare runs made with the same `bench.json`.
- **Times include overhead.** Each command pays for startup and the facts
  it gathers. A fresh preview and a first deploy each include tend's
  initial agent and provider uploads. Later steps may reuse target caches.
  The controller stays up across cases. Earlier runs that used a preview on
  the deployment host are labelled in the viewer.
- **Providers.** The Docker and PostgreSQL configs pin released providers so
  you can run them directly. For the benchmark, the harness builds both from
  the same commit as tend and supplies them with `--provider`. The timings
  include the upload to the target and exclude the build.
- **Different defaults.** `tend apply` always plans first; `pyinfra -y` skips
  its change detection; Ansible does neither. Ansible and pyinfra install a
  list of packages in one call; tend does so for package resources that
  follow each other in a run. tend refreshes the package lists in every
  apply that installs something.
- **Same-datacentre controller.** Round trips under a millisecond understate
  what Ansible's and pyinfra's per-task round trips, and tend's agent upload,
  cost from a laptop or a CI runner elsewhere.
- **Change counts.** The tools use different units. Ansible's
  `changed_when: false` can hide work, tend plans may include undecided
  operations and pyinfra plans can defer conditional work. Compare each
  tool with its own clean baseline.
- **Workload mix.** Half the full cases include removals. This is a design
  choice to expose both kinds of edit. Real deployments may have a very
  different mix. The 100-file case deliberately repeats one operation.
- **Static metric asymmetries.** Ansible `name:` lines count, tend's
  explanatory comments do not. A tend `exec` holds up to three shell snippets
  (`command`, `unless`, `undo`) but counts as one escape hatch; a read-only
  Ansible probe (`changed_when: false`) counts as one, a pyinfra
  `host.get_fact(Command, ...)` does not. Lines starting with `#` inside
  heredocs and YAML block scalars are dropped as comments.
- **Not exercised:** apt lock contention (tend waits ten minutes for the lock,
  Ansible a minute, pyinfra fails at once), large fleets (three hosts on a
  one-vCPU controller say little about scaling), hosts far away.
- **AI-written implementations.** AI agents wrote and reviewed the
  implementations. `notes.json` records gaps, limitations and review
  findings. We welcome simpler, idiomatic examples that meet the same spec.
- **A case passes or fails on `verify.sh`,** which is only as complete as the
  spec. Read both on each case's page.
- **Reproducibility.** The image slug moves to new builds; each run records
  the image id it got. Python and every installed package version are
  recorded per run.

## Repository

```
bench               the command line (./bench -h)
bench.json          droplet sizes, region, repetitions, pinned tool versions
harness/            droplets (doctl), tool adapters, the scenario, the run, static metrics, the site
tools/ansible/      ansible.cfg shared by every Ansible implementation
cases/<id>/         spec.md, verify.sh, drift.sh, reference.sh, and tend/ ansible/ pyinfra/ v1 and v2
                    (fleet-roles: with a fleet.hcl or inventory.py; fleet: only case.json)
notes.json          per case and tool: attempts, gaps, limitations, review findings
judgements.json     per case and tool: how the config expresses state
results/<run>/      results.json per run (tool output per step in logs/, not committed)
web/src/            the web app; ./bench site writes web/dist/
CASES.md            the cases and their briefs
AUTHORING.md        how to write a case or an implementation
JUDGING.md          how we review the configs
AGENTS.md           how agents (and people) run and change the benchmark
```

Droplets are created with `doctl` (it must be authenticated) and tagged
`tend-bench` (runs) or `tend-bench-dev` (authoring); the harness only touches
droplets with those tags. `./bench infra down --all` deletes them all.
