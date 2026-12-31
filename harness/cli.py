"""./bench: the benchmark's command line. Run ./bench -h for the commands."""
import argparse
import json
import os
import sys
import threading

from . import do, scenario, ssh, targets, tools
from .paths import case_dir, case_meta, impl_dir, list_cases


def _dev(name):
    return name if name.startswith("tb-dev-") else f"tb-dev-{name}"


def cmd_tools_install(a):
    ssh.write_ssh_config()
    names = [a.tool] if a.tool else tools.TOOL_NAMES
    for n in names:
        t = tools.get(n)
        info = t.install(ref=a.tend_ref, repo=a.tend_repo) if n == "tend" else t.install()
        print(n, json.dumps(info))


def cmd_dev(a):
    name = _dev(a.name) if a.name else None
    if a.action == "list":
        for d in do.list_droplets(do.DEV_TAG):
            print(d["name"], d["ip"], d["status"])
        return
    if a.action == "up":
        d = targets.create(name, tag=do.DEV_TAG)
        print(d["ip"])
        return
    d = do.find(name, do.DEV_TAG)
    if d is None:
        sys.exit(f"no dev droplet {name}; ./bench dev up {a.name}")
    if a.action == "ip":
        print(d["ip"])
    elif a.action == "reset":
        targets.reset(d)
        print(d["ip"])
    elif a.action == "down":
        do.delete(d["id"])
        print(f"deleted {name}")


def _host(h):
    """A dev droplet name or an address."""
    if h[0].isdigit():
        return h
    d = do.find(_dev(h), do.DEV_TAG)
    if d is None:
        sys.exit(f"no dev droplet {h}")
    return d["ip"]


def _hosts(names):
    """Hosts, comma-separated: one, or for a fleet case its hosts in the
    order of case.json."""
    return [_host(h) for h in names.split(",")]


def cmd_apply(a, kind):
    ssh.write_ssh_config()
    t = tools.get(a.tool)
    hosts = _hosts(a.host)
    inv = scenario.inventory(a.case, a.version, hosts)
    r = getattr(t, kind)(impl_dir(a.case, a.tool, a.version), hosts, 1800, **({"inventory": inv} if inv else {}))
    print(r["output"])
    print(f"[bench] {kind}: ok={r['ok']} exit={r['exit']} seconds={r['seconds']:.1f} changes={r['changes']}")
    sys.exit(0 if r["ok"] else 1)


def cmd_verify(a):
    rs = scenario.verify_all(a.case, a.version, _hosts(a.host))
    ok = all(r["ok"] for r in rs)
    print("PASS" if ok else "FAIL\n" + "\n".join(f for r in rs for f in r["failures"]))
    sys.exit(0 if ok else 1)


def cmd_drift(a):
    ok, out, _ = scenario.drift_all(a.case, _hosts(a.host))
    print(out)
    sys.exit(0 if ok else 1)


def cmd_reference(a):
    """A case's reference.sh on its host, or in a fleet case with roles on
    every host, with the arguments verify.sh gets there."""
    hosts = _hosts(a.host)
    inv = scenario.inventory(a.case, a.version, hosts)
    ok = True
    for i, h in enumerate(hosts):
        args = scenario.script_args(a.version, inv, inv[i]["name"]) if inv else a.version
        o, out = scenario.run_script(h, os.path.join(case_dir(a.case), "reference.sh"), args)
        print(out)
        ok = ok and o
    sys.exit(0 if ok else 1)


def cmd_scenario(a):
    ssh.write_ssh_config()
    hosts = [_host(h) for h in a.hosts.split(",")]
    if a.reset:
        drops = [do.find(_dev(h), do.DEV_TAG) for h in a.hosts.split(",")]
        if None in drops:
            sys.exit("--reset takes dev droplet names (./bench dev list), not addresses")
        # side by side: a fleet case has several
        threads = [threading.Thread(target=targets.reset, args=(d,)) for d in drops]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
    r = scenario.Scenario(a.tool, a.case, hosts, logdir=a.logdir).run(a.phase)
    r["summary"] = scenario.summarize(r)
    if a.json:
        with open(a.json, "w") as f:
            f.write(scenario.dump(r))
    print(json.dumps(r["summary"], indent=2))
    sys.exit(0 if not r.get("error") and all(r["summary"].values()) else 1)


def cmd_ssh(a):
    ssh.write_ssh_config()
    p = ssh.ssh(targets.dest(_host(a.host)), " ".join(a.command) or "bash -l", capture=False, check=False)
    sys.exit(p.returncode)


def cmd_run_script(a):
    """Run a script file on a host as root: ./bench sh HOST FILE [ARGS...]"""
    with open(a.file) as f:
        body = f.read()
    p = ssh.ssh(targets.dest(_host(a.host)), "sudo bash -s -- " + " ".join(a.args), input=body,
                capture=False, check=False)
    sys.exit(p.returncode)


def cmd_cases(a):
    for c in list_cases():
        m = case_meta(c)
        print(f"{c:18} {m.get('title', '')}")


def cmd_static(a):
    from . import static
    static.main(a)


def cmd_run(a):
    from . import run
    run.main(a)


def cmd_collect(a):
    from . import run
    r = run.collect(a.run)
    print(f"{len(r['scenarios'])} scenarios in {a.run}/results.json")


def cmd_site(a):
    from . import site
    site.main(a)


def cmd_infra_down(a):
    for tag in ([do.TAG, do.DEV_TAG] if a.all else [do.TAG]):
        for d in do.list_droplets(tag):
            do.delete(d["id"])
            print("deleted", d["name"])


def main(argv=None):
    p = argparse.ArgumentParser(prog="bench", description=__doc__)
    sub = p.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("tools", help="install the pinned tool versions under .tools/")
    s.add_argument("action", choices=["install"])
    s.add_argument("--tool", choices=tools.TOOL_NAMES)
    s.add_argument("--tend-ref", help="git ref of the tend repository to build (default: bench.json)")
    s.add_argument("--tend-repo", help="path of the tend repository (default: bench.json)")
    s.set_defaults(f=cmd_tools_install)

    s = sub.add_parser("dev", help="authoring droplets (tag tend-bench-dev): up, reset, ip, down, list")
    s.add_argument("action", choices=["up", "reset", "ip", "down", "list"])
    s.add_argument("name", nargs="?")
    s.set_defaults(f=cmd_dev)

    for kind in ("apply", "check"):
        s = sub.add_parser(kind, help=f"{kind} one implementation on one host, from this machine")
        s.add_argument("tool", choices=tools.TOOL_NAMES)
        s.add_argument("case")
        s.add_argument("version", choices=["v1", "v2"])
        s.add_argument("host", help="dev droplet name or address (a fleet case with roles: all of them, comma-separated)")
        s.set_defaults(f=lambda a, k=kind: cmd_apply(a, k))

    s = sub.add_parser("verify", help="run a case's verify.sh on a host")
    s.add_argument("case")
    s.add_argument("version", choices=["v1", "v2"])
    s.add_argument("host")
    s.set_defaults(f=cmd_verify)

    s = sub.add_parser("drift", help="run a case's drift.sh on a host")
    s.add_argument("case")
    s.add_argument("host")
    s.set_defaults(f=cmd_drift)

    s = sub.add_parser("reference", help="run a case's reference.sh on a host")
    s.add_argument("case")
    s.add_argument("version", choices=["v1", "v2"])
    s.add_argument("host")
    s.set_defaults(f=cmd_reference)

    s = sub.add_parser("scenario", help="run the full benchmark scenario for one tool and case")
    s.add_argument("tool", choices=tools.TOOL_NAMES)
    s.add_argument("case")
    s.add_argument("hosts", help="dev droplet name(s) or address(es), comma-separated")
    s.add_argument("--phase", choices=["all", "preview", "deploy"], default="all",
                   help="fresh preview only, deploy and subsequent steps, or both on the same hosts")
    s.add_argument("--reset", action="store_true", help="rebuild the dev droplet(s) first")
    s.add_argument("--json", help="write the full result here")
    s.add_argument("--logdir", help="write each step's tool output here")
    s.set_defaults(f=cmd_scenario)

    s = sub.add_parser("ssh", help="run a command on a host as bench (no command: a shell)")
    s.add_argument("host")
    s.add_argument("command", nargs=argparse.REMAINDER)
    s.set_defaults(f=cmd_ssh)

    s = sub.add_parser("sh", help="run a local script file on a host as root")
    s.add_argument("host")
    s.add_argument("file")
    s.add_argument("args", nargs="*")
    s.set_defaults(f=cmd_run_script)

    s = sub.add_parser("cases", help="list the cases")
    s.set_defaults(f=cmd_cases)

    s = sub.add_parser("static", help="static metrics of every implementation (lines, escapes, diff)")
    s.add_argument("--out", help="write JSON here (default: print)")
    s.set_defaults(f=cmd_static)

    s = sub.add_parser("run", help="benchmark run on controller and target droplets")
    s.add_argument("--cases", help="comma-separated (default: all)")
    s.add_argument("--tools", help="comma-separated (default: all)")
    s.add_argument("--reps", type=int, help="repetitions per case (default: bench.json)")
    s.add_argument("--tend-ref", help="git ref of tend to benchmark (default: bench.json)")
    s.add_argument("--tend-repo", help="path of the tend repository (default: bench.json)")
    s.add_argument("--label", help="run label, e.g. tend-v0.3.0")
    s.add_argument("--pool-size", type=int, help="targets per tool (default: bench.json)")
    s.add_argument("--reuse", metavar="RUN", help="run tend only; take Ansible and pyinfra from this run, "
                   "if nothing that goes into their numbers has changed")
    s.add_argument("--keep", action="store_true", help="keep the droplets afterwards")
    s.set_defaults(f=cmd_run)

    s = sub.add_parser("collect", help="rebuild a run's results.json from its scenario files")
    s.add_argument("run", help="results/<run-id>")
    s.set_defaults(f=cmd_collect)

    s = sub.add_parser("site", help="build the results web app into web/dist/")
    s.add_argument("--release", action="store_true", help="publish only the newest benchmarked tend release, requiring committed configs and a clean, complete run")
    s.set_defaults(f=cmd_site)

    s = sub.add_parser("infra", help="delete benchmark droplets")
    s.add_argument("action", choices=["down"])
    s.add_argument("--all", action="store_true", help="also delete authoring (dev) droplets")
    s.set_defaults(f=cmd_infra_down)

    a = p.parse_args(argv)
    return a.f(a) or 0
