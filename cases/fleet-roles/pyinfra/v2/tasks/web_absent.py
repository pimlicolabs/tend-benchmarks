# Hosts without the web role: what tasks/web.py sets up is not there.
from pyinfra.operations import apt, files

apt.packages(
    name="Remove nginx",
    packages=["nginx"],
    present=False,
)

files.file(
    name="Remove the site's config",
    path="/etc/nginx/conf.d/fleet.conf",
    present=False,
)

files.directory(
    name="Remove the document root",
    path="/var/www/fleet",
    present=False,
)
