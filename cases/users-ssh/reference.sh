#!/usr/bin/env bash
# The users-ssh state in plain bash: reference.sh v1|v2. Proves the spec is
# achievable and that verify.sh accepts it; not benchmarked.
# Runs as root, fed through stdin: commands that could read it get </dev/null.
set -euo pipefail
version=${1:?usage: reference.sh v1|v2}

ALICE='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKpbofidWKfMvPPrtC+fn244Ugvq6qH1H/ElT6tsw912 alice@workstation'
ALICE_2='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINvhtayXeOik66+AgH7xnd3AcRHLBrHQ2W4ss9HIKunl alice@laptop'
BOB='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMLBv+YYqDmmq/VqkIeRJRCBes7OUSZWAQMX0sDx2UiV bob@workstation'
CAROL='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILdHwkgAs+e9CEKNbC9SyCKd8t5/p/XmsofIKGvlD17y carol@workstation'

declare -A keys  # each user's authorized_keys lines, newline-separated
case $version in
  v1) users=(alice bob); gone=(); keys=([alice]="$ALICE" [bob]="$BOB"); max_auth_tries=3 ;;
  v2) users=(alice carol); gone=(bob); keys=([alice]="$ALICE"$'\n'"$ALICE_2" [carol]="$CAROL"); max_auth_tries=5 ;;
  *) echo "usage: reference.sh v1|v2" >&2; exit 2 ;;
esac

# put PATH MODE OWNER GROUP [VALIDATOR...]: make PATH hold stdin's content.
# VALIDATOR, run with the candidate file's path appended, must accept the new
# content before it replaces PATH. Sets changed=1 when the content changed.
put() {
  local path=$1 mode=$2 owner=$3 group=$4 tmp
  shift 4
  tmp=$(mktemp)
  cat >"$tmp"
  if cmp -s "$tmp" "$path"; then
    changed=0
    rm -f "$tmp"
    chown "$owner:$group" "$path"
    chmod "$mode" "$path"
    return
  fi
  changed=1
  if (($#)) && ! "$@" "$tmp" </dev/null >/dev/null; then
    rm -f "$tmp"
    echo "invalid content for $path" >&2
    exit 1
  fi
  chown "$owner:$group" "$tmp"
  chmod "$mode" "$tmp"
  mv -f "$tmp" "$path"
}

getent group admins >/dev/null || groupadd admins

for u in "${users[@]}"; do
  getent passwd "$u" >/dev/null || useradd --create-home --shell /bin/bash "$u"
  usermod --shell /bin/bash --home "/home/$u" --groups admins "$u"
  install -d -m 0750 -o "$u" -g "$u" "/home/$u"
  install -d -m 0700 -o "$u" -g "$u" "/home/$u/.ssh"
  put "/home/$u/.ssh/authorized_keys" 0600 "$u" "$u" <<<"${keys[$u]}"
done

for u in "${gone[@]}"; do
  if getent passwd "$u" >/dev/null; then
    userdel --remove "$u" 2>/dev/null  # warns that there is no mail spool
  fi
  rm -rf "/home/$u"
done

put /etc/sudoers.d/admins 0440 root root visudo -cf <<'EOF'
%admins ALL=(ALL) NOPASSWD:ALL
EOF

put /etc/ssh/sshd_config.d/10-hardening.conf 0644 root root /usr/sbin/sshd -t -f <<EOF
PasswordAuthentication no
PermitRootLogin prohibit-password
X11Forwarding no
MaxAuthTries $max_auth_tries
EOF
if ((changed)); then
  systemctl reload ssh </dev/null
fi
