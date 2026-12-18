# The whoami app, a compose project. Docker keeps it running and brings it
# back after a reboot (restart: unless-stopped, and docker.service is
# enabled); tend brings it up when the compose file changes or the project
# is not running.

locals {
  whoami_image = "traefik/whoami:v1.11.0"
  whoami_port  = 8081
}

directory "whoami" {
  path = "/opt/whoami"
}

file "whoami_compose" {
  path = "${directory.whoami.path}/compose.yaml"
  content = templatefile("templates/compose.yaml.tmpl", {
    image = local.whoami_image
    port  = local.whoami_port
  })
}

# The image is a resource of its own, so that an image that leaves the
# config is deleted from the host, after the project has moved off it.
exec "whoami_image" {
  command    = "docker pull ${local.whoami_image}"
  unless     = "docker image inspect ${local.whoami_image}"
  undo       = "docker image rm ${local.whoami_image}"
  depends_on = [systemd_service.docker]
}

# Compose recreates what the file changed and leaves the rest alone.
exec "whoami_up" {
  command    = "docker compose -f ${file.whoami_compose.path} up -d --remove-orphans"
  unless     = "docker compose -f ${file.whoami_compose.path} ps -q --status running | grep -q ."
  undo       = "docker compose -f ${file.whoami_compose.path} down"
  triggers   = [file.whoami_compose]
  depends_on = [exec.whoami_image]
}
