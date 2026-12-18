locals {
  role = "api"
}

file "motd" {
  path = "/etc/motd"
  content = templatefile("templates/motd.tmpl", {
    hostname = host.hostname
    role     = local.role
  })
}
