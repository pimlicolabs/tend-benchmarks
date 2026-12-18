# One config file per site, all from one template. A site that leaves the
# list has its file deleted.

locals {
  # tend has no range(), so the site numbers are listed.
  site_numbers = [
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10,
    11, 12, 13, 14, 15, 16, 17, 18, 19, 20,
    21, 22, 23, 24, 25, 26, 27, 28, 29, 30,
    31, 32, 33, 34, 35, 36, 37, 38, 39, 40,
    41, 42, 43, 44, 45, 46, 47, 48, 49, 50,
    51, 52, 53, 54, 55, 56, 57, 58, 59, 60,
    61, 62, 63, 64, 65, 66, 67, 68, 69, 70,
    71, 72, 73, 74, 75, 76, 77, 78, 79, 80,
    81, 82, 83, 84, 85, 86, 87, 88, 89, 90,
    91, 92, 93, 94, 95, 96, 97, 98, 99, 100,
  ]

  # Site name => port: site-007 => 9007.
  sites = { for n in local.site_numbers : format("site-%03d", n) => 9000 + n }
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
