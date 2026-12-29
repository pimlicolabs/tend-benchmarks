directory "instances" {
  path = "/etc/instances"
}

module "instance" {
  source = "./modules/instance"
  for_each = {
    alpha = { port = 8081, message = "Welcome to alpha" }
    beta  = { port = 8082, message = "Beta is for testing" }
    gamma = { port = 8083, message = "Gamma, first edition" }
  }

  name       = each.key
  port       = each.value.port
  message    = each.value.message
  depends_on = directory.instances
}
