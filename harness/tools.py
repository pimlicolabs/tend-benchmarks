"""The three tools behind one interface: install, then apply or check an
implementation directory against one or more hosts, and read from the output
how many things the run changed.

Every tool connects as bench@<ip> through the same ssh client config
(.state/ssh/config) and escalates with sudo:
  tend     sudo is built in;
  ansible  become = True in tools/ansible/ansible.cfg;
  pyinfra  --sudo.
Implementations do not configure connection or privilege themselves.
"""
import json
import os
import re
import shutil
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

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

    def apply(self, impl, hosts, timeout):
        """Apply impl to hosts. Returns dict(exit, seconds, changes, output)."""
        raise NotImplementedError

    def check(self, impl, hosts, timeout):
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

    def install(self, ref=None, repo=None):
        """Build tend from a git ref of its repository, static, as its
        README says. The binary also goes to hosts as the agent."""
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
        os.makedirs(os.path.dirname(out), exist_ok=True)
        env = dict(os.environ, CGO_ENABLED="0", GOTOOLCHAIN="local")
        start = time.monotonic()
        subprocess.run([go, "build", "-trimpath", "-ldflags", f"-s -w -X main.version={sha[:12]}",
                        "-o", out, "./cmd/tend"], cwd=src, env=env, check=True)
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

    def _args(self, impl, host):
        return ["-c", impl, "--host", f"bench@{host}",
                "--ssh-option=-F", f"--ssh-option={SSH_CONFIG}"]

    @staticmethod
    def changes(out):
        if re.search(r"^No changes: the host matches the config\.$", out, re.M):
            return 0
        m = re.search(r"^Plan: (.+)\.$", out, re.M)
        if not m:
            return None
        return sum(int(n) for n in re.findall(r"(\d+) to ", m.group(1)))

    def _many(self, cmd_for, hosts, timeout):
        """tend manages one host per run: run one per host, all at once, as
        a shell loop with & and wait would."""
        start = time.monotonic()
        with ThreadPoolExecutor(len(hosts)) as ex:
            res = list(ex.map(lambda h: _run(cmd_for(h), self.env(), ROOT, timeout), hosts))
        secs = time.monotonic() - start
        out = "".join(f"### {h}\n{r[1]}" for h, r in zip(hosts, res))
        code = next((r[0] for r in res if r[0] not in (0, 2)), 0) if len(hosts) > 1 else res[0][0]
        if len(hosts) > 1 and code == 0 and any(r[0] == 2 for r in res):
            code = 2
        changes = [self.changes(r[1]) for r in res]
        total = None if any(c is None for c in changes) else sum(changes)
        return {"exit": code, "seconds": secs, "changes": total, "output": out}

    def apply(self, impl, hosts, timeout):
        r = self._many(lambda h: [self.binary(), "apply", *self._args(impl, h), "-y"], hosts, timeout)
        r["ok"] = r["exit"] == 0
        return r

    def check(self, impl, hosts, timeout):
        r = self._many(lambda h: [self.binary(), "plan", *self._args(impl, h), "--detailed-exitcode"],
                       hosts, timeout)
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
        return [self.bin("ansible-playbook"), "-i", ",".join(hosts) + ",", "-u", "bench",
                os.path.join(impl, "playbook.yml"), *extra]

    def _go(self, impl, hosts, extra, timeout):
        # A fresh ControlPath directory per run: a master left by the previous
        # step (ControlPersist=60s) would otherwise serve this one, which tend
        # and pyinfra do not get.
        os.makedirs(os.path.join(TOOLS, "ansible-cp"), exist_ok=True)
        with tempfile.TemporaryDirectory(dir=os.path.join(TOOLS, "ansible-cp")) as cp:
            env = self.env()
            env["ANSIBLE_SSH_CONTROL_PATH_DIR"] = cp
            code, out, secs = _run(self._cmd(impl, hosts, extra), env, impl, timeout)
            subprocess.run(f"for s in {cp}/*; do [ -S \"$s\" ] && ssh -O exit -o ControlPath=\"$s\" x 2>/dev/null; done; true",
                           shell=True, capture_output=True)
        return {"exit": code, "seconds": secs, "changes": self.changes(out), "output": out,
                "ok": code == 0 and not self.failed(out)}

    def apply(self, impl, hosts, timeout):
        return self._go(impl, hosts, [], timeout)

    def check(self, impl, hosts, timeout):
        return self._go(impl, hosts, ["--check", "--diff"], timeout)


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
        return [self.bin("pyinfra"), ",".join(hosts), os.path.join(impl, "deploy.py"),
                "--ssh-user", "bench", "--sudo",
                "--data", f"ssh_config_file={SSH_CONFIG}",
                "--data", "ssh_known_hosts_file=/dev/null",
                "--data", "ssh_strict_host_key_checking=off", *extra]

    def _go(self, impl, hosts, extra, timeout):
        code, (out, err), secs = _run(self._cmd(impl, hosts, [*extra, "--json"]), self.env(), impl,
                                      timeout, split=True)
        return code, self._json(out), err + "\n--- json ---\n" + out, secs

    def apply(self, impl, hosts, timeout):
        code, data, log, secs = self._go(impl, hosts, ["-y"], timeout)
        return {"exit": code, "seconds": secs, "changes": self.changes(data), "output": log,
                "ok": code == 0 and not self.failed(data)}

    def check(self, impl, hosts, timeout):
        code, data, log, secs = self._go(impl, hosts, ["--dry", "--diff"], timeout)
        changes = self.dry_changes(data)
        return {"exit": code, "seconds": secs, "changes": changes, "output": log,
                "ok": code == 0 and changes is not None}


TOOLS_BY_NAME = {t.name: t for t in (Tend(), Ansible(), Pyinfra())}


def get(name):
    return TOOLS_BY_NAME[name]
