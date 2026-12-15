#!/usr/bin/env bash
set -Eeuo pipefail

repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_dir"

if [[ ! -f .env ]]; then
  cp .env.example .env
fi

if ! docker network inspect traefik-public >/dev/null 2>&1; then
  docker network create traefik-public
fi

# Mounted by docker-compose.yml for the server's access log. Locally the log goes
# to the container's output (traefik.local.yml), but without the folder Compose
# would make it as root.
mkdir -p logs

docker compose config --quiet
docker compose up -d --remove-orphans --wait --wait-timeout 60
docker compose ps
