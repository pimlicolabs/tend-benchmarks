# Docker Engine from Docker's own apt repository, a deploy user who may use
# Docker, and the whoami app as a compose project. Docker keeps the app
# running and brings it back after a reboot (restart: unless-stopped, and
# docker.service is enabled).
from pyinfra import host
from pyinfra.facts.deb import DebArch
from pyinfra.facts.docker import DockerContainer
from pyinfra.facts.server import LinuxDistribution
from pyinfra.operations import apt, docker, files, server, systemd

WHOAMI_IMAGE = "traefik/whoami:v1.11.0"
WHOAMI_PORT = 8081

# Pinned: the key in files/ is the one Docker publishes, fingerprint
# 9DC8 5822 9FC7 DD38 854A  E2D8 8D81 803C 0EBF CD88. apt reads the armored
# key as it is (apt.key would dearmor it into a .gpg keyring).
files.put(
    name="Install Docker's apt signing key",
    src="files/docker.asc",
    dest="/etc/apt/keyrings/docker.asc",
    user="root",
    group="root",
    mode="644",
)

docker_repo = apt.sources_file(
    name="Add Docker's apt repository",
    filename="docker",
    uris="https://download.docker.com/linux/ubuntu",
    suites=host.get_fact(LinuxDistribution)["release_meta"]["CODENAME"],
    components="stable",
    architectures=host.get_fact(DebArch),
    signed_by="/etc/apt/keyrings/docker.asc",
)

apt.update(
    name="Refresh the package lists",
    _if=docker_repo.did_change,
)

apt.packages(
    name="Install Docker Engine",
    packages=["docker-ce", "docker-ce-cli", "containerd.io", "docker-compose-plugin"],
)

for service in ["containerd", "docker"]:
    systemd.service(
        name=f"Start {service} and enable it at boot",
        service=service,
        running=True,
        enabled=True,
    )

# The docker group comes with the docker-ce package.
server.user(
    name="Create the deploy user, who may use Docker",
    user="deploy",
    shell="/bin/bash",
    groups=["docker"],
    create_home=True,
)

files.directory(
    name="Create the project directory",
    path="/opt/whoami",
    user="root",
    group="root",
    mode="755",
)

compose_file = files.template(
    name="Write the compose file",
    src="templates/compose.yaml.j2",
    dest="/opt/whoami/compose.yaml",
    user="root",
    group="root",
    mode="644",
    image=WHOAMI_IMAGE,
    port=WHOAMI_PORT,
)

# docker compose up recreates the container when the file changed and starts
# the project when it is down. pyinfra counts every compose run as a change, so
# a running project is brought up only when the file changed. A project that
# is down is brought up unconditionally, so that a dry run reports it.
whoami = host.get_fact(DockerContainer, object_id="whoami-whoami-1")
whoami_running = bool(whoami) and whoami[0]["State"]["Running"]

docker.compose(
    name="Bring the whoami project up",
    project_directory="/opt/whoami",
    _if=compose_file.did_change if whoami_running else None,
)

# The image the project ran before the upgrade; nothing uses it any more.
docker.image(
    name="Remove the old whoami image",
    image="traefik/whoami:v1.10.4",
    present=False,
)
