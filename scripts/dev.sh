#!/usr/bin/env sh
# Build and run the stack. Images are built one at a time, which is gentler on slow connections,
# and every Node image shares one BuildKit pnpm cache (id=pnpm), so a package downloaded once is
# reused by every later build.
#
# Usage: scripts/dev.sh [build|up|down|restart|logs|ps] [service...]
set -eu

cd "$(dirname "$0")/.."

export DOCKER_BUILDKIT=1
export COMPOSE_DOCKER_CLI_BUILD=1
export COMPOSE_BAKE = false # build one service at a time instead of all in parallel

SERVICES="migrate gate worker api dashboard"
BASE_IMAGES="node:22-alpine golang:1.24-alpine alpine:3.21"

cmd="${1:-up}"
[ $# -gt 0 ] && shift
targets="${*:-$SERVICES}"

pull_bases() {
    for image in $BASE_IMAGES; do
        docker image inspect "$image" >/dev/null 2>&1 || docker pull "$image"
    done
}

build() {
    pull_bases
    for service in $targets; do
        echo "==> building $service"
        docker compose build "$service"
    done
}

case "$cmd" in
    build)   build ;;
    up)      build; docker compose up -d ;;
    down)    docker compose down ;;
    restart) docker compose restart "$@" ;;
    logs)    docker compose logs -f --tail=100 "$@" ;;
    ps)      docker compose ps ;;
    *)       echo "usage: $0 [build|up|down|restart|logs|ps] [service...]" >&2; exit 2 ;;
esac