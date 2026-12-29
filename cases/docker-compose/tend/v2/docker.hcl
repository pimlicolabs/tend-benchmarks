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
  depends_on = [apt_repository.docker]
}

systemd_service "docker" {
  for_each   = toset(["containerd", "docker"])
  name       = each.key
  depends_on = [apt_package.docker]
}
