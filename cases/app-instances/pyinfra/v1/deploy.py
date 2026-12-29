from io import StringIO

from pyinfra.operations import files, server, systemd
from pyinfra.operations.util import any_changed


def instance(name, port, message):
    account = f"svc-{name}"
    service = f"instance-{name}.service"

    server.group(
        name=f"Create the {account} group",
        group=account,
        system=True,
    )

    server.user(
        name=f"Create the {account} user",
        user=account,
        group=account,
        system=True,
        home="/nonexistent",
        shell="/usr/sbin/nologin",
        ensure_home=False,
    )

    files.directory(
        name=f"Create /srv/{name}",
        path=f"/srv/{name}",
        user=account,
        group=account,
        mode="755",
    )

    files.put(
        name=f"Write the page of {name}",
        src=StringIO(f"{message}\n"),
        dest=f"/srv/{name}/index.html",
        user=account,
        group=account,
        mode="644",
    )

    env = files.put(
        name=f"Write the env file of {name}",
        src=StringIO(f"PORT={port}\n"),
        dest=f"/etc/instances/{name}.env",
        user="root",
        group="root",
        mode="644",
    )

    unit = files.template(
        name=f"Write {service}",
        src="templates/instance.service.j2",
        dest=f"/etc/systemd/system/{service}",
        user="root",
        group="root",
        mode="644",
        # Not name=, which is the operation's own.
        instance=name,
    )

    systemd.service(
        name=f"Restart {service}",
        service=service,
        restarted=True,
        daemon_reload=True,
        _if=any_changed(env, unit),
    )

    systemd.service(
        name=f"Start {service} and enable it at boot",
        service=service,
        running=True,
        enabled=True,
    )


files.directory(
    name="Create the env files' directory",
    path="/etc/instances",
    user="root",
    group="root",
    mode="755",
)

instance("alpha", port=8081, message="Welcome to alpha")
instance("beta", port=8082, message="Beta is for testing")
instance("gamma", port=8083, message="Gamma, first edition")
