#!/usr/bin/env bash
# Copyright 2026 ETF2L Contributors, davenonymous
#
# Starts an image of one container of servers.yml and waits until its
# healthcheck (tf2/healthcheck.pl) reports it healthy: the server answers
# RCON, every plugin of the image's plugin list
# (/home/tf2/server/healthcheck-plugins.txt, written by the Dockerfile from the
# installed addons) runs, and SourceMod and Metamod:Source list no failed
# plugin or extension. An image without a plugin list fails, since its
# healthcheck would check no plugin.
#
# usage: scripts/check-server.sh CONTAINER IMAGE [--timeout SECONDS]
#   --timeout  how long the server may take to become healthy (default 300)
# The server's output is written to build/check-CONTAINER.log. Needs docker.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/scripts/lib.sh"

usage="usage: scripts/check-server.sh CONTAINER IMAGE [--timeout SECONDS]"
[ $# -ge 2 ] || die "$usage"
container=$1 image=$2
shift 2
timeout=300
while [ $# -gt 0 ]; do
	case $1 in
		--timeout) timeout=$2; shift 2 ;;
		*) die "$usage" ;;
	esac
done
[[ $timeout =~ ^[1-9][0-9]*$ ]] || die "--timeout takes a number of seconds"

name="check-$container-$$"
log="$ROOT/build/check-$container.log"
cleanup() {
	docker logs "$name" > "$log" 2>&1 || true
	docker rm -f "$name" > /dev/null 2>&1 || true
}
mkdir -p "$ROOT/build"
trap cleanup EXIT
password=$(head -c 18 /dev/urandom | base64 | tr -d '+/=')
# Failed checks count only after the timeout; the first passed one makes the
# container healthy.
docker run -d --name "$name" -e RCON_PASSWORD="$password" \
	--health-interval 5s --health-start-period "${timeout}s" "$image" > /dev/null

plugins=$(docker exec "$name" sh -c 'cat "$SERVER_DIR/healthcheck-plugins.txt" 2> /dev/null' || true)
grep -q '^sourcemod:' <<< "$plugins" || die "$image has no plugin list with SourceMod plugins, so its healthcheck checks no plugin"
echo "The healthcheck checks these plugins:" >&2
echo "$plugins" >&2

last_check() {
	docker inspect -f '{{with .State.Health}}{{range .Log}}{{.Output}}{{end}}{{end}}' "$name" | tail -n 20
}

echo "Waiting up to ${timeout}s for $image to become healthy" >&2
deadline=$((SECONDS + timeout))
while true; do
	[ "$(docker inspect -f '{{.State.Running}}' "$name")" = true ] \
		|| die "the server stopped before it became healthy; its output is in build/check-$container.log"
	health=$(docker inspect -f '{{.State.Health.Status}}' "$name")
	[ "$health" != healthy ] || break
	if [ "$health" = unhealthy ] || [ $SECONDS -ge $deadline ]; then
		last_check >&2
		die "$image did not become healthy within ${timeout}s; its output is in build/check-$container.log"
	fi
	sleep 5
done
last_check >&2
echo "$image is healthy and runs every plugin of its plugin list" >&2
