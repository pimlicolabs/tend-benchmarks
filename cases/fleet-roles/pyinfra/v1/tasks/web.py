# The web role: nginx with the fleet site, whose page names the db host.
from pyinfra import inventory
from pyinfra.operations import apt, files, server, systemd

db = inventory.get_group("db")[0]

apt.packages(
    name="Install nginx",
    packages=["nginx"],
    update=True,
    cache_time=3600,
)

files.directory(
    name="Create the document root",
    path="/var/www/fleet",
    user="root",
    group="root",
    mode="755",
)

files.template(
    name="Render the page",
    src="templates/index.html.j2",
    dest="/var/www/fleet/index.html",
    user="root",
    group="root",
    mode="644",
    db_address=db.data.ssh_hostname,
)

site = files.template(
    name="Render the site's config",
    src="templates/fleet.conf.j2",
    dest="/etc/nginx/conf.d/fleet.conf",
    user="root",
    group="root",
    mode="644",
)

# A broken config fails the run here, with nginx's own error, and nginx is
# never asked to reload it.
server.shell(
    name="Test the nginx config",
    commands=["nginx -t"],
    _if=site.did_change,
)

systemd.service(
    name="Reload nginx",
    service="nginx",
    reloaded=True,
    _if=site.did_change,
)

systemd.service(
    name="Start nginx and enable it at boot",
    service="nginx",
    running=True,
    enabled=True,
)
