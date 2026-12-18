# APP_ENV for login sessions, from /etc/environment (read by pam_env as
# KEY=VALUE lines, not by a shell). The file's PATH line is Ubuntu's and stays
# as it is. tend has no resource for a line in a file.

locals {
  app_env = "production"
}

exec "app_env" {
  # Replace the variable's line in place, or append it.
  command = <<-EOT
    if grep -q '^APP_ENV=' /etc/environment; then
      sed -i 's/^APP_ENV=.*/APP_ENV=${local.app_env}/' /etc/environment
    else
      echo 'APP_ENV=${local.app_env}' >> /etc/environment
    fi
  EOT
  unless  = "grep -qx 'APP_ENV=${local.app_env}' /etc/environment"
  # Only this value's line: a new value replaces it before this runs.
  undo = "sed -i '/^APP_ENV=${local.app_env}$/d' /etc/environment"
}
