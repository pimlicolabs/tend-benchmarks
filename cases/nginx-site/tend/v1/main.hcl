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

# The package's default site.
symlink "default_site" {
  path       = "/etc/nginx/sites-enabled/default"
  absent     = true
  depends_on = [apt_package.nginx]
}

systemd_service "nginx" {
  name       = "nginx"
  depends_on = [apt_package.nginx]
}

# nginx -t comes first, so a broken config fails the run with nginx's own
# error and is never reloaded: nginx keeps serving the previous one.
#
# Not trigger_action = "reload" on the service: tend fires no triggers in the
# run that starts managing a service, and the package has already started nginx
# on its default site by then. The guard compares the sites with the time
# systemd last saw nginx start or reload, so a reload that is still due, as
# after a failed nginx -t, is made by the next run.
exec "nginx_reload" {
  command      = "nginx -t && systemctl reload nginx"
  unless       = "systemctl is-active -q nginx && ! find /etc/nginx/sites-* -newermt \"$(systemctl show nginx -P StateChangeTimestamp --timestamp=us+utc)\" | grep -q ."
  triggered_by = [file.vhost, symlink.vhost, symlink.default_site]
  depends_on   = [systemd_service.nginx]
  irreversible = true
}
