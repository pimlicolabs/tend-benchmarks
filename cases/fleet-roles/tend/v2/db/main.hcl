variable "maxmemory" {
  description = "How much memory Redis may use, such as 64mb."
}

apt_package "redis" {
  name = "redis-server"
}

file "redis_conf" {
  path  = "/etc/redis/redis.conf"
  owner = "redis"
  group = "redis"
  mode  = "0640"
  content = templatefile("templates/redis.conf.tmpl", {
    address   = var.address
    maxmemory = var.maxmemory
  })
  depends_on = apt_package.redis
}

systemd_service "redis" {
  name         = "redis-server"
  running      = true
  restarted_by = file.redis_conf
}
