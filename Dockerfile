# syntax=docker/dockerfile:1.7
# Copyright 2026 ETF2L Contributors, davenonymous
#
# One container of servers.yml; scripts/build.sh passes the arguments and the
# build contexts. Targets:
#   addons   SourceMod and Metamod:Source of versions.json, the SourceMod
#            plugins the container does not enable moved to plugins/disabled/,
#            and the container's packages installed by smpkg from its lock,
#            in /out/tf/addons/
#   archive  that addons/ folder alone, for addons-<container>.tar.gz
#   server   the melkortf TF2 server of versions.json, updated to the TF2
#            version of versions.json, without its tickrate plugin, with its
#            SourceMod and Metamod replaced by that addons/ folder and with an
#            empty tf/custom/etf2l/ folder (the default target)
# Build contexts:
#   config   the container's smpkg configuration (packages.yml,
#            packages.lock.json, sources.d/etf2l.yml)
#   smpkg    a folder with the smpkg program

ARG BASE_IMAGE

# ------------------------------------------------------------------- addons
FROM ubuntu:22.04 AS addons

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates \
 && rm -rf /var/lib/apt/lists/*

ARG SOURCEMOD_URL
ARG SOURCEMOD_SHA256
ARG METAMOD_URL
ARG METAMOD_SHA256
ADD --checksum=sha256:${SOURCEMOD_SHA256} ${SOURCEMOD_URL} /tmp/sourcemod.tar.gz
ADD --checksum=sha256:${METAMOD_SHA256} ${METAMOD_URL} /tmp/metamod.tar.gz
RUN mkdir -p /out/tf \
 && tar -xzf /tmp/metamod.tar.gz -C /out/tf addons \
 && tar -xzf /tmp/sourcemod.tar.gz -C /out/tf addons

# The plugins of the SourceMod release, enabled or disabled as servers.yml says
# (file names without .smx, separated by spaces). A name the release does not
# have is an error.
ARG SOURCEMOD_PLUGINS
COPY scripts/sourcemod-plugins.sh /usr/local/bin/
RUN sourcemod-plugins.sh /out/tf/addons/sourcemod/plugins ${SOURCEMOD_PLUGINS}

COPY --from=smpkg smpkg /usr/local/bin/smpkg
COPY --from=config / /out/tf/addons/sourcemod/configs/smpkg/
# smpkg's download cache is of no use in the archive or the image.
RUN smpkg --game /out/tf init \
 && smpkg --game /out/tf install \
 && rm -rf /out/tf/addons/sourcemod/data/smpkg/cache

# ------------------------------------------------------------------ archive
FROM scratch AS archive

COPY --from=addons /out/tf/addons/ /addons/

# ------------------------------------------------------------------- server
FROM ${BASE_IMAGE} AS server

# TF2 at the version of versions.json: when the base image is older, because
# melkortf has not rebuilt it after a TF2 update yet, it is updated with the
# base image's own steamcmd script. The update brings back every map the base
# image deleted (about 11 GB); only the maps it kept stay.
ARG TF2_VERSION
RUN <<'EOF'
set -eu
# sort and comm must agree on the order of the map list.
export LC_ALL=C
patch_version() { sed -n 's/^PatchVersion=//p' "$SERVER_DIR/tf/steam.inf" | tr -d '\r'; }
map_files() { (cd "$SERVER_DIR/tf/maps" && find . -type f | sort); }
[ -n "$TF2_VERSION" ] || { echo "TF2_VERSION is not set" >&2; exit 1; }
[ "$(patch_version)" != "$TF2_VERSION" ] || exit 0
kept_maps=$(mktemp)
map_files > "$kept_maps"
"$HOME/install_tf2.sh"
map_files | comm -23 - "$kept_maps" | (cd "$SERVER_DIR/tf/maps" && xargs -r -d '\n' rm --)
rm "$kept_maps"
[ "$(patch_version)" = "$TF2_VERSION" ] \
  || { echo "TF2 is at version $(patch_version) after the update, not $TF2_VERSION" >&2; exit 1; }
EOF

ARG TF_DIR=/home/tf2/server/tf
RUN rm -rf ${TF_DIR}/addons/sourcemod ${TF_DIR}/addons/metamod ${TF_DIR}/addons/metamod.vdf \
      ${TF_DIR}/addons/metamod_x64.vdf ${TF_DIR}/addons/tickrate_x86-32.so ${TF_DIR}/addons/tickrate_x86-32.vdf
COPY --from=addons --chown=tf2 /out/tf/addons/ ${TF_DIR}/addons/

# The server searches only the tf/custom/ folders that exist when it starts:
# with tf/custom/etf2l/ there from the start, config files put into it later
# are found without a restart.
RUN mkdir -p ${TF_DIR}/custom/etf2l
