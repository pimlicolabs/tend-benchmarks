# The system timezone. timedatectl sets the /etc/localtime link and tells
# systemd-timedated; Ubuntu also keeps the zone's name in /etc/timezone,
# which timedatectl leaves alone.

locals {
  timezone = "Europe/Berlin"
}

# Never undone: when the zone changes, the replaced resource must not reset it.
exec "timezone" {
  command      = "timedatectl set-timezone ${local.timezone}"
  unless       = "test \"$(timedatectl show -p Timezone --value)\" = ${local.timezone}"
  irreversible = true
}

file "timezone" {
  path    = "/etc/timezone"
  content = "${local.timezone}\n"
}
