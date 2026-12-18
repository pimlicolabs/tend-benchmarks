# The deploy user, who may use Docker.

user "deploy" {
  name  = "deploy"
  home  = "/home/deploy"
  shell = "/bin/bash"
}

directory "deploy_home" {
  path  = user.deploy.home
  owner = user.deploy.name
  group = user.deploy.name
  mode  = "0750"
}

# tend's user has no groups attribute. The docker group comes with the
# docker-ce package.
exec "deploy_docker_group" {
  command    = "gpasswd -a ${user.deploy.name} docker"
  unless     = "id -nG ${user.deploy.name} | grep -qw docker"
  undo       = "gpasswd -d ${user.deploy.name} docker"
  depends_on = [apt_package.docker]
}
