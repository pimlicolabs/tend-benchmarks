# A 1 GiB swap file, active now and at boot. tend has no swap or fstab
# resource: the file is created and formatted once, turned on whenever it is
# off, and listed in /etc/fstab.

locals {
  swapfile       = "/swapfile"
  swapfile_fstab = "${local.swapfile} none swap sw 0 0"
}

# Never formatted again once it exists: mkswap on a swap file in use would
# destroy what is swapped out. Only root may read it: it will hold memory.
exec "swapfile" {
  command = "fallocate -l 1G ${local.swapfile} && chmod 0600 ${local.swapfile} && mkswap ${local.swapfile}"
  creates = local.swapfile
  undo    = "rm -f ${local.swapfile}"
}

exec "swapon" {
  command    = "swapon ${local.swapfile}"
  unless     = "swapon --show=NAME --noheadings | grep -qxF ${local.swapfile}"
  undo       = "swapoff ${local.swapfile}"
  depends_on = [exec.swapfile]
}

# Run whenever the exact line is missing, so an entry edited by hand is
# replaced rather than joined by a second one.
exec "swapfile_fstab" {
  command    = "sed -i '\\|^${local.swapfile}[[:space:]]|d' /etc/fstab && echo '${local.swapfile_fstab}' >> /etc/fstab"
  unless     = "grep -qxF '${local.swapfile_fstab}' /etc/fstab"
  undo       = "sed -i '\\|^${local.swapfile}[[:space:]]|d' /etc/fstab"
  depends_on = [exec.swapfile]
}
