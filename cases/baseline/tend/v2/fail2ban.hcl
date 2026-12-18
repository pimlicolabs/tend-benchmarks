# fail2ban with the package's configuration, which enables the sshd jail.

apt_package "fail2ban" {
  name = "fail2ban"
}

systemd_service "fail2ban" {
  name       = "fail2ban"
  depends_on = [apt_package.fail2ban]
}
