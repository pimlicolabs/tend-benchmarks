import json
from pathlib import Path

# Terraform writes hosts.json.
_hosts = json.loads(Path("hosts.json").read_text())

all = [(h["name"], {"ssh_hostname": h["address"], "role": h["role"]}) for h in _hosts]
web = [h["name"] for h in _hosts if h["role"] == "web"]
db = [h["name"] for h in _hosts if h["role"] == "db"]
