"""The three tools behind one interface: install, then apply or check an
implementation directory against one or more hosts, and read from the output
how many things the run changed.

Every tool connects as bench@<ip> through the same ssh client config
(.state/ssh/config) and escalates with sudo:
  tend     sudo is built in; several hosts are listed in a fleet file, as in
           the inventory that the other two get on the command line;
  ansible  become = True in tools/ansible/ansible.cfg;
  pyinfra  --sudo.
Implementations do not configure connection or privilege themselves.

A fleet case with roles (cases/fleet-roles) gives no host on the command
line: every tool gets hosts.json, the list of hosts with name, address and
role, in a working copy of the implementation directory, and the
implementation reads it its own way (tend in fleet.hcl, Ansible in
inventory.py or in the playbook, pyinfra in inventory.py).
"""
import contextlib
import glob
import json
import os
import re
import shutil
import subprocess
import tempfile
import textwrap
import time

from .paths import ROOT, TOOLS, config
from .ssh import SSH_CONFIG

TOOL_NAMES = ["tend", "ansible", "pyinfra"]


def _run(cmd, env, cwd, timeout, split=False):
    """Run cmd. Returns (exit code, output, seconds); with split, output is
    (stdout, stderr)."""
    start = time.monotonic()
    try:
        p = subprocess.run(cmd, cwd=cwd, env=env, text=True, timeout=timeout,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE if split else subprocess.STDOUT,
                           stdin=subprocess.DEVNULL)
        code, out, err = p.returncode, p.stdout, p.stderr or ""
    except subprocess.TimeoutExpired as e:
        def text(x):
            return x.decode() if isinstance(x, bytes) else (x or "")
        code, out, err = -1, text(e.stdout), text(e.stderr) + f"\n[bench] timed out after {timeout}s\n"
        if not split:
            out += err
    secs = time.monotonic() - start
    return (code, (out, err) if split else out, secs)


@contextlib.contextmanager
def _work(impl, inventory):
    """The directory a tool runs in. For a fleet case with roles, a copy of
    the implementation with hosts.json in it, as Terraform would have written
    the file there; the repository's own files stay as they are. Otherwise
    the implementation directory itself."""
    if inventory is None:
        yield impl
        return
    os.makedirs(os.path.join(TOOLS, "work"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(TOOLS, "work")) as d:
        work = os.path.join(d, os.path.basename(impl))
        shutil.copytree(impl, work, ignore=shutil.ignore_patterns("__pycache__"))
        with open(os.path.join(work, "hosts.json"), "w") as f:
            json.dump(inventory, f, indent=2)
            f.write("\n")
        yield work


def _du_mb(path):
    total = 0
    for dirpath, _, files in os.walk(path):
        for f in files:
            fp = os.path.join(dirpath, f)
            if not os.path.islink(fp):
                total += os.path.getsize(fp)
    return round(total / 1e6, 1)


def _uv():
    return shutil.which("uv") or os.path.expanduser("~/.local/bin/uv")


class Tool:
    name = ""

    def install(self):
        """Install the pinned version under .tools/. Returns facts about it."""
        raise NotImplementedError

    def version(self):
        raise NotImplementedError

    def env(self):
        e = dict(os.environ)
        e.setdefault("BENCH_DB_PASSWORD", "bench-Secret-1")
        return e

    def apply(self, impl, hosts, timeout, inventory=None):
        """Apply impl to hosts. Returns dict(exit, seconds, changes, output).
        With inventory (a fleet case with roles: what hosts.json holds), the
        implementation names its hosts itself."""
        raise NotImplementedError

    def check(self, impl, hosts, timeout, inventory=None):
        """Dry run: what would apply change? Same return shape as apply."""
        raise NotImplementedError


def _ensure_go(src):
    """The Go toolchain the source's go.mod asks for, under .tools/."""
    with open(os.path.join(src, "go.mod")) as f:
        want = re.search(r"^go (\S+)$", f.read(), re.M).group(1)
    root = os.path.join(TOOLS, f"go-{want}")
    if not os.path.exists(os.path.join(root, "bin", "go")):
        os.makedirs(root, exist_ok=True)
        url = f"https://go.dev/dl/go{want}.linux-amd64.tar.gz"
        subprocess.run(f"curl -fsSL {url} | tar -xz -C {root} --strip-components=1", shell=True, check=True)
    return os.path.join(root, "bin", "go")


class Tend(Tool):
    name = "tend"

    def _cfg(self):
        return config()["tools"]["tend"]

    def binary(self):
        return os.path.join(TOOLS, "tend", "tend")

    def provider(self, name):
        return os.path.join(TOOLS, "tend", "providers", name)

    def install(self, ref=None, repo=None):
        """Build tend and its providers from a git ref of its repository,
        static, as its README says. The binary also goes to hosts as the
        agent. Releases do not include the providers yet."""
        cfg = self._cfg()
        repo = os.path.expanduser(repo or cfg["repo"])
        ref = ref or cfg["ref"]
        sha = subprocess.run(["git", "-C", repo, "rev-parse", ref], text=True,
                             capture_output=True, check=True).stdout.strip()
        src = os.path.join(TOOLS, "tend-src")
        shutil.rmtree(src, ignore_errors=True)
        os.makedirs(src)
        subprocess.run(f"git -C {repo} archive {sha} | tar -x -C {src}", shell=True, check=True)
        go = _ensure_go(src)
        out = self.binary()
        shutil.rmtree(os.path.dirname(out), ignore_errors=True)
        os.makedirs(os.path.dirname(out))
        env = dict(os.environ, CGO_ENABLED="0", GOTOOLCHAIN="local", ARCHS="amd64",
                   PATH=os.path.dirname(go) + os.pathsep + os.environ["PATH"])
        start = time.monotonic()
        subprocess.run([go, "build", "-trimpath", "-ldflags", f"-s -w -X main.version={sha[:12]}",
                        "-o", out, "./cmd/tend"], cwd=src, env=env, check=True)
        for main in sorted(glob.glob(os.path.join(src, "providers", "*", "main.go"))):
            name = os.path.basename(os.path.dirname(main))
            subprocess.run([os.path.join(src, "scripts", "build-provider"), name, self.provider(name)],
                           cwd=src, env=env, check=True)
        secs = time.monotonic() - start
        with open(os.path.join(TOOLS, "tend", "SOURCE"), "w") as f:
            f.write(f"{repo} {ref} {sha}\n")
        shutil.rmtree(src)
        return {"version": sha[:12], "ref": ref, "build_seconds": round(secs, 1),
                "footprint_mb": _du_mb(os.path.dirname(out))}

    def version(self):
        try:
            with open(os.path.join(TOOLS, "tend", "SOURCE")) as f:
                repo, ref, sha = f.read().split()
            return f"{sha[:12]} ({ref})"
        except FileNotFoundError:
            return "unknown"

    def _args(self, impl):
        """What every command gets: the ssh client config, and where the
        providers are that the config declares."""
        names = set()
        for f in glob.glob(os.path.join(impl, "**", "*.hcl"), recursive=True):
            with open(f) as fh:
                names.update(re.findall(r'^provider "([^"]+)"', fh.read(), re.M))
        return ["--ssh-option=-F", f"--ssh-option={SSH_CONFIG}",
                *(f"--provider={n}={self.provider(n)}" for n in sorted(names))]

    @staticmethod
    def changes(out):
        """The changes of one host's plan: "Plan: 1 to create, 1 undecided.",
        where a removal that tend asks about, and fails for, is one too."""
        if re.search(r"^No changes: the host matches the config\.$", out, re.M):
            return 0
        m = re.search(r"^Plan: (.+)\.$", out, re.M)
        if not m:
            return None
        return sum(int(n) for n in re.findall(r"\d+", m.group(1)))

    @classmethod
    def fleet_changes(cls, out, hosts):
        """The changes of every host's plan in the output of a fleet run, which
        shows a plan once, indented, under the names of the hosts that share
        it. None if a host's plan is missing."""
        found = {}
        for names, body in re.findall(r"^(\S.*):\n((?:  .*\n|\n)+)", out, re.M):
            n = cls.changes(textwrap.dedent(body))
            found.update((h, n) for h in names.split(", ") if h in hosts and h not in found)
        n = [found.get(h) for h in hosts]
        return None if None in n else sum(n)

    def _go(self, command, impl, hosts, extra, timeout, inventory=None):
        """Run command on one host with --host, or on several with a fleet
        file that gives each of them the same config directory. A fleet case
        with roles has its own fleet.hcl, which gives no user: ssh gets it."""
        args = [self.binary(), command, *self._args(impl), *extra]
        if inventory:
            with _work(impl, inventory) as work:
                code, out, secs = _run([*args, "--ssh-option=-l", "--ssh-option=bench",
                                        "-f", os.path.join(work, "fleet.hcl")], self.env(), work, timeout)
            return {"exit": code, "seconds": secs, "output": out,
                    "changes": self.fleet_changes(out, [h["name"] for h in inventory])}
        if len(hosts) == 1:
            code, out, secs = _run([*args, "-c", impl, "--host", f"bench@{hosts[0]}"], self.env(), ROOT, timeout)
            return {"exit": code, "seconds": secs, "changes": self.changes(out), "output": out}
        names = {f"host-{i}": h for i, h in enumerate(hosts, 1)}
        with tempfile.TemporaryDirectory() as d:
            fleet = os.path.join(d, "fleet.hcl")
            with open(fleet, "w") as f:
                f.write(f'group "all" {{\n  config = [{json.dumps(os.path.relpath(impl, d))}]\n}}\n')
                for name, h in names.items():
                    f.write(f'\nhost "{name}" {{\n  ssh = "bench@{h}"\n}}\n')
            code, out, secs = _run([*args, "-f", fleet], self.env(), ROOT, timeout)
        return {"exit": code, "seconds": secs, "changes": self.fleet_changes(out, list(names)), "output": out}

    def apply(self, impl, hosts, timeout, inventory=None):
        r = self._go("apply", impl, hosts, ["-y"], timeout, inventory)
        r["ok"] = r["exit"] == 0
        return r

    def check(self, impl, hosts, timeout, inventory=None):
        r = self._go("plan", impl, hosts, ["--detailed-exitcode"], timeout, inventory)
        r["ok"] = r["exit"] in (0, 2)
        return r


class _PipTool(Tool):
    """A tool installed from PyPI into its own virtualenv, with uv."""

    def _cfg(self):
        return config()["tools"][self.name]

    def venv(self):
        return os.path.join(TOOLS, f"{self.name}-{self._cfg()['version']}")

    def bin(self, exe):
        return os.path.join(self.venv(), "bin", exe)

    def install(self):
        cfg = self._cfg()
        venv = self.venv()
        start = time.monotonic()
        if not os.path.exists(self.bin("python")):
            subprocess.run([_uv(), "venv", "-q", "--python", cfg["python"], venv], check=True)
            subprocess.run([_uv(), "pip", "install", "-q", "--compile-bytecode", "--python", self.bin("python"),
                            f"{cfg['package']}=={cfg['version']}"], check=True)
        secs = time.monotonic() - start
        pkgs = subprocess.run([_uv(), "pip", "list", "--python", self.bin("python"), "--format", "freeze"],
                              text=True, capture_output=True, check=True).stdout.split()
        py = subprocess.run([self.bin("python"), "-c", "import platform; print(platform.python_version())"],
                            text=True, capture_output=True, check=True).stdout.strip()
        return {"version": cfg["version"], "install_seconds": round(secs, 1),
                "footprint_mb": _du_mb(venv), "python": py, "python_packages": len(pkgs), "packages": pkgs}

    def version(self):
        return self._cfg()["version"]


class Ansible(_PipTool):
    name = "ansible"

    def env(self):
        e = super().env()
        e.update({
            "ANSIBLE_CONFIG": os.path.join(ROOT, "tools", "ansible", "ansible.cfg"),
            # Ansible's default ssh_args (-C, ControlMaster, ControlPersist), plus
            # the shared client config.
            "ANSIBLE_SSH_ARGS": f"-F {SSH_CONFIG} -C -o ControlMaster=auto -o ControlPersist=60s",
            "ANSIBLE_LOCAL_TEMP": os.path.join(TOOLS, "ansible-tmp"),
            "ANSIBLE_HOME": os.path.join(TOOLS, "ansible-home"),
            "ANSIBLE_FORCE_COLOR": "0",
            "PYTHONWARNINGS": "ignore",
        })
        return e

    @staticmethod
    def changes(out):
        recap = out.split("PLAY RECAP", 1)
        if len(recap) < 2:
            return None
        found = re.findall(r"changed=(\d+)", recap[1])
        return sum(int(n) for n in found) if found else None

    @staticmethod
    def failed(out):
        recap = out.split("PLAY RECAP", 1)
        if len(recap) < 2:
            return True
        return any(int(n) for n in re.findall(r"(?:failed|unreachable)=(\d+)", recap[1]))

    def _cmd(self, impl, hosts, extra):
        """hosts is None for a fleet case with roles: its inventory is the
        implementation's inventory.py, or what the playbook itself adds."""
        if hosts is not None:
            inv = ["-i", ",".join(hosts) + ","]
        else:
            script = os.path.join(impl, "inventory.py")
            inv = ["-i", script] if os.path.exists(script) else []
        return [self.bin("ansible-playbook"), *inv, "-u", "bench",
                os.path.join(impl, "playbook.yml"), *extra]

    def _go(self, impl, hosts, extra, timeout, inventory=None):
        # A fresh ControlPath directory per run: a master left by the previous
        # step (ControlPersist=60s) would otherwise serve this one, which tend
        # and pyinfra do not get.
        # ssh takes no socket path over 107 characters, and adds 43 to this
        # directory: from a checkout deep in the tree, the system's own
        # temporary directory holds the sockets instead.
        cps = os.path.join(TOOLS, "ansible-cp")
        if len(cps) > 64:
            cps = tempfile.gettempdir()
        os.makedirs(cps, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=cps, prefix="tb-cp-") as cp, \
                _work(impl, inventory) as work:
            env = self.env()
            env["ANSIBLE_SSH_CONTROL_PATH_DIR"] = cp
            code, out, secs = _run(self._cmd(work, None if inventory else hosts, extra), env, work, timeout)
            subprocess.run(f"for s in {cp}/*; do [ -S \"$s\" ] && ssh -O exit -o ControlPath=\"$s\" x 2>/dev/null; done; true",
                           shell=True, capture_output=True)
        return {"exit": code, "seconds": secs, "changes": self.changes(out), "output": out,
                "ok": code == 0 and not self.failed(out)}

    def apply(self, impl, hosts, timeout, inventory=None):
        return self._go(impl, hosts, [], timeout, inventory)

    def check(self, impl, hosts, timeout, inventory=None):
        return self._go(impl, hosts, ["--check", "--diff"], timeout, inventory)


class Pyinfra(_PipTool):
    name = "pyinfra"

    def env(self):
        e = super().env()
        e["PYTHONWARNINGS"] = "ignore"
        e["NO_COLOR"] = "1"
        return e

    @staticmethod
    def _json(out):
        try:
            return json.loads(out)
        except (json.JSONDecodeError, TypeError):
            return None

    @classmethod
    def changes(cls, data):
        """Operation-host pairs that changed something; None if unreadable."""
        res = (data or {}).get("results")
        if not res:
            return None
        return sum(len(op.get("success") or []) for op in res.get("operations", []))

    @classmethod
    def failed(cls, data):
        res = (data or {}).get("results")
        if not res:
            return True
        return bool(res.get("failed_hosts")) or any(op.get("error") for op in res.get("operations", []))

    @classmethod
    def dry_changes(cls, data):
        """Operation-host pairs pyinfra detects a change for. Conditional
        changes (_if=...) are not counted: pyinfra lists every operation with a
        condition as one, whether or not anything would change."""
        if not data or "plan" not in data:
            return None
        return sum(len(op.get("hosts_with_change") or []) for op in data["plan"])

    def _cmd(self, impl, hosts, extra):
        """hosts is None for a fleet case with roles: its inventory is the
        implementation's inventory.py."""
        inv = ",".join(hosts) if hosts is not None else os.path.join(impl, "inventory.py")
        return [self.bin("pyinfra"), inv, os.path.join(impl, "deploy.py"),
                "--ssh-user", "bench", "--sudo",
                "--data", f"ssh_config_file={SSH_CONFIG}",
                "--data", "ssh_known_hosts_file=/dev/null",
                "--data", "ssh_strict_host_key_checking=off", *extra]

    def _go(self, impl, hosts, extra, timeout, inventory=None):
        with _work(impl, inventory) as work:
            code, (out, err), secs = _run(self._cmd(work, None if inventory else hosts, [*extra, "--json"]),
                                          self.env(), work, timeout, split=True)
        return code, self._json(out), err + "\n--- json ---\n" + out, secs

    def apply(self, impl, hosts, timeout, inventory=None):
        code, data, log, secs = self._go(impl, hosts, ["-y"], timeout, inventory)
        return {"exit": code, "seconds": secs, "changes": self.changes(data), "output": log,
                "ok": code == 0 and not self.failed(data)}

    def check(self, impl, hosts, timeout, inventory=None):
        code, data, log, secs = self._go(impl, hosts, ["--dry", "--diff"], timeout, inventory)
        changes = self.dry_changes(data)
        return {"exit": code, "seconds": secs, "changes": changes, "output": log,
                "ok": code == 0 and changes is not None}


TOOLS_BY_NAME = {t.name: t for t in (Tend(), Ansible(), Pyinfra())}


def get(name):
    return TOOLS_BY_NAME[name]
