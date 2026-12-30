# Working in this repository

Benchmarks of tend against Ansible and pyinfra. Read before changing anything:

- `README.md`: what is measured and why, the fairness rules, the caveats.
- `AUTHORING.md`: how a case and its implementations are written and validated.
- `JUDGING.md`: the declarativeness rubric behind `judgements.json`.

`./bench -h` lists every command.

## Rules

- **Droplets.** Create, rebuild and delete droplets only through `./bench`.
  It touches nothing but droplets tagged `tend-bench` (runs) or
  `tend-bench-dev` (authoring). The DigitalOcean account has other people's
  droplets and a 100-droplet limit; a run uses 12. Never delete a droplet by
  hand. After an interrupted run, `./bench infra down` removes its droplets;
  `./bench dev down <name>` removes a dev droplet. Before you finish, check
  that `./bench dev list` is empty and that no run droplets are left.
- **Fairness.** Every change to an implementation gets the same scrutiny
  whichever tool it is in. Never make one tool's case easier, or another's
  harder, to move a number. A harness change applies to all tools alike.
- **Results are data.** Never edit `results/`. A run that went wrong is
  deleted whole and run again, never patched.
- **Scratch files go outside the repository**, screenshots and browser logs
  included.

## Benchmark a new tend version

```sh
git -C ~/tend-workspace/tendctl fetch --tags
./bench run --tend-ref <ref> --label tend-<version>   # ~90 min: run it in the background
./bench site
```

When nothing but tend and its implementations changed since a full run, add
`--reuse <run-id>` (~20 min): Ansible and pyinfra are taken from that run.
It refuses if they could have changed.

The run prints a line per scenario and saves results after each one, so a
long run can be watched in its output. It deletes its droplets at the end.
For publication, replace the previous run directories in full with
`results/<run>/` (logs are ignored). Leave the recorded data intact.
Commit the results, then update the web app (below).

If tend's CLI output or flags changed, fix the tend adapter in
`harness/tools.py` first. It reads "No changes: the host matches the
config.", the "Plan: …" counts, and the exit codes of `plan
--detailed-exitcode` and `apply -y`. Check it on one case before a full run:
`./bench dev up t && ./bench scenario tend firewall t --reset && ./bench dev down t`.

## Change an implementation

For example, when a new tend resource replaces an `exec` workaround:

1. Edit `cases/<case>/<tool>/v1` and `v2`, following `AUTHORING.md`.
2. Pass the scenario on a fresh droplet:
   `./bench dev up t && ./bench scenario <tool> <case> t --reset --logdir /tmp/x && ./bench dev down t`.
   `--reset` takes dev droplet names, not addresses. `fleet` and `fleet-roles`
   take three, comma-separated.
3. Update the case's entries in `notes.json` (what is missing now, review
   notes) and `judgements.json` (re-score with `JUDGING.md`). Nothing
   regenerates them, and they describe the code shown on the site.
4. Commit on its own, so runs before and after it are told apart by the
   Bench commit on the site's Runs page.

## Change the harness

Smoke-test it with a small real run, then delete that run's results:
`./bench run --cases firewall --reps 1 --pool-size 1 --label smoke`. A change
that touches cases with several hosts needs one of those too, and a pool of 3:
`--cases fleet,fleet-roles --pool-size 3` (12 droplets).
Verify-script timing is not part of a step's time; only the tool's own
command is timed.

## Web app

`./bench site` builds `web/dist/` from `results/`, and for each run the
`cases/` of the commit it ran from, with `notes.json` and `judgements.json`
from the newest commit whose `cases/` is the same. So commit a correction to
the notes before building, and run only from a clean checkout. When `cases/`
has changed since the newest run, the Configs page shows it as it is now,
marked as not benchmarked yet. Preview the app with
`python3 -m http.server -d web/dist`.

For tendctl.dev use `./bench site --release`. It publishes the most recent
run of the highest benchmarked tend release, keeps the current Configs view
and refuses uncommitted cases or a dirty or incomplete selected run.
On a fresh checkout, run `./bench tools install --tool ansible` first for
the static counts. Merge results with the measured commits still
reachable. Pushing cases, results, viewer or publication workflow changes to main
runs `publish-site.yml` and attaches `benchmarks.tar.gz` to a release tagged
`site-<commit>`. For changes to the method or notes alone, run
`gh workflow run publish-site.yml --ref main` after merging.
The tendctl repository proposes a pin for review after the release is public.
Publishing a site never starts a benchmark run.
