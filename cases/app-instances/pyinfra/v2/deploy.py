# One small web service, run as several instances: each has its own system
# user, page, env file and systemd unit, all from one function.
from io import StringIO

from pyinfra.operations import files, server, systemd
from pyinfra.operations.util import any_changed


def instance(name, port, message):
    """An instance of the web service: serves a page with message on port."""
    account = f"svc-{name}"
    service = f"instance-{name}.service"

    server.group(
        name=f"Create the {account} group",
        group=account,
        system=True,
    )

    # ensure_home=False: /nonexistent is only the passwd field, never a directory.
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

    # http.server reads the page for every request: no restart for a new one.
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

    # name= is the operation's own name, hence instance in the template.
    unit = files.template(
        name=f"Write {service}",
        src="templates/instance.service.j2",
        dest=f"/etc/systemd/system/{service}",
        user="root",
        group="root",
        mode="644",
        instance=name,
    )

    # http.server has no reload; systemd rereads a changed unit first.
    # running=True is the default: a stopped service is started instead.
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


def remove_instance(name):
    """Undo instance(). The service goes first: userdel refuses a user that
    still runs a process."""
    service = f"instance-{name}.service"

    systemd.service(
        name=f"Stop and disable {service}",
        service=service,
        running=False,
        enabled=False,
    )

    unit = files.file(
        name=f"Delete {service}",
        path=f"/etc/systemd/system/{service}",
        present=False,
    )

    systemd.daemon_reload(
        name=f"Make systemd forget {service}",
        _if=unit.did_change,
    )

    files.file(
        name=f"Delete the env file of {name}",
        path=f"/etc/instances/{name}.env",
        present=False,
    )

    files.directory(
        name=f"Delete /srv/{name}",
        path=f"/srv/{name}",
        present=False,
    )

    # userdel deletes the user's own group with it.
    server.user(
        name=f"Delete the svc-{name} user",
        user=f"svc-{name}",
        present=False,
    )


files.directory(
    name="Create the env files' directory",
    path="/etc/instances",
    user="root",
    group="root",
    mode="755",
)

instance("alpha", port=8081, message="Welcome to alpha")
instance("gamma", port=8093, message="Gamma, second edition")
instance("delta", port=8084, message="Delta has just opened")
remove_instance("beta")
