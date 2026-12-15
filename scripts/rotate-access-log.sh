#!/usr/bin/env bash
# Keeps Traefik's access log for three weeks, and no longer. Installed by
# install-cron.sh to run each night just after midnight.
#
# Traefik appends one line per request to logs/access.log (see traefik.yml).
# Each run:
#   1. deletes the days that have reached three weeks. This comes first, so
#      that nothing failing further down can keep a log past its time;
#   2. moves the day just ended aside as logs/access-YYYY-MM-DD.log and has
#      Traefik open a new access.log (USR1, Traefik's signal for this);
#   3. compresses the earlier days. The day just moved is left as it is until
#      the next run, in case Traefik wrote to it while reopening.
#
# A file is dated by the day its requests came in, and goes on the night it is
# 21 days old: twenty whole days are kept besides the one being written, so no
# line is kept longer than three weeks. A night the job misses leaves two days
# in the next file, which then goes a day late.
#
# Applications quote this period on their privacy pages. Change them with it.
#
# Usage: bash scripts/rotate-access-log.sh
set -Eeuo pipefail
shopt -s nullglob

keep_days=21

repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"
compose=(docker compose --env-file /dev/null -f docker-compose.yml)

[[ -d logs ]] || exit 0
cd logs

# 1. Delete. The date is read from the name: access-2026-12-14.log,
#    access-2026-12-14.2.log and the same with .gz all belong to 14 December.
cutoff="$(date -d "$keep_days days ago" +%F)"
for f in access-*.log access-*.log.gz; do
  day="${f#access-}"
  day="${day%%.*}"
  [[ "$day" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || continue
  if [[ ! "$day" > "$cutoff" ]]; then
    rm -f -- "$f"
    echo "Deleted $f"
  fi
done

# 2. Move the current file aside. An hour back from just after midnight is the
#    day that ended; a second run the same day gets its own file, .2, .3 and so
#    on, rather than replacing the first.
moved=''
if [[ -s access.log ]]; then
  day="$(date -d '1 hour ago' +%F)"
  moved="access-$day.log"
  n=1
  while [[ -e "$moved" || -e "$moved.gz" ]]; do
    n=$((n + 1))
    moved="access-$day.$n.log"
  done
  mv -- access.log "$moved"
  # Until this signal Traefik goes on writing to the moved file; then it opens
  # a new access.log.
  (cd "$repo_dir" && "${compose[@]}" kill --signal USR1 traefik)
  echo "Moved the access log to $moved"
fi

# 3. Compress the earlier days. The copy keeps the original's time, and the
#    original goes only once its copy is complete.
for f in access-*.log; do
  [[ "$f" == "$moved" ]] && continue
  if gzip -c -- "$f" >"$f.gz.part"; then
    touch -r "$f" -- "$f.gz.part"
    mv -- "$f.gz.part" "$f.gz"
    rm -f -- "$f"
  else
    rm -f -- "$f.gz.part"
    echo "Could not compress $f; it stays as it is until it is deleted" >&2
  fi
done
