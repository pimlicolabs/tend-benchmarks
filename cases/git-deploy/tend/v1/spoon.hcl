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

# Every apply fetches and moves the checkout to the branch's latest commit.
# The checkout belongs to the clone above, so leaving the config only stops
# following the branch.
git_repo "spoon" {
  url        = local.spoon_repository
  path       = directory.app.path
  branch     = local.spoon_branch
  user       = user.app.name
  depends_on = [exec.spoon_clone]
  lifecycle {
    on_remove = "forget"
  }
}

# Runs when the checkout moves, and when its output is missing.
exec "spoon_build" {
  command  = "cd ${directory.app.path} && git rev-parse HEAD > REVISION"
  creates  = "${directory.app.path}/REVISION"
  undo     = "rm -f ${directory.app.path}/REVISION"
  user     = user.app.name
  triggers = [git_repo.spoon]
}

systemd_service "spoon" {
  name      = "spoon"
  unit_file = templatefile("templates/spoon.service.tmpl", { port = local.spoon_port })
  triggers  = [exec.spoon_build]
}
