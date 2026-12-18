# One config file per site, all rendered from one template.
from pyinfra.operations import files

SITES = range(1, 81)

# Dropped from the config: their files are deleted.
REMOVED_SITES = range(81, 101)

# mkdir -p creates /etc/bench as well, root:root 0755 under root's umask.
files.directory(
    name="Create the sites directory",
    path="/etc/bench/sites",
    user="root",
    group="root",
    mode="755",
)

for n in SITES:
    site = f"site-{n:03d}"
    # name= is the operation's own name, hence site_name in the template.
    files.template(
        name=f"Render {site}.conf",
        src="templates/site.conf.j2",
        dest=f"/etc/bench/sites/{site}.conf",
        user="root",
        group="root",
        mode="644",
        site_name=site,
        port=9000 + n,
    )

for n in REMOVED_SITES:
    files.file(
        name=f"Remove site-{n:03d}.conf",
        path=f"/etc/bench/sites/site-{n:03d}.conf",
        present=False,
    )
