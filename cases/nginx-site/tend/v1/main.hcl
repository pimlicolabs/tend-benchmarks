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
  depends_on = apt_package.nginx
}

symlink "vhost" {
  path   = "/etc/nginx/sites-enabled/bench"
  target = file.vhost.path
}

# The package's default site.
symlink "default_site" {
  path       = "/etc/nginx/sites-enabled/default"
  absent     = true
  depends_on = apt_package.nginx
}

# nginx has to accept its complete config, of which the vhost is only a part,
# before it is reloaded or started. When it does not, the run fails with
# nginx's own error, and nginx keeps serving the previous config.
exec "nginx_test" {
  command      = "nginx -t"
  unless       = "nginx -t -q"
  triggered_by = [file.vhost, symlink.vhost, symlink.default_site]
  irreversible = true
}

systemd_service "nginx" {
  name        = "nginx"
  reloaded_by = exec.nginx_test
}
