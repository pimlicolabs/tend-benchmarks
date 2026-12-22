# The deploy user, who may use Docker. The docker group comes with the
# docker-ce package.

user "deploy" {
  name       = "deploy"
  home       = "/home/deploy"
  shell      = "/bin/bash"
  groups     = ["docker"]
  depends_on = [apt_package.docker]
}

directory "deploy_home" {
  path  = user.deploy.home
  owner = user.deploy.name
  group = user.deploy.name
  mode  = "0750"
}
