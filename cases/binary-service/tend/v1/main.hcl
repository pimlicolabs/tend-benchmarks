locals {
  node_exporter_version = "1.12.1"
  # The linux-amd64 line of the release's sha256sums.txt.
  node_exporter_sha256  = "b51d8a76aa2a9156a55d501aca6276fae09e262259a5e4e831d2c2222f084e63"
  node_exporter_release = "node_exporter-${local.node_exporter_version}.linux-amd64"

  node_exporter_listen_address = ":9100"
  node_exporter_collectors     = ["systemd"]
}

user "node_exporter" {
  name   = "node_exporter"
  system = true
  home   = "/nonexistent"
  shell  = "/usr/sbin/nologin"
}

directory "node_exporter_release" {
  path = "/opt/node_exporter"
}

download "node_exporter" {
  url    = "https://github.com/prometheus/node_exporter/releases/download/v${local.node_exporter_version}/${local.node_exporter_release}.tar.gz"
  path   = "${directory.node_exporter_release.path}/${local.node_exporter_release}.tar.gz"
  sha256 = local.node_exporter_sha256
}

# tend's archive resource would extract the whole tarball, LICENSE and NOTICE
# too. Its files belong to uid 1001, hence --no-same-owner.
exec "node_exporter_binary" {
  command = "tar -xzf ${download.node_exporter.path} -C /usr/local/bin --strip-components=1 --no-same-owner ${local.node_exporter_release}/node_exporter"
  unless  = <<-EOT
    test "$(stat -c '%U:%G %a' /usr/local/bin/node_exporter)" = "root:root 755" &&
      /usr/local/bin/node_exporter --version | grep -qF "version ${local.node_exporter_version} "
  EOT
  undo    = "rm -f /usr/local/bin/node_exporter"
}

systemd_service "node_exporter" {
  name = "node_exporter"
  unit_file = templatefile("templates/node_exporter.service.tmpl", {
    listen_address = local.node_exporter_listen_address
    collectors     = local.node_exporter_collectors
  })
  restarted_by = exec.node_exporter_binary
  depends_on   = user.node_exporter
}
