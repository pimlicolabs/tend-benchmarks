# Spoon-Knife, deployed from its git repository: a checkout owned by the app
# user that follows main, a build whenever the checked-out commit changes, and
# a systemd service restarted after each build.

locals {
  spoon_repository = "https://github.com/octocat/Spoon-Knife"
  spoon_branch     = "main"
  spoon_port       = 8000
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

# Every apply fetches and moves the checkout to the branch's latest commit.
git_repo "spoon" {
  url        = local.spoon_repository
  path       = user.app.home
  branch     = local.spoon_branch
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
