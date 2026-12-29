from pyinfra.operations import apt, files, server, systemd
from pyinfra.operations.util import any_changed

apt.packages(
    name="Install nginx",
    packages=["nginx"],
    update=True,
    cache_time=3600,
)

files.directory(
    name="Create the document root",
    path="/var/www/bench",
    user="root",
    group="root",
    mode="755",
)

for filename in ["health", "index.html"]:
    files.put(
        name=f"Upload {filename}",
        src=f"files/{filename}",
        dest=f"/var/www/bench/{filename}",
        user="root",
        group="root",
        mode="644",
    )

files.file(
    name="Remove robots.txt",
    path="/var/www/bench/robots.txt",
    present=False,
)

vhost = files.template(
    name="Render the vhost",
    src="templates/bench.conf.j2",
    dest="/etc/nginx/sites-available/bench",
    user="root",
    group="root",
    mode="644",
    server_name="app.example.com",
    port=8080,
)

vhost_link = files.link(
    name="Enable the vhost",
    path="/etc/nginx/sites-enabled/bench",
    target="/etc/nginx/sites-available/bench",
)

default_link = files.link(
    name="Disable the default site",
    path="/etc/nginx/sites-enabled/default",
    present=False,
)

config_changed = any_changed(vhost, vhost_link, default_link)

server.shell(
    name="Test the nginx config",
    commands=["nginx -t"],
    _if=config_changed,
)

systemd.service(
    name="Reload nginx",
    service="nginx",
    reloaded=True,
    _if=config_changed,
)

systemd.service(
    name="Start nginx and enable it at boot",
    service="nginx",
    running=True,
    enabled=True,
)
