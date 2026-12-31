provider "docker" {
  source  = "github.com/pimlicolabs/tend-providers/docker"
  version = "0.1.0"
  sha256  = "e6e02b7cc1032803a8ead98b1d848a804ca45e066289021ede6fbaeac0297fcb"
}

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
  running    = true
  depends_on = apt_package.docker
}

# The docker group comes with the docker-ce package.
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

locals {
  whoami_image = "traefik/whoami:v1.11.0"
  whoami_port  = 8081
}

# Compose would pull the image too, but would not delete it when the project
# moves on to another one.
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
