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

# nginx has to accept its complete config, of which the site is only a part,
# before it is reloaded or started. When it does not, the run fails with
# nginx's own error, and nginx keeps serving the previous config.
exec "nginx_test" {
  command      = "nginx -t"
  unless       = "nginx -t -q"
  triggered_by = file.site
  irreversible = true
}

systemd_service "nginx" {
  name        = "nginx"
  reloaded_by = exec.nginx_test
}
