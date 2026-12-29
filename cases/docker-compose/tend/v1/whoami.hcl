# The whoami app, a compose project. Docker keeps it running and brings it
# back after a reboot (restart: unless-stopped, and docker.service is
# enabled); tend brings it up again when the compose file changes or its
# container is not running.

locals {
  whoami_image = "traefik/whoami:v1.10.4"
  whoami_port  = 8080
}

# compose up would pull the image by itself. As a resource of its own, it is
# also deleted when the project moves on to another one.
docker_image "whoami" {
  name       = local.whoami_image
  depends_on = [systemd_service.docker]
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
