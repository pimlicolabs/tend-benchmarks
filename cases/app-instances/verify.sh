#!/usr/bin/env bash
# Checks the end state of case app-instances: verify.sh v1|v2
set -u

declare -A port message
case "${1:-}" in
  v1)
    names=(alpha beta gamma)
    port=([alpha]=8081 [beta]=8082 [gamma]=8083)
    message=([alpha]="Welcome to alpha" [beta]="Beta is for testing" [gamma]="Gamma, first edition")
    # the unit's line that v2 adds, and the policy systemd then has loaded
    RESTART_LINE="" RESTART=no
    gone=() gone_ports=()
    ;;
  v2)
    names=(alpha delta gamma)
    port=([alpha]=8081 [delta]=8084 [gamma]=8093)
    message=([alpha]="Welcome to alpha" [delta]="Delta has just opened" [gamma]="Gamma, second edition")
    RESTART_LINE="Restart=always" RESTART=always
    gone=(beta) gone_ports=(8082 8083)
    ;;
  *) echo "usage: verify.sh v1|v2" >&2; exit 2 ;;
esac

UNITS=/etc/systemd/system

failed=0
ok() { echo "ok: $1"; }
fail() { echo "FAIL: $1"; failed=1; }
# expect WHAT ACTUAL EXPECTED
expect() {
  if [ "$2" = "$3" ]; then ok "$1"; else fail "$1 (expected '$3', got '$2')"; fi
}
# owner:group, octal mode and type of a path, without following symlinks
meta() { stat -c '%U:%G %a %F' "$1" 2>/dev/null || echo missing; }
# holds WHAT FILE: FILE's content is exactly stdin
holds() {
  local out
  if [ ! -f "$2" ]; then fail "$1 (missing)"
  elif out=$(diff - "$2" 2>&1); then ok "$1"
  else fail "$1: $(grep '^[<>\\]' <<<"$out" | head -c 400 | paste -sd'|')"; fi
}
# one per line, sorted, on one line
line() { LC_ALL=C sort | paste -sd' '; }
# each NAME of the instances, put into FORMAT (a printf format with one %s)
each() { printf "$1\n" "${names[@]}" | line; }

unit_text() {  # unit_text NAME
  cat <<UNIT
[Unit]
Description=Instance $1
After=network.target

[Service]
Type=exec
User=svc-$1
Group=svc-$1
EnvironmentFile=/etc/instances/$1.env
ExecStart=/usr/bin/python3 -m http.server \$PORT --directory /srv/$1
${RESTART_LINE:+$RESTART_LINE
}
[Install]
WantedBy=multi-user.target
UNIT
}

# --- what every instance shares ----------------------------------------------
expect "/srv is a root:root 0755 directory" "$(meta /srv)" "root:root 755 directory"
expect "/etc/instances is a root:root 0755 directory" "$(meta /etc/instances)" "root:root 755 directory"
if [ -e /nonexistent ]; then fail "/nonexistent does not exist"; else ok "/nonexistent does not exist"; fi

# --- exactly these instances, and nothing of another one ---------------------
expect "/srv holds exactly the instances' directories" "$(ls -A /srv | line)" "$(each %s)"
expect "/etc/instances holds exactly the instances' env files" \
  "$(ls -A /etc/instances 2>/dev/null | line)" "$(each %s.env)"
expect "$UNITS has exactly the instances' units, each enabled once" \
  "$(find "$UNITS" -name 'instance-*' -printf '%P\n' | line)" \
  "$({ printf 'instance-%s.service\n' "${names[@]}"; printf 'multi-user.target.wants/instance-%s.service\n' "${names[@]}"; } | line)"
expect "systemd has exactly the instances' services loaded" \
  "$(systemctl list-units --all --plain --no-legend 'instance-*' | awk '{print $1}' | line)" "$(each instance-%s.service)"
expect "the svc- users are exactly the instances'" "$(getent passwd | cut -d: -f1 | grep '^svc-' | line)" "$(each svc-%s)"
expect "the svc- groups are exactly the instances'" "$(getent group | cut -d: -f1 | grep '^svc-' | line)" "$(each svc-%s)"

# --- each instance -----------------------------------------------------------
check_instance() {  # check_instance NAME PORT MESSAGE
  local name=$1 port=$2 message=$3
  local user=svc-$1 dir=/srv/$1 env=/etc/instances/$1.env svc=instance-$1.service
  local unit=$UNITS/$svc url=http://127.0.0.1:$2/
  local pw gr uid gid ggid home shell started written f pid listen k v
  local -A p=()

  # user
  pw=$(getent passwd "$user")
  if [ -z "$pw" ]; then
    fail "$name: user $user exists"
  else
    ok "$name: user $user exists"
    IFS=: read -r _ _ uid gid _ home shell <<<"$pw"
    gr=$(getent group "$user")
    ggid=$(cut -d: -f3 <<<"$gr")
    if [ "$uid" -lt 1000 ]; then ok "$name: $user is a system user (uid $uid)"
    else fail "$name: $user is a system user (uid $uid is not below 1000)"; fi
    if [ -n "$gr" ] && [ "$ggid" -lt 1000 ]; then ok "$name: group $user is a system group (gid $ggid)"
    else fail "$name: group $user is a system group (got '$gr')"; fi
    expect "$name: $user's primary group is $user" "$gid" "$ggid"
    expect "$name: $user has no supplementary groups" "$(id -nG "$user")" "$user"
    expect "$name: $user's home is /nonexistent" "$home" /nonexistent
    expect "$name: $user's shell is /usr/sbin/nologin" "$shell" /usr/sbin/nologin
    expect "$name: $user's password is locked" "$(passwd -S "$user" | awk '{print $2}')" L
  fi

  # files
  expect "$name: $dir is a $user:$user 0755 directory" "$(meta "$dir")" "$user:$user 755 directory"
  expect "$name: $dir holds only index.html" "$(ls -A "$dir" 2>/dev/null | line)" index.html
  expect "$name: $dir/index.html is a $user:$user 0644 file" "$(meta "$dir/index.html")" "$user:$user 644 regular file"
  holds "$name: $dir/index.html holds the message" "$dir/index.html" <<<"$message"
  expect "$name: $env is a root:root 0644 file" "$(meta "$env")" "root:root 644 regular file"
  holds "$name: $env holds PORT=$port" "$env" <<<"PORT=$port"
  expect "$name: $unit is a root:root 0644 file" "$(meta "$unit")" "root:root 644 regular file"
  holds "$name: $unit has the expected content" "$unit" < <(unit_text "$name")

  # service
  while IFS='=' read -r k v; do p[$k]=$v; done < <(systemctl show --timestamp=us+utc \
    -p LoadState,FragmentPath,DropInPaths,NeedDaemonReload,UnitFileState,ActiveState,SubState,Restart,MainPID,ActiveEnterTimestamp \
    "$svc" 2>/dev/null)
  expect "$name: $svc is loaded from $unit" "${p[LoadState]:-} ${p[FragmentPath]:-}" "loaded $unit"
  expect "$name: $svc has no drop-ins" "$(tr ' ' '\n' <<<"${p[DropInPaths]:-}" | grep -F /instance- | line)" ""
  expect "$name: systemd has loaded the current unit file" "${p[NeedDaemonReload]:-}" no
  expect "$name: systemd's restart policy for it is '$RESTART'" "${p[Restart]:-}" "$RESTART"
  expect "$name: $svc is enabled" "${p[UnitFileState]:-}" enabled
  expect "$name: $svc is running" "${p[ActiveState]:-}/${p[SubState]:-}" active/running

  # restarted after the last change of its unit and of its env file: all
  # times in microseconds since the epoch, empty when never started / missing
  started=""
  [ -n "${p[ActiveEnterTimestamp]:-}" ] && started=$(date -u -d "${p[ActiveEnterTimestamp]}" +%s%6N 2>/dev/null)
  for f in "$unit" "$env"; do
    written=$(stat -c %.6Y "$f" 2>/dev/null | tr -d .)
    if [ -n "$started" ] && [ -n "$written" ] && [ "$started" -ge "$written" ]; then
      ok "$name: $svc (re)started after $f was last written"
    else
      fail "$name: $svc (re)started after $f was last written (active since '${started:-never}', written '${written:-never}', in us)"
    fi
  done

  pid=${p[MainPID]:-0}
  if [ "$pid" -gt 0 ] && [ -r "/proc/$pid/cmdline" ]; then
    ok "$name: $svc has a main process ($pid)"
    expect "$name: the process's command line" "$(tr '\0' '\n' <"/proc/$pid/cmdline" | paste -sd' ')" \
      "/usr/bin/python3 -m http.server $port --directory $dir"
    expect "$name: the process has PORT=$port from the env file" \
      "$(tr '\0' '\n' <"/proc/$pid/environ" | grep '^PORT=' | line)" "PORT=$port"
    expect "$name: the process runs as $user:$user" \
      "$(awk '/^Uid:/{u=$2} /^Gid:/{g=$2} END{print u":"g}' "/proc/$pid/status")" \
      "$(id -u "$user" 2>/dev/null):$(getent group "$user" | cut -d: -f3)"
    listen=""
    for _ in $(seq 20); do
      listen=$(ss -Hltnp "sport = :$port" 2>/dev/null | awk -v p="pid=$pid," 'index($0, p) {print $4}' | line)
      [ -n "$listen" ] && break
      sleep 0.25
    done
    expect "$name: it listens on 0.0.0.0:$port" "$listen" "0.0.0.0:$port"
  else
    fail "$name: $svc has a main process"
  fi
  # the body and, right after it, the status
  if cmp -s <(curl -s --max-time 5 -w '%{http_code}' "$url") <(printf '%s\n200' "$message"); then
    ok "$name: GET $url answers 200 with the message"
  else
    fail "$name: GET $url answers 200 with the message (got: $(curl -s --max-time 5 -w '%{http_code}' "$url" | head -c 200 | tr '\n' '|'))"
  fi
}
for n in "${names[@]}"; do check_instance "$n" "${port[$n]}" "${message[$n]}"; done

# --- the removed instance ----------------------------------------------------
for n in "${gone[@]}"; do
  svc=instance-$n.service
  expect "$n: systemd does not know $svc" \
    "$(systemctl show -p LoadState,ActiveState --value "$svc" 2>/dev/null | line)" "inactive not-found"
  expect "$n: no process serves /srv/$n" "$(pgrep -af -- "--directory /srv/$n" | paste -sd'|')" ""
  for db in passwd shadow group gshadow; do
    expect "$n: no svc-$n in $db" "$(getent "$db" "svc-$n" | cut -d: -f1)" ""
  done
  for f in "$UNITS/$svc" "$UNITS/multi-user.target.wants/$svc" "/etc/instances/$n.env" "/srv/$n"; do
    if [ -e "$f" ] || [ -L "$f" ]; then fail "$n: $f is gone"; else ok "$n: $f is gone"; fi
  done
done
for n in "${gone_ports[@]}"; do
  expect "nothing listens on port $n" "$(ss -Hltnp "sport = :$n" | paste -sd'|')" ""
done

exit "$failed"
