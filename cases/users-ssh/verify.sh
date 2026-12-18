#!/usr/bin/env bash
# Checks the users-ssh end state: verify.sh v1|v2. Prints one line per check,
# "ok: ..." or "FAIL: ...", and exits non-zero when any check fails.
# Runs as root, fed through stdin, so every command gets </dev/null.
set -uo pipefail
version=${1:?usage: verify.sh v1|v2}

ALICE='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKpbofidWKfMvPPrtC+fn244Ugvq6qH1H/ElT6tsw912 alice@workstation'
ALICE_2='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINvhtayXeOik66+AgH7xnd3AcRHLBrHQ2W4ss9HIKunl alice@laptop'
BOB='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMLBv+YYqDmmq/VqkIeRJRCBes7OUSZWAQMX0sDx2UiV bob@workstation'
CAROL='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILdHwkgAs+e9CEKNbC9SyCKd8t5/p/XmsofIKGvlD17y carol@workstation'

declare -A keys  # each user's authorized_keys lines, newline-separated
case $version in
  v1) users=(alice bob); gone=(); keys=([alice]="$ALICE" [bob]="$BOB"); max_auth_tries=3 ;;
  v2) users=(alice carol); gone=(bob); keys=([alice]="$ALICE"$'\n'"$ALICE_2" [carol]="$CAROL"); max_auth_tries=5 ;;
  *) echo "usage: verify.sh v1|v2" >&2; exit 2 ;;
esac

SUDOERS=/etc/sudoers.d/admins
DROPIN=/etc/ssh/sshd_config.d/10-hardening.conf

failed=0
check() {  # check WHAT COMMAND...: one line for COMMAND's exit status
  local what=$1; shift
  if "$@" </dev/null >/dev/null 2>&1; then
    echo "ok: $what"
  else
    echo "FAIL: $what"
    failed=1
  fi
}

# is PATH "TYPE OWNER GROUP MODE": the path itself (not a symlink's target)
is() { [[ $(stat -c '%F %U %G %a' "$1" 2>/dev/null) == "$2" ]]; }

# holds PATH LINE...: PATH is a regular file whose content is exactly LINEs, each newline-terminated
holds() { [[ -f $1 && ! -L $1 ]] && cmp -s "$1" <(printf '%s\n' "${@:2}"); }

passwd_field() { getent passwd "$1" | cut -d: -f"$2"; }
passwd_is() { [[ $(passwd_field "$1" "$2") == "$3" ]]; }
regular_account() { local uid; uid=$(passwd_field "$1" 3) && [[ -n $uid ]] && ((uid >= 1000 && uid < 60000)); }
private_group() { [[ $(id -gn "$1" 2>/dev/null) == "$1" ]]; }
groups_exactly() { [[ $(id -nG "$1" 2>/dev/null | tr ' ' '\n' | sort | paste -sd,) == "$(printf '%s\n' "${@:2}" | sort | paste -sd,)" ]]; }
password_locked() { [[ $(getent shadow "$1" | cut -d: -f2) == [\!*]* ]]; }
regular_group() { local gid; gid=$(getent group "$1" | cut -d: -f3) && [[ -n $gid ]] && ((gid >= 1000 && gid < 60000)); }
members_exactly() { [[ $(getent group "$1" | cut -d: -f4 | tr ',' '\n' | sed '/^$/d' | sort | paste -sd,) == "$(printf '%s\n' "${@:2}" | sort | paste -sd,)" ]]; }
may_sudo_nopasswd() { sudo -l -U "$1" | grep -qF '(ALL) NOPASSWD: ALL'; }
no_account() { ! getent passwd "$1" && ! getent shadow "$1"; }
no_group() { ! getent group "$1"; }
absent() { [[ ! -e $1 && ! -L $1 ]]; }

ssh_units_as_shipped() {
  [[ $(systemctl is-enabled ssh.socket) == enabled && $(systemctl is-enabled ssh.service) == disabled ]] &&
    systemctl is-active --quiet ssh.service
}
sshd_T() { [[ $(/usr/sbin/sshd -T 2>/dev/null | awk -v k="$1" '$1 == k { print $2 }') =~ ^($2)$ ]]; }

# live_max_auth_tries N: the running sshd lets a client try exactly N keys.
# A client on 127.0.0.1 offers 8 throwaway keys as a user that does not exist;
# sshd disconnects it after MaxAuthTries failures.
live_max_auth_tries() {
  local dir args=() i n
  dir=$(mktemp -d) || return 1
  for i in 1 2 3 4 5 6 7 8; do
    ssh-keygen -q -t ed25519 -N '' -C '' -f "$dir/k$i" || { rm -rf "$dir"; return 1; }
    args+=(-i "$dir/k$i")
  done
  ssh -n -v -F /dev/null -o BatchMode=yes -o IdentitiesOnly=yes -o IdentityAgent=none \
    -o PreferredAuthentications=publickey -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 "${args[@]}" \
    verify-probe@127.0.0.1 true >"$dir/log" 2>&1
  n=$(grep -c '^debug1: Offering public key' "$dir/log")
  rm -rf "$dir"
  [[ $n == "$1" ]]
}

# reloaded_since_change PATH: sshd received SIGHUP (a reload) after PATH last
# changed. Both times in microseconds since the epoch.
reloaded_since_change() {
  local mtime last
  mtime=$(stat -c %.6Y "$1") || return 1
  last=$(journalctl -u ssh.service -o short-unix --no-pager -q | grep -F 'Received SIGHUP; restarting.' | tail -n 1 | cut -d' ' -f1)
  [[ $last =~ ^[0-9]+\.[0-9]{6}$ ]] && ((${last/./} > ${mtime/./}))
}

# group
check "group admins exists, regular (GID >= 1000)" regular_group admins
check "group admins: members exactly ${users[*]}" members_exactly admins "${users[@]}"

# users
for u in "${users[@]}"; do
  check "$u: account exists, regular (UID >= 1000)" regular_account "$u"
  check "$u: primary group $u" private_group "$u"
  check "$u: supplementary groups exactly admins" groups_exactly "$u" "$u" admins
  check "$u: shell /bin/bash" passwd_is "$u" 7 /bin/bash
  check "$u: home /home/$u" passwd_is "$u" 6 "/home/$u"
  check "$u: no password (locked)" password_locked "$u"
  check "$u: /home/$u directory $u:$u 0750" is "/home/$u" "directory $u $u 750"
  check "$u: /home/$u/.ssh directory $u:$u 0700" is "/home/$u/.ssh" "directory $u $u 700"
  check "$u: authorized_keys $u:$u 0600" is "/home/$u/.ssh/authorized_keys" "regular file $u $u 600"
  check "$u: authorized_keys content" holds "/home/$u/.ssh/authorized_keys" "${keys[$u]}"
  check "$u: sudo -l lists (ALL) NOPASSWD: ALL" may_sudo_nopasswd "$u"
done

# removed users
for u in "${gone[@]}"; do
  check "$u: account removed (no passwd or shadow entry)" no_account "$u"
  check "$u: group $u removed" no_group "$u"
  check "$u: /home/$u removed" absent "/home/$u"
done

# sudoers
check "$SUDOERS regular file root:root 0440" is "$SUDOERS" "regular file root root 440"
check "$SUDOERS content" holds "$SUDOERS" '%admins ALL=(ALL) NOPASSWD:ALL'
check "visudo -c accepts the sudoers configuration" visudo -c

# sshd
check "$DROPIN regular file root:root 0644" is "$DROPIN" "regular file root root 644"
check "$DROPIN content" holds "$DROPIN" \
  'PasswordAuthentication no' 'PermitRootLogin prohibit-password' 'X11Forwarding no' "MaxAuthTries $max_auth_tries"
check "sshd -t accepts the config" /usr/sbin/sshd -t
check "sshd -T: passwordauthentication no" sshd_T passwordauthentication no
check "sshd -T: permitrootlogin prohibit-password" sshd_T permitrootlogin 'without-password|prohibit-password'
check "sshd -T: x11forwarding no" sshd_T x11forwarding no
check "sshd -T: maxauthtries $max_auth_tries" sshd_T maxauthtries "$max_auth_tries"
check "ssh.socket enabled, ssh.service disabled (socket-activated) and active" ssh_units_as_shipped
check "running sshd enforces MaxAuthTries $max_auth_tries" live_max_auth_tries "$max_auth_tries"
check "ssh reloaded (SIGHUP) after the drop-in last changed" reloaded_since_change "$DROPIN"

# the harness's own access
check "bench: sudo -l still lists NOPASSWD: ALL" may_sudo_nopasswd bench

exit $failed
