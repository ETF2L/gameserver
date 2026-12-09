# syntax=docker/dockerfile:1.7
# Copyright 2026 ETF2L Contributors, davenonymous
#
# One container of servers.yml; scripts/build.sh passes the arguments and the
# build contexts. Targets:
#   addons   SourceMod and Metamod:Source of versions.json, the SourceMod
#            plugins the container does not enable moved to plugins/disabled/,
#            and the container's packages installed by smpkg from its lock,
#            in /out/tf/addons/; the healthcheck's plugin list of those
#            addons in /out/healthcheck-plugins.txt
#   archive  that addons/ folder alone, for addons-<container>.tar.gz
#   server   the TF2 image of versions.json (tf2/Dockerfile) with that
#            addons/ folder, the plugin list and an empty tf/custom/etf2l/
#            folder (the default target)
# Build contexts:
#   config   the container's smpkg configuration (packages.yml,
#            packages.lock.json, sources.d/etf2l.yml)
#   smpkg    a folder with the smpkg program

ARG TF2_IMAGE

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

COPY scripts/healthcheck-plugins.sh /usr/local/bin/
RUN healthcheck-plugins.sh /out/tf > /out/healthcheck-plugins.txt

# ------------------------------------------------------------------ archive
FROM scratch AS archive

COPY --from=addons /out/tf/addons/ /addons/

# ------------------------------------------------------------------- server
FROM ${TF2_IMAGE} AS server

ARG TF_DIR=/home/tf2/server/tf
COPY --from=addons --chown=tf2 /out/tf/addons/ ${TF_DIR}/addons/
COPY --from=addons --chown=tf2 /out/healthcheck-plugins.txt /home/tf2/server/

# The server searches only the tf/custom/ folders that exist when it starts:
# with tf/custom/etf2l/ there from the start, config files put into it later
# are found without a restart.
RUN mkdir -p ${TF_DIR}/custom/etf2l
