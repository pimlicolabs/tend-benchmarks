#!/usr/bin/env bash
# Checks the end state of the many-files case (see spec.md). Usage: verify.sh v1|v2
# Runs on the target as root. Prints "ok: <check>" or "FAIL: <check>" per
# check and exits non-zero when any check fails. Changes nothing.
set -u
shopt -s nullglob dotglob

version=${1:-}
case "$version" in
  v1) last=100 ;;
  v2) last=80 ;;
  *) echo "usage: verify.sh v1|v2" >&2; exit 2 ;;
esac

dir=/etc/bench/sites
failed=0
ok() { echo "ok: $1"; }
fail() { echo "FAIL: $1"; failed=1; }
# expect <check> <expected> <actual>
expect() { if [ "$3" = "$2" ]; then ok "$1"; else fail "$1 (got: ${3:-nothing})"; fi; }
# none <check> <list>: passes when the list is empty, else names its entries
none() { if [ -z "$2" ]; then ok "$1"; else fail "$1 ($2)"; fi; }
# type, owner:group and mode of a path, without following a symlink; stat
# calls an empty regular file "regular empty file"
meta() {
  local m
  m=$(stat -c '%F %U:%G %a' "$1" 2>/dev/null) || return
  printf '%s' "${m/#regular empty file/regular file}"
}

# render <version> <n>: the exact content of site n's file
render() {
  local name port
  printf -v name 'site-%03d' "$2"
  port=$((9000 + $2))
  printf '# Managed by configuration management. Local changes will be overwritten.\n'
  printf '[site]\n'
  printf 'name = %s\n' "$name"
  if [ "$1" = v1 ]; then
    printf 'port = %s\n' "$port"
    printf 'root = /srv/sites/%s\n' "$name"
  else
    printf 'listen = 127.0.0.1:%s\n' "$port"
    printf 'root = /srv/sites/%s\n' "$name"
    printf 'access_log = /var/log/sites/%s.log\n' "$name"
  fi
}

expect "/etc/bench is a directory root:root 0755" "directory root:root 755" "$(meta /etc/bench)"
expect "$dir is a directory root:root 0755" "directory root:root 755" "$(meta "$dir")"

# sites <n>...: site numbers as file names, consecutive runs collapsed
sites() {
  local out="" from="" to="" n
  for n in "$@" ""; do
    if [ -n "$to" ] && [ "$n" = $((to + 1)) ]; then to=$n; continue; fi
    if [ -n "$from" ]; then
      if [ "$from" = "$to" ]; then printf -v out '%s, site-%03d.conf' "$out" "$from"
      else printf -v out '%s, site-%03d.conf .. site-%03d.conf' "$out" "$from" "$to"; fi
    fi
    from=$n to=$n
  done
  printf '%s' "${out#, }"
}

printf -v want 'site-%03d.conf .. site-%03d.conf' 1 "$last"
missing=() badmeta="" differs=() sample=""
for n in $(seq 1 "$last"); do
  printf -v f '%s/site-%03d.conf' "$dir" "$n"
  name=${f##*/}
  if [ ! -e "$f" ] && [ ! -L "$f" ]; then
    missing+=("$n")
    continue
  fi
  m=$(meta "$f")
  [ "$m" = "regular file root:root 644" ] || badmeta+=", $name: $m"
  if ! [ -f "$f" ] || ! cmp -s "$f" <(render "$version" "$n"); then
    differs+=("$n")
    [ -n "$sample" ] || sample="; $name holds: $(head -c 160 "$f" 2>/dev/null | tr '\n' '|')"
  fi
done

none "$want all present" "${missing[*]:+missing: $(sites "${missing[@]}")}"
none "the site files present are regular files root:root 0644" "${badmeta:+wrong: ${badmeta#, }}"
none "the site files present have the $version content" "${differs[*]:+differs: $(sites "${differs[@]}")$sample}"

# What else is in the directory: in v2, sites 081-100 must be gone; nothing
# but the expected files may be there in either version.
removed=() unexpected=""
for e in "$dir"/*; do
  name=${e##*/}
  if [[ $name =~ ^site-([0-9]{3})\.conf$ ]] && n=$((10#${BASH_REMATCH[1]})) && [ "$n" -ge 1 ]; then
    if [ "$n" -le "$last" ]; then continue; fi
    if [ "$version" = v2 ] && [ "$n" -le 100 ]; then removed+=("$n"); continue; fi
  fi
  unexpected+=", $name"
done
if [ "$version" = v2 ]; then
  none "site-081.conf .. site-100.conf removed" "${removed[*]:+still there: $(sites "${removed[@]}")}"
fi
none "$dir holds nothing else" "${unexpected:+unexpected: ${unexpected#, }}"

exit "$failed"
