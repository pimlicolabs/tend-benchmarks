# sshd hardening. The drop-in sorts before the image's own drop-ins, and
# sshd keeps the first value it reads for each keyword. Key logins keep
# working, so the change never locks anyone out.

file "sshd_hardening" {
  path     = "/etc/ssh/sshd_config.d/10-hardening.conf"
  content  = <<-EOT
    PasswordAuthentication no
    PermitRootLogin prohibit-password
    X11Forwarding no
    MaxAuthTries 3
  EOT
  validate = "/usr/sbin/sshd -t -f %s"
}

# Reload, not restart: sshd checks the whole config first, and open sessions
# survive.
systemd_service "ssh" {
  name        = "ssh"
  enabled     = false # Ubuntu enables ssh.socket, which starts it
  reloaded_by = file.sshd_hardening
}
