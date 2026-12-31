apt_package "nginx" {
  name = "nginx"
}

directory "site" {
  path = "/var/www/bench"
}

file "site" {
  for_each = toset(["index.html", "robots.txt", "health"])
  path     = "${directory.site.path}/${each.key}"
  content  = file("files/${each.key}")
}

file "vhost" {
  path = "/etc/nginx/sites-available/bench"
  content = templatefile("templates/bench.conf.tmpl", {
    server_name = "app.example.com"
    port        = 8080
  })
  depends_on = apt_package.nginx
}

symlink "vhost" {
  path   = "/etc/nginx/sites-enabled/bench"
  target = file.vhost.path
}

symlink "default_site" {
  path       = "/etc/nginx/sites-enabled/default"
  absent     = true
  depends_on = apt_package.nginx
}

# Not the file's validate: nginx can only check its complete config.
exec "nginx_test" {
  command      = "nginx -t"
  unless       = "nginx -t -q"
  triggered_by = [file.vhost, symlink.vhost, symlink.default_site]
  irreversible = true
}

systemd_service "nginx" {
  name        = "nginx"
  running     = true
  reloaded_by = exec.nginx_test
}
