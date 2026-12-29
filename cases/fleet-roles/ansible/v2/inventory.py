#!/usr/bin/env python3
import json
from pathlib import Path

# Terraform writes hosts.json.
hosts = json.loads((Path(__file__).parent / "hosts.json").read_text())

inventory = {"_meta": {"hostvars": {}}}
for host in hosts:
    group = inventory.setdefault(host["role"], {"hosts": []})
    group["hosts"].append(host["name"])
    inventory["_meta"]["hostvars"][host["name"]] = {
        "ansible_host": host["address"],
        "fleet_role": host["role"],
    }

print(json.dumps(inventory, indent=2))
