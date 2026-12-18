apt_package "nginx" {
  name = "nginx"
}

directory "site" {
  path = "/var/www/bench"
}

file "site" {
  for_each = toset(["index.html", "robots.txt"])
  path     = "${directory.site.path}/${each.key}"
  content  = file("files/${each.key}")
}

file "vhost" {
  path = "/etc/nginx/sites-available/bench"
  content = templatefile("templates/bench.conf.tmpl", {
    server_name = "bench.example.com"
    port        = 80
  })
  depends_on = [apt_package.nginx]
}

symlink "vhost" {
  path   = "/etc/nginx/sites-enabled/bench"
  target = file.vhost.path
}

systemd_service "nginx" {
  name       = "nginx"
  depends_on = [apt_package.nginx]
}

# Disables the package's default site, tests the config and reloads nginx,
# and does that again whenever the site changes. systemctl reload does not
# test the config: a broken change fails the run here instead.
#
# Not purge_unmanaged on sites-enabled with trigger_action = "reload": the
# package starts nginx on its default site, and a systemd_service fires no
# triggers in the run that creates it, so the first deploy would never
# reload nginx.
exec "nginx_reload" {
  command      = "rm -f /etc/nginx/sites-enabled/default && nginx -t && systemctl reload nginx"
  unless       = "! test -e /etc/nginx/sites-enabled/default"
  triggers     = [file.vhost, symlink.vhost]
  depends_on   = [systemd_service.nginx]
  irreversible = true
}
