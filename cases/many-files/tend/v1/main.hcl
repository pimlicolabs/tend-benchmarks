locals {
  sites = { for n in range(1, 101) : format("site-%03d", n) => 9000 + n }
}

directory "sites" {
  path = "/etc/bench/sites"
}

file "site" {
  for_each = local.sites
  path     = "${directory.sites.path}/${each.key}.conf"
  content = templatefile("templates/site.conf.tmpl", {
    name = each.key
    port = each.value
  })
}
