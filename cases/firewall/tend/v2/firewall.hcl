# Host firewall with ufw: incoming traffic denied except the ports below,
# outgoing allowed.

apt_package "ufw" {
  name = "ufw"
}

firewall_port "public" {
  for_each   = toset(["22", "443"])
  port       = each.key
  depends_on = [apt_package.ufw]
}

firewall_port "internal" {
  port       = 8443
  source     = "10.0.0.0/8"
  depends_on = [apt_package.ufw]
}

# ufw's default policies. The firewall resource takes any refusal of incoming
# traffic, REJECT too, and leaves outgoing traffic alone.
file_line "ufw_policy" {
  for_each = {
    INPUT  = "DROP"
    OUTPUT = "ACCEPT"
  }
  path       = "/etc/default/ufw"
  line       = "DEFAULT_${each.key}_POLICY=\"${each.value}\""
  regexp     = "^DEFAULT_${each.key}_POLICY="
  depends_on = [apt_package.ufw]
}

# Turned on once the rules are in, ssh's among them.
firewall "host" {
  triggered_by = [file_line.ufw_policy]
  depends_on   = [firewall_port.public, firewall_port.internal]
}
