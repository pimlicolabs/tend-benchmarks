"""SSH to droplets with the benchmark's own key. Host keys are not checked:
every target is rebuilt from a fresh image before each run, so its key
changes constantly, and the network path is DigitalOcean's."""
import os
import subprocess
import time

from .paths import KEY, STATE

SSH_CONFIG = os.path.join(STATE, "ssh", "config")


def ensure_local_key():
    """The benchmark's own ssh key, made on first use, so droplets never
    need the user's keys."""
    if not os.path.exists(KEY):
        os.makedirs(os.path.dirname(KEY), exist_ok=True)
        subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "tend-bench", "-f", KEY], check=True)
    return KEY


def write_ssh_config(path=SSH_CONFIG, key=KEY):
    """The one ssh client config every tool is pointed at (ssh -F), so that
    they all connect the same way: same key, no host key checks."""
    content = (
        "Host *\n"
        f"  IdentityFile {key}\n"
        "  IdentitiesOnly yes\n"
        "  StrictHostKeyChecking no\n"
        "  UserKnownHostsFile /dev/null\n"
        "  LogLevel ERROR\n"
        "  ConnectTimeout 15\n"
        "  ServerAliveInterval 15\n"
    )
    try:
        with open(path) as f:
            if f.read() == content:
                return path
    except FileNotFoundError:
        pass
    # Several runs share this file: replace it atomically.
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = f"{path}.{os.getpid()}"
    with open(tmp, "w") as f:
        f.write(content)
    os.replace(tmp, path)
    return path


def opts():
    return [
        "-i", KEY, "-o", "IdentitiesOnly=yes", "-o", "StrictHostKeyChecking=no",
        "-o", "UserKnownHostsFile=/dev/null", "-o", "LogLevel=ERROR",
        "-o", "ConnectTimeout=10", "-o", "BatchMode=yes", "-o", "ServerAliveInterval=15",
    ]


def ssh(dest, command, input=None, timeout=None, check=True, capture=True):
    """Run a shell command on dest (user@ip). Returns CompletedProcess."""
    p = subprocess.run(
        ["ssh", *opts(), dest, command],
        input=input, text=True, timeout=timeout,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.STDOUT if capture else None,
    )
    if check and p.returncode != 0:
        raise RuntimeError(f"ssh {dest} {command!r} exited {p.returncode}:\n{p.stdout}")
    return p


def wait_ssh(dest, timeout=600):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            if ssh(dest, "true", timeout=20, check=False).returncode == 0:
                return
        except subprocess.TimeoutExpired:
            pass
        time.sleep(5)
    raise RuntimeError(f"{dest}: no ssh after {timeout}s")


def rsync(src, dest, delete=True, excludes=()):
    """Copy a directory to dest (user@ip:/path)."""
    cmd = ["rsync", "-a", "--no-owner", "--no-group", "-e", "ssh " + " ".join(opts())]
    if delete:
        cmd.append("--delete")
    for e in excludes:
        cmd += ["--exclude", e]
    subprocess.run(cmd + [src, dest], check=True)
