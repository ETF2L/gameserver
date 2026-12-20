#!/bin/bash
# Copyright 2026 ETF2L Contributors, davenonymous
#
# Smoke test of a built mini image (mini/Dockerfile):
#   1. its configuration (env, user, working directory, command, ports,
#      healthcheck) equals that of the base image, which the final FROM scratch
#      stage sets again by hand; only the entrypoint differs,
#   2. a map in EXTRA_MAPS that cannot be downloaded stops the container,
#   3. the server boots with a map in EXTRA_MAPS and its healthcheck passes,
#   4. every map in tf/maps, the downloaded one included, loads and is still
#      running a few seconds later.
# On a failure the test prints the end of the failing container's log.
#
#   mini/smoke.sh [IMAGE] [BASE_IMAGE]
#
# BASE_IMAGE defaults to the image's label org.opencontainers.image.base.name,
# the base image it was built on.
# The server runs on the host network on the ports PORT_BASE (game and RCON),
# PORT_BASE+1, +3 and +5 (SourceTV). PORT_BASE defaults to 27215, so it does not
# collide with a test server on the default ports; CI sets it to 27015.

set -euo pipefail

IMAGE=${1:-etf2l-local/mini}
BASE_IMAGE=${2:-$(docker image inspect "${IMAGE}" --format '{{index .Config.Labels "org.opencontainers.image.base.name"}}')}
PORT=${PORT_BASE:-27215}
RCON_PASSWORD=smoketest
CONTAINER=etf2l-mini-smoke
BOOT_TIMEOUT=600
MAP_TIMEOUT=120
SETTLE_SECONDS=10
EXTRA_MAP=arena_byre
LOG_LINES=100

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

config_of() {
  docker image inspect "$1" --format '{{json .Config}}' \
    | jq -S '{Env, User, WorkingDir, Cmd, ExposedPorts, Healthcheck, Shell}'
}

rcon() {
  docker exec "${CONTAINER}" ./rcon -H 127.0.0.1 -p "${PORT}" -P "${RCON_PASSWORD}" "$@"
}

current_map() {
  rcon status 2>/dev/null | sed -n 's/^map *: \([A-Za-z0-9_]*\).*/\1/p'
}

wait_for_map() {
  local map=$1 deadline=$((SECONDS + MAP_TIMEOUT))
  until [ "$(current_map)" = "${map}" ]; do
    [ "${SECONDS}" -lt "${deadline}" ] || fail "${map} did not load within ${MAP_TIMEOUT}s"
    sleep 2
  done
}

cleanup() {
  docker rm -f "${CONTAINER}" >/dev/null 2>&1 || true
}

print_log_tail() {
  echo "-- last ${LOG_LINES} lines of the log of $1" >&2
  docker logs --tail "${LOG_LINES}" "$1" >&2 2>&1 || true
}

cleanup_after_test() {
  local status=$?
  [ "${status}" -eq 0 ] || print_log_tail "${CONTAINER}"
  cleanup
}

echo "== configuration of ${IMAGE} against ${BASE_IMAGE}"
diff <(config_of "${BASE_IMAGE}") <(config_of "${IMAGE}") || fail "configuration differs from the base image"

echo "== EXTRA_MAPS with a missing map"
docker run -d --name "${CONTAINER}-missing" -e EXTRA_MAPS=no_such_map_etf2l_mini "${IMAGE}" >/dev/null
exit_code=$(timeout 120 docker wait "${CONTAINER}-missing" || echo running)
if [ "${exit_code}" = running ] || [ "${exit_code}" = 0 ]; then
  print_log_tail "${CONTAINER}-missing"
  docker rm -f "${CONTAINER}-missing" >/dev/null
  fail "the container did not stop although EXTRA_MAPS named a missing map (${exit_code})"
fi
docker rm -f "${CONTAINER}-missing" >/dev/null

echo "== boot"
trap cleanup_after_test EXIT
cleanup
docker run -d --name "${CONTAINER}" --network host \
  -e PORT="${PORT}" -e CLIENT_PORT=$((PORT + 1)) -e STEAM_PORT=$((PORT + 3)) -e STV_PORT=$((PORT + 5)) \
  -e RCON_PASSWORD="${RCON_PASSWORD}" -e EXTRA_MAPS="${EXTRA_MAP}" \
  "${IMAGE}" +sv_pure 1 +map cp_badlands +maxplayers 24 >/dev/null
deadline=$((SECONDS + BOOT_TIMEOUT))
until [ "$(docker inspect "${CONTAINER}" --format '{{.State.Health.Status}}')" = healthy ]; do
  [ "$(docker inspect "${CONTAINER}" --format '{{.State.Running}}')" = true ] || fail "server exited during boot"
  [ "${SECONDS}" -lt "${deadline}" ] || fail "server not healthy within ${BOOT_TIMEOUT}s"
  sleep 5
done
wait_for_map cp_badlands

echo "== maps"
for map in $(docker exec "${CONTAINER}" ls tf/maps | sed -n 's/\.bsp$//p'); do
  rcon changelevel "${map}" >/dev/null
  wait_for_map "${map}"
  sleep "${SETTLE_SECONDS}"
  [ "$(current_map)" = "${map}" ] || fail "${map} did not stay up for ${SETTLE_SECONDS}s"
  echo "${map}: loaded"
done

echo "== passed"
