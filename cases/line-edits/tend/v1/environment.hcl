# APP_ENV for login sessions, from /etc/environment (read by pam_env as
# KEY=VALUE lines, not by a shell). The file's PATH line is Ubuntu's and stays
# as it is.

file_line "app_env" {
  path   = "/etc/environment"
  line   = "APP_ENV=production"
  regexp = "^APP_ENV="
}
