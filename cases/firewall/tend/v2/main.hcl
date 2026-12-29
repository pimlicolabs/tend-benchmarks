apt_package "ufw" {
  name = "ufw"
}

firewall_port "public" {
  for_each   = toset(["22", "443"])
  port       = each.key
  depends_on = apt_package.ufw
}

firewall_port "internal" {
  port       = 8443
  source     = "10.0.0.0/8"
  depends_on = apt_package.ufw
}

# The firewall resource accepts REJECT for incoming traffic too, and leaves the
# outgoing policy alone.
file_line "ufw_policy" {
  for_each = {
    INPUT  = "DROP"
    OUTPUT = "ACCEPT"
  }
  path       = "/etc/default/ufw"
  line       = "DEFAULT_${each.key}_POLICY=\"${each.value}\""
  regexp     = "^DEFAULT_${each.key}_POLICY="
  depends_on = apt_package.ufw
}

# Last: turned on before the ssh rule, ufw would refuse new ssh connections.
firewall "host" {
  triggered_by = file_line.ufw_policy
  depends_on   = [firewall_port.public, firewall_port.internal]
}
