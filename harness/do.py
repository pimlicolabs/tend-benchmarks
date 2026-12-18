"""DigitalOcean droplets, through doctl. Every droplet the benchmark makes
carries the tag tend-bench (benchmark runs) or tend-bench-dev (authoring), and
this module only ever lists, rebuilds or deletes droplets with those tags."""
import json
import subprocess
import os

from .paths import KEY, STATE, config

TAG = "tend-bench"
DEV_TAG = "tend-bench-dev"
KEY_NAME = "tend-bench"


def doctl(*args):
    p = subprocess.run(["doctl", *args, "-o", "json"], text=True, capture_output=True)
    if p.returncode != 0:
        raise RuntimeError(f"doctl {' '.join(args)}: {p.stderr.strip() or p.stdout.strip()}")
    out = p.stdout.strip()
    return json.loads(out) if out else None


def _summary(d):
    ip = next((n["ip_address"] for n in d["networks"]["v4"] if n["type"] == "public"), "")
    return {"id": d["id"], "name": d["name"], "ip": ip, "status": d["status"],
            "size": d["size_slug"], "tags": d.get("tags") or []}


def list_droplets(tag=TAG):
    return [_summary(d) for d in (doctl("compute", "droplet", "list", "--tag-name", tag) or [])]


def find(name, tag=TAG):
    return next((d for d in list_droplets(tag) if d["name"] == name), None)


def key_fingerprint():
    out = subprocess.run(["ssh-keygen", "-E", "md5", "-lf", KEY + ".pub"],
                         text=True, capture_output=True, check=True).stdout
    return out.split()[1].removeprefix("MD5:")


def ensure_key():
    fp = key_fingerprint()
    keys = doctl("compute", "ssh-key", "list") or []
    if not any(k["fingerprint"] == fp for k in keys):
        doctl("compute", "ssh-key", "import", KEY_NAME, "--public-key-file", KEY + ".pub")
    return fp


def create(name, size, tag=TAG, user_data=None):
    """Create a droplet and wait until it is active. Returns its summary."""
    cfg = config()
    args = ["compute", "droplet", "create", name, "--region", cfg["region"],
            "--image", cfg["image"], "--size", size, "--ssh-keys", ensure_key(),
            "--tag-names", tag, "--wait"]
    if user_data:
        # doctl is often a snap, which cannot read /tmp: keep the file here.
        path = os.path.join(STATE, "user-data", f"{name}.yaml")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(user_data)
        args += ["--user-data-file", path]
    return _summary(doctl(*args)[0])


def rebuild(droplet_id):
    """Reinstall the droplet from the fresh image, keeping its address.
    cloud-init runs the user data again on the new disk."""
    doctl("compute", "droplet-action", "rebuild", str(droplet_id),
          "--image", config()["image"], "--wait")


def delete(droplet_id):
    subprocess.run(["doctl", "compute", "droplet", "delete", str(droplet_id), "--force"],
                   check=True, capture_output=True)
