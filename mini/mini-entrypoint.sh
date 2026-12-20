#!/bin/bash
# Copyright 2026 ETF2L Contributors, davenonymous
#
# Entrypoint of the mini image: downloads the maps named in EXTRA_MAPS (map
# names without .bsp, separated by spaces or commas) from ${DOWNLOAD_URL}/maps
# into tf/maps, then runs the base image's entrypoint.sh with the same
# arguments. Maps already in tf/maps are not downloaded again. A map that cannot
# be downloaded stops the container before the server starts.

set -euo pipefail

MAPS_DIR="${SERVER_DIR}/tf/maps"
MAPS_URL="${DOWNLOAD_URL%/}/maps"

fail() {
  echo "[EXTRA_MAPS] ERROR: $*" >&2
  exit 1
}

download_map() {
  local map=$1 target="${MAPS_DIR}/$1.bsp"
  [[ "${map}" =~ ^[A-Za-z0-9_.-]+$ ]] || fail "invalid map name '${map}'"
  if [ -e "${target}" ]; then
    echo "[EXTRA_MAPS] ${map}: already present"
    return
  fi
  echo "[EXTRA_MAPS] ${map}: downloading ${MAPS_URL}/${map}.bsp"
  wget -q -O "${target}.part" "${MAPS_URL}/${map}.bsp" || {
    rm -f "${target}.part"
    fail "could not download ${map} from ${MAPS_URL}/${map}.bsp"
  }
  mv "${target}.part" "${target}"
}

EXTRA_MAPS=${EXTRA_MAPS:-}
for map in ${EXTRA_MAPS//,/ }; do
  download_map "${map}"
done

exec ./entrypoint.sh "$@"
