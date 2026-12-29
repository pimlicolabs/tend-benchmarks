from pyinfra.operations import files

files.block(
    name="Add the internal hosts to /etc/hosts",
    path="/etc/hosts",
    marker="# {mark} internal hosts",
    content=[
        "10.0.0.10 db.internal",
        "10.0.0.11 cache.internal",
    ],
)

files.line(
    name="Set APP_ENV for login sessions",
    path="/etc/environment",
    line="^APP_ENV=",
    replace="APP_ENV=production",
)

files.line(
    name="Set the default umask of login sessions",
    path="/etc/login.defs",
    line=r"^UMASK\s",
    replace="UMASK 027",
)
