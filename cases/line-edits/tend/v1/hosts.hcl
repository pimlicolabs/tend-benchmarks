# Internal service names in /etc/hosts: a marked block at the end of the
# file. The rest of the file is cloud-init's and stays as it is. tend has no
# resource for a block in a file, so this is a guarded command.

locals {
  internal_hosts = [
    "10.0.0.10 db.internal",
    "10.0.0.11 cache.internal",
  ]

  hosts_block = join("\n", concat(["# BEGIN internal hosts"], local.internal_hosts, ["# END internal hosts"]))

  # The block's lines in /etc/hosts, markers included, as a sed address.
  hosts_block_lines = "/^# BEGIN internal hosts$/,/^# END internal hosts$/"

  # Succeeds when /etc/hosts holds exactly this block.
  hosts_block_present = "[ \"$(sed -n '${local.hosts_block_lines}p' /etc/hosts)\" = '${local.hosts_block}' ]"
}

exec "internal_hosts" {
  # Replace the block between its markers, or append it at the end. The
  # file is rewritten in place, so it keeps its owner and mode.
  command = <<-EOT
    BLOCK='${local.hosts_block}' awk '
      $0 == "# BEGIN internal hosts" { print ENVIRON["BLOCK"]; skip = found = 1 }
      !skip { print }
      $0 == "# END internal hosts" { skip = 0 }
      END { if (!found) print ENVIRON["BLOCK"] }
    ' /etc/hosts > /etc/hosts.new &&
      cat /etc/hosts.new > /etc/hosts &&
      rm /etc/hosts.new
  EOT
  unless  = local.hosts_block_present
  # A changed block is written before tend undoes this one: delete the block
  # only while it is still this one.
  undo = "if ${local.hosts_block_present}; then sed -i '${local.hosts_block_lines}d' /etc/hosts; fi"
}
