# Prometheus node_exporter from its pinned release tarball, run by a system
# user under systemd and restarted when the binary or the unit changes.
from pyinfra.operations import files, server, systemd
from pyinfra.operations.util import any_changed

VERSION = "1.13.1"
# The linux-amd64 line of the release's sha256sums.txt.
SHA256 = "5c00c5234f1ee45900b25539a5a0ab82146a098c15c16a4ec3bc855b597a6477"
LISTEN_ADDRESS = ":9200"
COLLECTORS = []

RELEASE = f"node_exporter-{VERSION}.linux-amd64"
TARBALL = f"/opt/node_exporter/{RELEASE}.tar.gz"
BINARY = "/usr/local/bin/node_exporter"

server.group(
    name="Create the node_exporter group",
    group="node_exporter",
    system=True,
)

# ensure_home=False: /nonexistent is only the passwd field, never a directory.
server.user(
    name="Create the node_exporter user",
    user="node_exporter",
    group="node_exporter",
    system=True,
    home="/nonexistent",
    shell="/usr/sbin/nologin",
    ensure_home=False,
)

files.directory(
    name="Create the download directory",
    path="/opt/node_exporter",
    user="root",
    group="root",
    mode="755",
)

# Each version has its own path, so the tarball on disk says which version is
# installed: a new version is downloaded (and checked) once, then left alone.
tarball = files.download(
    name=f"Download node_exporter {VERSION}",
    src=f"https://github.com/prometheus/node_exporter/releases/download/v{VERSION}/{RELEASE}.tar.gz",
    dest=TARBALL,
    sha256sum=SHA256,
    user="root",
    group="root",
    mode="644",
)

files.file(
    name="Delete the node_exporter 1.12.1 tarball",
    path="/opt/node_exporter/node_exporter-1.12.1.linux-amd64.tar.gz",
    present=False,
)

# files.unarchive extracts a whole archive into a directory; only the binary is
# wanted here. tar replaces the file rather than writing into the running
# binary, and --no-same-owner keeps it from belonging to the archive's uid 1001.
binary = server.shell(
    name="Extract the node_exporter binary",
    commands=[
        f"tar -xzf {TARBALL} -C /usr/local/bin --strip-components=1 --no-same-owner"
        f" {RELEASE}/node_exporter",
    ],
    _if=tarball.did_change,
)

files.file(
    name="Set the binary's owner and mode",
    path=BINARY,
    user="root",
    group="root",
    mode="755",
)

unit = files.template(
    name="Write the node_exporter unit",
    src="templates/node_exporter.service.j2",
    dest="/etc/systemd/system/node_exporter.service",
    user="root",
    group="root",
    mode="644",
    listen_address=LISTEN_ADDRESS,
    collectors=COLLECTORS,
)

# node_exporter has no reload; systemd rereads a changed unit first.
# running=True is the default: a stopped service is started instead.
systemd.service(
    name="Restart node_exporter",
    service="node_exporter",
    restarted=True,
    daemon_reload=True,
    _if=any_changed(binary, unit),
)

systemd.service(
    name="Start node_exporter and enable it at boot",
    service="node_exporter",
    running=True,
    enabled=True,
)
