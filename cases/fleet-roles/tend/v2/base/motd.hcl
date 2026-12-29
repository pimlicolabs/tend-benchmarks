variable "role" {
  description = "What the host is for: the name of its group in the fleet file."
}

file "motd" {
  path = "/etc/motd"
  content = templatefile("templates/motd.tmpl", {
    name = fleet.host.name
    role = var.role
  })
}
