apt_package "baseline" {
  for_each = toset(["unzip", "zip", "acl"])
  name     = each.key
}
