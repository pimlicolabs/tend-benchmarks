# One instance: a page in /srv/<name>, served on its port by its own user.
# The caller manages /etc/instances, where the env files of all instances are.

variable "name" {
  type = string
}

variable "port" {
  type = number
}

variable "message" {
  description = "The text of the page."
  type        = string
}

user "instance" {
  name   = "svc-${var.name}"
  system = true
  home   = "/nonexistent"
  shell  = "/usr/sbin/nologin"
}

directory "site" {
  path  = "/srv/${var.name}"
  owner = user.instance.name
  group = user.instance.name
}

file "page" {
  path    = "${directory.site.path}/index.html"
  owner   = user.instance.name
  group   = user.instance.name
  content = "${var.message}\n"
}

file "env" {
  path    = "/etc/instances/${var.name}.env"
  content = "PORT=${var.port}\n"
}

systemd_service "instance" {
  name = "instance-${var.name}"
  unit_file = templatefile("instance.service.tmpl", {
    name     = var.name
    user     = user.instance.name
    env_file = file.env.path
    site     = directory.site.path
  })
  restarted_by = file.env
  depends_on   = file.page
}
