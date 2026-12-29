#!/usr/bin/env bash
# Reclaims disk from Docker leftovers that every application's deploys pile up.
# Installed by install-cron.sh to run every night.
#
# Deliberately never touches volumes, which hold databases, or stopped
# containers, which may be stopped on purpose.
set -Eeuo pipefail

# Never in the middle of a deploy, which holds this lock.
exec 9>/tmp/hobby-deploy.lock
flock -w 1800 9

# All but the 2 GB of build cache used most recently, so active projects still
# build quickly. A limit on size rather than age, because Renovate can update
# every project on one day, and that much new cache fills the disk.
docker builder prune -af --keep-storage 2GB

# Untagged images left behind when a deploy re-tags a name to a new build.
docker image prune -f
