# Every host finds the others, and itself, by name.

variable "address" {
  description = "The host's address. The configs of other hosts read it from fleet."
}

hosts_entry "fleet" {
  for_each = fleet.hosts
  address  = each.value.vars.address
  names    = [each.key]
}
