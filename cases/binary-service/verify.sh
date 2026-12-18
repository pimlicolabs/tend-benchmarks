#!/usr/bin/env bash
# Checks the end state of case binary-service: verify.sh v1|v2
set -u

case "${1:-}" in
  v1)
    VER=1.12.1
    TAR_SHA=b51d8a76aa2a9156a55d501aca6276fae09e262259a5e4e831d2c2222f084e63
    BIN_SHA=1108f7453ecfe4a72f131c73b69537c171840ad4f1713a2402328ad56cf12e09
    PORT=9100
    ARGS="--web.listen-address=:9100 --collector.systemd"
    GONE_VER="" GONE_PORT=""
    ;;
  v2)
    VER=1.13.1
    TAR_SHA=5c00c5234f1ee45900b25539a5a0ab82146a098c15c16a4ec3bc855b597a6477
    BIN_SHA=5c7887543589ddea913d4fe0b29a2e32ca644646d9b0dcaf91e3d6cc767440e1
    PORT=9200
    ARGS="--web.listen-address=:9200"
    GONE_VER=1.12.1 GONE_PORT=9100
    ;;
  *) echo "usage: verify.sh v1|v2" >&2; exit 2 ;;
esac

DIR=/opt/node_exporter
NAME=node_exporter-$VER.linux-amd64
TARBALL=$DIR/$NAME.tar.gz
BIN=/usr/local/bin/node_exporter
UNIT=/etc/systemd/system/node_exporter.service
SVC=node_exporter.service

failed=0
ok() { echo "ok: $1"; }
fail() { echo "FAIL: $1"; failed=1; }
# expect WHAT ACTUAL EXPECTED
expect() {
  if [ "$2" = "$3" ]; then ok "$1"; else fail "$1 (expected '$3', got '$2')"; fi
}
# owner:group, octal mode and type of a path, without following symlinks
meta() { stat -c '%U:%G %a %F' "$1" 2>/dev/null || echo missing; }
prop() { systemctl show -p "$1" --value "$SVC" 2>/dev/null; }

# --- system user -------------------------------------------------------------
pw=$(getent passwd node_exporter)
if [ -z "$pw" ]; then
  fail "user node_exporter exists"
else
  ok "user node_exporter exists"
  IFS=: read -r _ _ uid gid _ home shell <<<"$pw"
  gr=$(getent group node_exporter)
  ggid=$(cut -d: -f3 <<<"$gr")
  if [ "$uid" -lt 1000 ]; then ok "node_exporter is a system user (uid $uid)"
  else fail "node_exporter is a system user (uid $uid is not below 1000)"; fi
  if [ -n "$gr" ] && [ "$ggid" -lt 1000 ]; then ok "group node_exporter is a system group (gid $ggid)"
  else fail "group node_exporter is a system group (got '$gr')"; fi
  expect "node_exporter's primary group is node_exporter" "$gid" "$ggid"
  expect "node_exporter has no supplementary groups" "$(id -nG node_exporter)" node_exporter
  expect "node_exporter's home is /nonexistent" "$home" /nonexistent
  expect "node_exporter's shell is /usr/sbin/nologin" "$shell" /usr/sbin/nologin
  expect "node_exporter's password is locked" "$(passwd -S node_exporter | awk '{print $2}')" L
fi
if [ -e /nonexistent ]; then fail "/nonexistent does not exist"; else ok "/nonexistent does not exist"; fi

# --- download ----------------------------------------------------------------
expect "$DIR is a root:root 0755 directory" "$(meta "$DIR")" "root:root 755 directory"
expect "$TARBALL is a root:root 0644 file" "$(meta "$TARBALL")" "root:root 644 regular file"
expect "$TARBALL has the pinned SHA-256" "$(sha256sum "$TARBALL" 2>/dev/null | cut -d' ' -f1)" "$TAR_SHA"
entries=$(ls -A "$DIR" 2>/dev/null | LC_ALL=C sort | paste -sd' ')
if [ "$entries" = "$NAME.tar.gz" ] || { [ "$entries" = "$NAME $NAME.tar.gz" ] && [ -d "$DIR/$NAME" ]; }; then
  ok "$DIR holds only the $VER tarball (and optionally its extracted directory)"
else
  fail "$DIR holds only the $VER tarball (and optionally its extracted directory) (got '$entries')"
fi
if [ -n "$GONE_VER" ]; then
  gone=$(ls -A "$DIR" 2>/dev/null | grep -F "$GONE_VER" | paste -sd' ')
  expect "nothing of $GONE_VER remains in $DIR" "$gone" ""
fi

# --- binary ------------------------------------------------------------------
expect "$BIN is a root:root 0755 regular file" "$(meta "$BIN")" "root:root 755 regular file"
expect "$BIN is the $VER binary" "$(sha256sum "$BIN" 2>/dev/null | cut -d' ' -f1)" "$BIN_SHA"
left=$(find /tmp /var/tmp -mindepth 1 -maxdepth 1 -name 'node_exporter*' 2>/dev/null
       find /usr/local/bin -mindepth 1 -maxdepth 1 \( -name LICENSE -o -name NOTICE -o -name 'node_exporter-*' \) 2>/dev/null)
expect "nothing from the archive is left in /tmp, /var/tmp or /usr/local/bin" "$(paste -sd' ' <<<"$left")" ""

# --- unit file ---------------------------------------------------------------
expected_unit=$(cat <<EOF
[Unit]
Description=Prometheus Node Exporter
Documentation=https://github.com/prometheus/node_exporter
Wants=network-online.target
After=network-online.target

[Service]
Type=exec
User=node_exporter
Group=node_exporter
ExecStart=/usr/local/bin/node_exporter $ARGS
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
)
expect "$UNIT is a root:root 0644 file" "$(meta "$UNIT")" "root:root 644 regular file"
if [ ! -f "$UNIT" ]; then
  fail "$UNIT has the expected content (missing)"
elif diff -q <(printf '%s\n' "$expected_unit") "$UNIT" >/dev/null 2>&1; then
  ok "$UNIT has the expected content"
else
  fail "$UNIT has the expected content: $(diff <(printf '%s\n' "$expected_unit") "$UNIT" 2>&1 | grep '^[<>\\]' | paste -sd'|')"
fi

# --- service -----------------------------------------------------------------
expect "$SVC is loaded from $UNIT" "$(prop LoadState) $(prop FragmentPath)" "loaded $UNIT"
expect "$SVC has no drop-ins" "$(prop DropInPaths | tr ' ' '\n' | grep -F node_exporter.service.d | paste -sd' ')" ""
expect "systemd has loaded the current unit file" "$(prop NeedDaemonReload)" no
expect "$SVC is enabled" "$(prop UnitFileState)" enabled
expect "$SVC is running" "$(prop ActiveState)/$(prop SubState)" active/running

# both in microseconds since the epoch; empty when never started / missing
active_since=$(systemctl show -p ActiveEnterTimestamp --timestamp=us+utc --value "$SVC" 2>/dev/null)
started=""
[ -n "$active_since" ] && started=$(date -u -d "$active_since" +%s%6N 2>/dev/null)
written=$(stat -c %.6Y "$UNIT" 2>/dev/null | tr -d .)
if [ -n "$started" ] && [ -n "$written" ] && [ "$started" -ge "$written" ]; then
  ok "$SVC (re)started after $UNIT was last written"
else
  fail "$SVC (re)started after $UNIT was last written (active since '${started:-never}', written '${written:-never}', in us)"
fi

pid=$(prop MainPID)
if [ "${pid:-0}" -gt 0 ] && [ -r "/proc/$pid/cmdline" ]; then
  ok "$SVC has a main process ($pid)"
  # shellcheck disable=SC2086 # ARGS is a list of words
  expect "the process's command line" "$(tr '\0' '\n' <"/proc/$pid/cmdline" | paste -sd' ')" \
    "$(printf '%s\n' "$BIN" $ARGS | paste -sd' ')"
  expect "the process runs as node_exporter:node_exporter" \
    "$(awk '/^Uid:/{u=$2} /^Gid:/{g=$2} END{print u":"g}' "/proc/$pid/status")" \
    "$(id -u node_exporter 2>/dev/null):$(getent group node_exporter | cut -d: -f3)"
  expect "the process executes the current $BIN (restarted onto it)" \
    "$(stat -L -c %d:%i "/proc/$pid/exe" 2>/dev/null)" "$(stat -c %d:%i "$BIN" 2>/dev/null)"
  listen=$(ss -Hltnp "sport = :$PORT" 2>/dev/null | awk -v p="pid=$pid," -v port="$PORT" \
    'index($0, p) && ($4 == "*:" port || $4 == "0.0.0.0:" port || $4 == "[::]:" port) {print $4}' | head -n1)
  if [ -n "$listen" ]; then ok "it listens on all addresses, port $PORT ($listen)"
  else fail "it listens on all addresses, port $PORT (got: $(ss -Hltnp "sport = :$PORT" | paste -sd'|'))"; fi
else
  fail "$SVC has a main process"
fi
if [ -n "$GONE_PORT" ]; then
  expect "nothing listens on port $GONE_PORT" "$(ss -Hltn "sport = :$GONE_PORT" | paste -sd'|')" ""
fi

# --- metrics -----------------------------------------------------------------
metrics=""
for _ in $(seq 10); do
  metrics=$(curl -fsS --max-time 5 "http://127.0.0.1:$PORT/metrics" 2>/dev/null) && break
  sleep 0.5
done
if [ -z "$metrics" ]; then
  fail "GET http://127.0.0.1:$PORT/metrics answers"
else
  ok "GET http://127.0.0.1:$PORT/metrics answers"
  if grep '^node_exporter_build_info{' <<<"$metrics" | grep -qF "version=\"$VER\""; then
    ok "the metrics report version $VER"
  else
    fail "the metrics report version $VER (got: $(grep '^node_exporter_build_info{' <<<"$metrics"))"
  fi
  if [[ " $ARGS " == *" --collector.systemd "* ]]; then
    expect "the systemd collector is enabled and succeeds" \
      "$(grep -F 'node_scrape_collector_success{collector="systemd"}' <<<"$metrics")" \
      'node_scrape_collector_success{collector="systemd"} 1'
  else
    expect "the systemd collector is off" "$(grep -F 'collector="systemd"' <<<"$metrics" | paste -sd'|')" ""
  fi
fi

exit "$failed"
