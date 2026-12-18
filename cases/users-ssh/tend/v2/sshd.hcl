# sshd hardening. The drop-in sorts before the image's own drop-ins, and
# sshd keeps the first value it reads for each keyword. Key logins keep
# working, so the change never locks anyone out.

file "sshd_hardening" {
  path     = "/etc/ssh/sshd_config.d/10-hardening.conf"
  content  = <<-EOT
    PasswordAuthentication no
    PermitRootLogin prohibit-password
    X11Forwarding no
    MaxAuthTries 5
  EOT
  validate = "/usr/sbin/sshd -t -f %s"
}

# Reload, not restart: sshd checks the whole config first, and open sessions
# survive. Ubuntu socket-activates ssh, so the units are left as they are.
#
# Not trigger_action = "reload" on a systemd_service "ssh": tend fires no
# triggers in the run that starts managing a service, so the first deploy
# would not reload sshd. sshd rewrites its pid file whenever it starts or
# reloads: the guard reloads it unless it has since the drop-in last changed,
# and the trigger when this run changes the drop-in.
exec "ssh_reload" {
  command      = "systemctl reload ssh"
  unless       = "test /run/sshd.pid -nt ${file.sshd_hardening.path}"
  triggers     = [file.sshd_hardening]
  irreversible = true
}
