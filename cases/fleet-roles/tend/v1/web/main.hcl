apt_package "nginx" {
  name = "nginx"
}

directory "site" {
  path = "/var/www/fleet"
}

file "page" {
  path = "${directory.site.path}/index.html"
  content = templatefile("templates/index.html.tmpl", {
    name       = fleet.host.name
    db_address = values(fleet.groups.db)[0].vars.address
  })
}

file "site" {
  path = "/etc/nginx/conf.d/fleet.conf"
  content = templatefile("templates/fleet.conf.tmpl", {
    server_name = fleet.host.name
    root        = directory.site.path
  })
  depends_on = apt_package.nginx
}

# Not the file's validate: nginx can only check its complete config.
exec "nginx_test" {
  command      = "nginx -t"
  unless       = "nginx -t -q"
  triggered_by = file.site
  irreversible = true
}

systemd_service "nginx" {
  name        = "nginx"
  running     = true
  reloaded_by = exec.nginx_test
}
