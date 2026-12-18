#!/bin/sh
set -eu
cd "$(dirname "$0")"
export BUNDLE_GEMFILE="$PWD/../Gemfile"
for tool in initdb pg_ctl createdb bundle; do
  command -v "$tool" >/dev/null || { echo "Missing $tool on PATH" >&2; exit 1; }
done

# A short, private socket path avoids the Unix socket length limit on macOS.
lab=$(mktemp -d /tmp/railsrevelry-lock.XXXXXX)
cleanup() {
  if [ -f "$lab/db/postmaster.pid" ]; then
    pg_ctl -D "$lab/db" -m fast -w stop || return 1
  fi
  rm -rf "$lab"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
unset PGSERVICE PGHOSTADDR
export PGHOST="$lab" PGPORT=55431 PGDATABASE=railsrevelry_lock_demo
PGUSER=$(id -un)
export PGUSER
initdb -D "$lab/db" -U "$PGUSER" -A trust --no-locale -E UTF8 >/dev/null
pg_ctl -D "$lab/db" -l "$lab/server.log" \
  -o "-c listen_addresses= -c unix_socket_permissions=0700 -k $lab -p $PGPORT" -w start
createdb "$PGDATABASE"
bundle exec ruby lock-wait.rb
