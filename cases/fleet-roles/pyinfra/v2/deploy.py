# The bench fleet: what every host gets, then what its role adds.
from pyinfra import host, local

local.include("tasks/base.py")

if "web" in host.groups:
    local.include("tasks/web.py")
else:
    local.include("tasks/web_absent.py")

if "db" in host.groups:
    local.include("tasks/db.py")
