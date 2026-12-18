#!/usr/bin/env bash
# Checks the end state of case git-deploy: verify.sh v1|v2
set -u

URL=https://github.com/octocat/Spoon-Knife
case "${1:-}" in
  v1)
    PORT=8000 GONE_PORT=""
    PIN=""
    GONE_FILES=""
    ;;
  v2)
    PORT=8001 GONE_PORT=8000
    PIN=a30c19e3f13765a3b48829788bc1cb8b4e95cee4
    GONE_FILES="README.md styles.css"
    ;;
  *) echo "usage: verify.sh v1|v2" >&2; exit 2 ;;
esac

DIR=/srv/app
UNIT=/etc/systemd/system/spoon.service
SVC=spoon.service
EXEC="/usr/bin/python3 -m http.server $PORT --directory $DIR"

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
# git on the checkout as root, without writing anything (no index refresh)
g() { git -c safe.directory="$DIR" --no-optional-locks -C "$DIR" "$@" 2>/dev/null; }
# microseconds since the epoch of a file's last write
mtime_us() { stat -c %.6Y "$1" 2>/dev/null | tr -d .; }

# --- package -----------------------------------------------------------------
expect "package git is installed" "$(dpkg-query -W -f='${Status}' git 2>/dev/null)" "install ok installed"

# --- user --------------------------------------------------------------------
have_app=no
pw=$(getent passwd app)
if [ -z "$pw" ]; then
  fail "user app exists"
else
  have_app=yes
  ok "user app exists"
  IFS=: read -r _ _ uid gid _ home shell <<<"$pw"
  gr=$(getent group app)
  ggid=$(cut -d: -f3 <<<"$gr")
  if [ "$uid" -lt 1000 ]; then ok "app is a system user (uid $uid)"
  else fail "app is a system user (uid $uid is not below 1000)"; fi
  if [ -n "$gr" ] && [ "$ggid" -lt 1000 ]; then ok "group app is a system group (gid $ggid)"
  else fail "group app is a system group (got '$gr')"; fi
  expect "app's primary group is app" "$gid" "$ggid"
  expect "app has no supplementary groups" "$(id -nG app)" app
  expect "app's home is $DIR" "$home" "$DIR"
  expect "app's shell is /usr/sbin/nologin" "$shell" /usr/sbin/nologin
  expect "app's password is locked" "$(passwd -S app | awk '{print $2}')" L
fi

# --- directories -------------------------------------------------------------
expect "/srv is a root:root 0755 directory" "$(meta /srv)" "root:root 755 directory"
expect "$DIR is an app:app 0755 directory" "$(meta "$DIR")" "app:app 755 directory"

# --- checkout ----------------------------------------------------------------
expect "$DIR/.git is a directory (a non-bare checkout)" "$(meta "$DIR/.git" | cut -d' ' -f3-)" directory
expect "$DIR is a working tree" "$(g rev-parse --is-inside-work-tree) $(g rev-parse --show-toplevel)" "true $DIR"
expect "the only remote is origin" "$(g remote | paste -sd' ')" origin
expect "origin's URL" "$(g config --get remote.origin.url)" "$URL"

head=$(g rev-parse --verify -q 'HEAD^{commit}')
if [ -z "$PIN" ]; then
  want=""
  for _ in 1 2 3; do
    want=$(timeout 30 git ls-remote "$URL" refs/heads/main 2>/dev/null | cut -f1) && [ -n "$want" ] && break
    sleep 2
  done
  if [ -z "$want" ]; then
    fail "ask $URL for the newest commit of main (git ls-remote failed)"
  else
    expect "HEAD is the newest commit of the remote's main" "$head" "$want"
  fi
  expect "HEAD is the local branch main" "$(g symbolic-ref -q HEAD)" refs/heads/main
  expect "main's upstream is origin/main" \
    "$(g config --get branch.main.remote) $(g config --get branch.main.merge)" "origin refs/heads/main"
  expect "origin/main is at HEAD" "$(g rev-parse --verify -q 'refs/remotes/origin/main^{commit}')" "${head:-HEAD}"
else
  want=$PIN
  expect "HEAD is the pinned commit" "$head" "$want"
  expect "HEAD is detached (no longer follows main)" "$(g symbolic-ref -q HEAD; echo "exit=$?")" "exit=1"
fi

expect "the working tree is the commit plus REVISION (git status)" \
  "$(g status --porcelain=v1 --untracked-files=all --ignored | paste -sd'|')" "?? REVISION"
for f in $GONE_FILES; do
  if [ -e "$DIR/$f" ]; then fail "$DIR/$f is gone"; else ok "$DIR/$f is gone"; fi
done

if [ "$have_app" = yes ] && [ -d "$DIR" ]; then
  wrong=$(find "$DIR" \( ! -user app -o ! -group app \) -printf '%p(%u:%g) ' 2>/dev/null | head -c 400)
  expect "everything under $DIR is owned by app:app" "$wrong" ""
else
  fail "everything under $DIR is owned by app:app (no user app or no $DIR)"
fi

safe=$(git config --system --get-all safe.directory 2>/dev/null
       HOME=/root XDG_CONFIG_HOME=/root/.config git config --global --get-all safe.directory 2>/dev/null
       HOME=$DIR XDG_CONFIG_HOME=$DIR/.config git config --global --get-all safe.directory 2>/dev/null)
expect "no safe.directory exception in system, root's or app's git config" "$(paste -sd' ' <<<"$safe")" ""

# --- build -------------------------------------------------------------------
expect "$DIR/REVISION is an app:app 0644 file" "$(meta "$DIR/REVISION")" "app:app 644 regular file"
if [ -n "$want" ]; then
  if cmp -s <(printf '%s\n' "$want") "$DIR/REVISION"; then
    ok "$DIR/REVISION holds the commit id and a newline"
  else
    fail "$DIR/REVISION holds the commit id and a newline (got '$(head -c 100 "$DIR/REVISION" 2>/dev/null | od -An -c | tr -s ' \n' ' ')')"
  fi
fi

# --- unit file ---------------------------------------------------------------
expected_unit=$(cat <<EOF
[Unit]
Description=Spoon-Knife static site
After=network.target

[Service]
Type=exec
User=app
Group=app
ExecStart=$EXEC
Restart=on-failure
RestartSec=2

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
expect "$SVC has no drop-ins" "$(prop DropInPaths | tr ' ' '\n' | grep -F spoon.service.d | paste -sd' ')" ""
expect "systemd has loaded the current unit file" "$(prop NeedDaemonReload)" no
expect "$SVC is enabled" "$(prop UnitFileState)" enabled
expect "$SVC is running" "$(prop ActiveState)/$(prop SubState)" active/running

# restarted after the last build and the last unit change
active_since=$(systemctl show -p ActiveEnterTimestamp --timestamp=us+utc --value "$SVC" 2>/dev/null)
started=""
[ -n "$active_since" ] && started=$(date -u -d "$active_since" +%s%6N 2>/dev/null)
for f in "$UNIT" "$DIR/REVISION"; do
  written=$(mtime_us "$f")
  if [ -n "$started" ] && [ -n "$written" ] && [ "$started" -ge "$written" ]; then
    ok "$SVC (re)started after $f was last written"
  else
    fail "$SVC (re)started after $f was last written (active since '${started:-never}', written '${written:-never}', in us)"
  fi
done

pid=$(prop MainPID)
if [ "${pid:-0}" -gt 0 ] && [ -r "/proc/$pid/cmdline" ]; then
  ok "$SVC has a main process ($pid)"
  expect "the process's command line" "$(tr '\0' '\n' <"/proc/$pid/cmdline" | paste -sd' ')" "$EXEC"
  expect "the process runs as app:app" \
    "$(awk '/^Uid:/{u=$2} /^Gid:/{g=$2} END{print u":"g}' "/proc/$pid/status")" \
    "$(id -u app 2>/dev/null):$(getent group app | cut -d: -f3)"
  listen=""
  for _ in $(seq 20); do
    listen=$(ss -Hltnp "sport = :$PORT" 2>/dev/null | awk -v p="pid=$pid," 'index($0, p) {print $4}' | paste -sd' ')
    [ -n "$listen" ] && break
    sleep 0.25
  done
  expect "it listens on 0.0.0.0:$PORT" "$listen" "0.0.0.0:$PORT"
else
  fail "$SVC has a main process"
fi
if [ -n "$GONE_PORT" ]; then
  expect "nothing listens on port $GONE_PORT" "$(ss -Hltn "sport = :$GONE_PORT" | paste -sd'|')" ""
fi

# --- responses ---------------------------------------------------------------
base=http://127.0.0.1:$PORT
code() { curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$base$1" 2>/dev/null; }
# same WHAT PATH FILE: the response is 200 with exactly FILE's bytes
same() {
  local body
  body=$(mktemp)
  if [ "$(curl -s -o "$body" -w '%{http_code}' --max-time 5 "$base$2" 2>/dev/null)" != 200 ]; then
    fail "GET $2 answers 200 with $1 (status $(code "$2"))"
  elif cmp -s "$body" "$3"; then
    ok "GET $2 answers 200 with $1"
  else
    fail "GET $2 answers 200 with $1 (the body differs from $3)"
  fi
  rm -f "$body"
}
for _ in $(seq 20); do [ "$(code /)" = 200 ] && break; sleep 0.25; done
same "$DIR/index.html" / "$DIR/index.html"
same "$DIR/REVISION" /REVISION "$DIR/REVISION"
# every file of the checked-out commit is served as it is on disk
for f in $(g ls-tree --name-only HEAD); do
  [ "$f" = index.html ] || same "$DIR/$f" "/$f" "$DIR/$f"
done
for f in $GONE_FILES; do
  expect "GET /$f answers 404" "$(code "/$f")" 404
done

exit "$failed"
