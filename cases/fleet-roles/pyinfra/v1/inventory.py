# The hosts that Terraform lists in hosts.json, with a group for each role
# that has tasks of its own. Values of the groups are in group_data/.
import json
from pathlib import Path

_hosts = json.loads(Path("hosts.json").read_text())

all = [(h["name"], {"ssh_hostname": h["address"], "role": h["role"]}) for h in _hosts]
web = [h["name"] for h in _hosts if h["role"] == "web"]
db = [h["name"] for h in _hosts if h["role"] == "db"]
