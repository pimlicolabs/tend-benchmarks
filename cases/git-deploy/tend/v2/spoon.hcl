# Spoon-Knife, deployed from its git repository: a checkout owned by the app
# user at a pinned commit, a build whenever the checked-out commit changes,
# and a systemd service restarted after each build.

locals {
  spoon_repository = "https://github.com/octocat/Spoon-Knife"
  spoon_branch     = "main"
  spoon_revision   = "a30c19e3f13765a3b48829788bc1cb8b4e95cee4"
  spoon_port       = 8001
}

apt_package "git" {
  name = "git"
}

# The checkout is the app user's home.
user "app" {
  name   = "app"
  system = true
  home   = "/srv/app"
  shell  = "/usr/sbin/nologin"
}

directory "app" {
  path  = user.app.home
  owner = user.app.name
  group = user.app.name
}

# git_repo only clones into a path that does not exist yet, and app cannot
# create one in /srv: the first clone goes into the empty directory above.
# The checkout is removed with directory.app.
exec "spoon_clone" {
  command      = "git clone --branch ${local.spoon_branch} ${local.spoon_repository} ${directory.app.path}"
  creates      = "${directory.app.path}/.git"
  user         = user.app.name
  irreversible = true
  depends_on   = [apt_package.git]
}

# git_repo follows a branch only: a pinned commit is checked out detached.
exec "spoon_checkout" {
  command      = "cd ${directory.app.path} && git fetch origin && git checkout --detach ${local.spoon_revision}"
  unless       = "test \"$(git -C ${directory.app.path} rev-parse HEAD)\" = ${local.spoon_revision}"
  user         = user.app.name
  irreversible = true
  depends_on   = [exec.spoon_clone]
}

# Runs when the checkout moves, and when its output is missing.
exec "spoon_build" {
  command  = "cd ${directory.app.path} && git rev-parse HEAD > REVISION"
  creates  = "${directory.app.path}/REVISION"
  undo     = "rm -f ${directory.app.path}/REVISION"
  user     = user.app.name
  triggers = [exec.spoon_checkout]
}

systemd_service "spoon" {
  name      = "spoon"
  unit_file = templatefile("templates/spoon.service.tmpl", { port = local.spoon_port })
  triggers  = [exec.spoon_build]
}
