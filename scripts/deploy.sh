#!/usr/bin/env bash
set -Eeuo pipefail

repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"

if ! git diff --quiet || ! git diff --cached --quiet; then
  echo "Refusing to deploy over tracked changes in $repo_dir" >&2
  exit 1
fi

pulled_from="$(git rev-parse HEAD)"
git pull --ff-only

# What we just pulled has to survive a Windows checkout. A CR in a shell script
# fails as `bad interpreter: ...^M` or `set: pipefail: invalid option name`,
# neither of which names line endings; a lost mode bit fails as `Permission
# denied`. Check here, where the previous release is still serving and nothing
# has been rebuilt yet. `|| true` because grep and awk exit non-zero on no
# match, which is the healthy case.
crlf="$(git ls-files --eol -- '*.sh' | grep -E 'w/(crlf|mixed)' || true)"
if [[ -n "$crlf" ]]; then
  echo "CRLF line endings in tracked scripts:" >&2
  echo "$crlf" >&2
  echo "Commit a .gitattributes, then: git add --renormalize . && git commit" >&2
  exit 1
fi

not_exec="$(git ls-files -s -- '*.sh' | awk '$1 != "100755" {print $4}' || true)"
if [[ -n "$not_exec" ]]; then
  echo "Tracked scripts are not executable:" >&2
  echo "$not_exec" >&2
  echo "Fix with: git update-index --chmod=+x <file>" >&2
  exit 1
fi

# Bash keeps running the copy of this script it started with, not the one just
# pulled, so a change to deploy.sh would otherwise take effect one deploy late.
# Start over on the new copy once the checks above have passed it; its own
# pull then finds nothing new.
if ! git diff --quiet "$pulled_from" HEAD -- scripts/deploy.sh; then
  echo "scripts/deploy.sh changed; restarting on the new copy."
  exec bash "$repo_dir/scripts/deploy.sh" "$@"
fi

if ! docker network inspect traefik-public >/dev/null 2>&1; then
  docker network create traefik-public
fi

# Application deploy scripts swap releases with the docker-rollout plugin. Like
# the network above it belongs to the host rather than to any one app, and this
# proxy is deployed first on every server. A no-op once the pinned version is in.
bash scripts/install-docker-rollout.sh

# Nightly access-log rotation, weekly Docker cleanup and stale-certificate
# pruning. Also host-wide, and rewritten in place on every deploy.
bash scripts/install-cron.sh

# The access log's folder, mounted into Traefik. Made here, before Compose would
# make it as root, so that it belongs to this user and the nightly
# rotate-access-log.sh can move and delete the files Traefik writes in it.
mkdir -p logs
if [[ ! -w logs ]]; then
  echo "$repo_dir/logs is not writable by $(id -un), so its access logs could not be rotated or deleted." >&2
  echo "Fix with: sudo chown $(id -un): $repo_dir/logs" >&2
  exit 1
fi

# Ignore any accidentally copied local .env file: production always uses the
# base Compose file and its public 80/443 defaults.
compose=(docker compose --env-file /dev/null -f docker-compose.yml)
"${compose[@]}" config --quiet
"${compose[@]}" up -d --remove-orphans --wait --wait-timeout 60

# Traefik reads traefik.yml only at startup, and `up` does not notice that a
# mounted file changed. Replace the container when the file is newer than it;
# every site is unreachable for a few seconds. Comparing times rather than
# commits means a deploy that failed before this point is made good by the next.
started="$(docker inspect --format '{{.State.StartedAt}}' "$("${compose[@]}" ps --quiet traefik)")"
if (( $(stat -c %Y traefik.yml) >= $(date -d "$started" +%s) )); then
  echo "traefik.yml changed since Traefik started; replacing its container."
  "${compose[@]}" up -d --force-recreate --wait --wait-timeout 60 traefik
fi
"${compose[@]}" ps
