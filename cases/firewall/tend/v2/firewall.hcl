# Host firewall with ufw: incoming traffic denied except the ports below,
# outgoing allowed. tend has no firewall resource, so each setting is a
# guarded ufw command; a rule removed from ufw_rules is deleted from ufw.

locals {
  # Arguments of `ufw allow`, written as `ufw show added` lists them.
  ufw_rules = toset([
    "22/tcp",
    "443/tcp",
    "from 10.0.0.0/8 to any port 8443 proto tcp",
  ])

  # Arguments of `ufw default`, and the line each saves in /etc/default/ufw.
  ufw_defaults = {
    "deny incoming"  = "DEFAULT_INPUT_POLICY=\"DROP\""
    "allow outgoing" = "DEFAULT_OUTPUT_POLICY=\"ACCEPT\""
  }
}

apt_package "ufw" {
  name = "ufw"
}

# These are ufw's shipped defaults: there is nothing to restore.
exec "ufw_default" {
  for_each     = local.ufw_defaults
  command      = "ufw default ${each.key}"
  unless       = "grep -qxF '${each.value}' /etc/default/ufw"
  irreversible = true
  depends_on   = [apt_package.ufw]
}

exec "ufw_allow" {
  for_each   = local.ufw_rules
  command    = "ufw allow ${each.key}"
  unless     = "ufw show added | grep -qxF 'ufw allow ${each.key}'"
  undo       = "ufw delete allow ${each.key}"
  depends_on = [apt_package.ufw]
}

# Enabled once the rules are in: incoming is denied by default, so enabling
# before the ssh rule exists would refuse every new ssh connection.
exec "ufw_enable" {
  command    = "ufw --force enable"
  unless     = "ufw status | grep -qx 'Status: active'"
  undo       = "ufw disable"
  depends_on = [exec.ufw_allow, exec.ufw_default]
}
