#!/bin/bash
# Bring the running stack in line with the checkout.
#
# Every service file pins its image as tag@sha256, so this script cannot
# move a service to a newer release; it deploys exactly what git names.
# An update is a merged pull request followed by `git pull` here, done
# by hand, after which this script pulls the pinned images and recreates
# the containers whose image or configuration changed. Containers that
# match the checkout are left running.
#
# A failed pull stops the script before anything is recreated, so a
# registry or DNS outage leaves the old stack running rather than half of
# a new one.
set -euo pipefail

cd "$(dirname "$0")/.."

# Compose reads COMPOSE_PROFILES from .env. Without it every service is
# filtered out and `up -d` silently does nothing.
if ! grep -q '^COMPOSE_PROFILES=' .env 2>/dev/null && [ -z "${COMPOSE_PROFILES:-}" ]; then
    echo "COMPOSE_PROFILES is not set in .env (serv or replica); refusing to run" >&2
    exit 1
fi

# Fetch every pinned image before touching a container.
docker compose pull

# Recreate only what differs from the checkout.
docker compose up -d

# Delete images no tag refers to any more. Images that are still tagged,
# such as one a service used before its pin moved, are kept.
docker image prune -f

# Show what is running now; a recreated container reports "starting"
# until its first healthcheck passes.
docker compose ps --format 'table {{.Service}}\t{{.Image}}\t{{.Status}}'
