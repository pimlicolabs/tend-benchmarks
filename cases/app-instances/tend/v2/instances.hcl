# The instances of one small web service, all from modules/instance. One that
# leaves the map leaves the host: its service, user and files are deleted.

directory "instances" {
  path = "/etc/instances"
}

module "instance" {
  source = "./modules/instance"
  for_each = {
    alpha = { port = 8081, message = "Welcome to alpha" }
    gamma = { port = 8093, message = "Gamma, second edition" }
    delta = { port = 8084, message = "Delta has just opened" }
  }

  name       = each.key
  port       = each.value.port
  message    = each.value.message
  depends_on = directory.instances
}
