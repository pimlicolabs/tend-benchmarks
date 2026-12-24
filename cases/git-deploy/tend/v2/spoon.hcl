# Spoon-Knife, deployed from its git repository: a checkout owned by the app
# user at a pinned commit, a build whenever the checked-out commit changes,
# and a systemd service restarted after each build.

locals {
  spoon_repository = "https://github.com/octocat/Spoon-Knife"
  spoon_commit     = "a30c19e3f13765a3b48829788bc1cb8b4e95cee4"
  spoon_port       = 8001
}

apt_package "git" {
  name = "git"
}

# The app user's home is the checkout: git_repo creates it, owned by app.
user "app" {
  name   = "app"
  system = true
  home   = "/srv/app"
  shell  = "/usr/sbin/nologin"
}

git_repo "spoon" {
  url        = local.spoon_repository
  path       = user.app.home
  commit     = local.spoon_commit
  user       = user.app.name
  depends_on = [apt_package.git]
}

# Runs when the checkout moves, and when its output is missing.
exec "spoon_build" {
  command      = "cd ${git_repo.spoon.path} && git rev-parse HEAD > REVISION"
  creates      = "${git_repo.spoon.path}/REVISION"
  undo         = "rm -f ${git_repo.spoon.path}/REVISION"
  user         = user.app.name
  triggered_by = [git_repo.spoon]
}

systemd_service "spoon" {
  name         = "spoon"
  unit_file    = templatefile("templates/spoon.service.tmpl", { port = local.spoon_port })
  triggered_by = [exec.spoon_build]
}
