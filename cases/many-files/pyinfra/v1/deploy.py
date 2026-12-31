from pyinfra.operations import files

SITES = range(1, 101)

files.directory(
    name="Create the sites directory",
    path="/etc/bench/sites",
    user="root",
    group="root",
    mode="755",
)

for n in SITES:
    site = f"site-{n:03d}"
    files.template(
        name=f"Render {site}.conf",
        src="templates/site.conf.j2",
        dest=f"/etc/bench/sites/{site}.conf",
        user="root",
        group="root",
        mode="644",
        create_remote_dir=False,
        # Not name=, which is the operation's own.
        site_name=site,
        port=9000 + n,
    )
