# Docker Engine from Docker's apt repository, with its signing key pinned in
# the config.

provider "docker" {}

apt_repository "docker" {
  name       = "docker"
  url        = "https://download.docker.com/linux/ubuntu"
  suite      = host.os.codename
  components = ["stable"]
  key        = file("files/docker.asc")
}

apt_package "docker" {
  for_each = toset([
    "docker-ce",
    "docker-ce-cli",
    "containerd.io",
    "docker-compose-plugin",
  ])
  name       = each.key
  depends_on = apt_repository.docker
}

systemd_service "docker" {
  for_each   = toset(["containerd", "docker"])
  name       = each.key
  depends_on = apt_package.docker
}

# The deploy user, who may use Docker. The docker group comes with the
# docker-ce package.

user "deploy" {
  name       = "deploy"
  home       = "/home/deploy"
  shell      = "/bin/bash"
  groups     = ["docker"]
  depends_on = apt_package.docker
}

directory "deploy_home" {
  path  = user.deploy.home
  owner = user.deploy.name
  group = user.deploy.name
  mode  = "0750"
}

# The whoami app, a compose project. Docker keeps it running and brings it
# back after a reboot (restart: unless-stopped, and docker.service is
# enabled); tend brings it up again when the compose file changes or its
# container is not running.

locals {
  whoami_image = "traefik/whoami:v1.11.0"
  whoami_port  = 8081
}

# compose up would pull the image by itself. As a resource of its own, it is
# also deleted when the project moves on to another one.
docker_image "whoami" {
  name       = local.whoami_image
  depends_on = systemd_service.docker
}

directory "whoami" {
  path = "/opt/whoami"
}

file "whoami_compose" {
  path = "${directory.whoami.path}/compose.yaml"
  content = templatefile("templates/compose.yaml.tmpl", {
    image = docker_image.whoami.name
    port  = local.whoami_port
  })
}

docker_compose "whoami" {
  name = "whoami"
  file = file.whoami_compose.path
}
