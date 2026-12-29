#!/usr/bin/env python3
"""Inventory of the hosts that Terraform lists in hosts.json: a group per role."""
import json
from pathlib import Path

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
