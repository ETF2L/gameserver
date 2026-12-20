# syntax=docker/dockerfile:1
# Copyright 2026 ETF2L Contributors, davenonymous
#
# The mini image ghcr.io/etf2l/gameserver:mini, a TF2 server for tests:
# ghcr.io/etf2l/tf2 with Metamod:Source, SourceMod and wget added and without
# the files a dedicated server does not read (model render data, shaders, the
# navigation meshes of maps it does not have), with koth_product_final and
# pl_bloodwater added, in a single fresh layer.
#
#   base    the TF2 image (tf2/Dockerfile) as published
#   maps    the maps added to the base image's cp_badlands
#   addons  the base image with wget, Metamod:Source and SourceMod installed
#   strip   copies the addons stage's file system and the maps to /rootfs,
#           unpacks its tf2_misc and hl2_misc VPK archives into loose files
#           without those files (strip-vpks.py), deletes the archives and
#           adds mini-entrypoint.sh and rcon
#   final   FROM scratch with /rootfs as its only layer and the base image's
#           configuration set again, which FROM scratch does not inherit
#
# The build context is mini/. mini/build.sh builds it with the TF2
# image, SourceMod and Metamod:Source of versions.json and passes INPUTS, the
# hash of what the image is built from; the label
# org.etf2l.gameserver.mini.inputs records it, so that the Test image workflow
# can tell whether the published image is current. The label
# org.opencontainers.image.base.name names the TF2 image, for smoke.sh.

ARG BASE_IMAGE
ARG SOURCEMOD_URL
ARG SOURCEMOD_SHA256
ARG METAMOD_URL
ARG METAMOD_SHA256

FROM ${BASE_IMAGE} AS base

# -------------------------------------------------------------------- maps
# Maps added to the base image's cp_badlands. The checksums are those of the
# maps of the current TF2 release: after a game update that changes one of
# them, its ADD fails until the checksum is updated.
FROM scratch AS maps

ARG MAPS_URL=https://fastdl.serveme.tf/maps
ADD --checksum=sha256:f36ce3d43377cc786821c43e44ccc88ee9549b7cb30d6e793d316134c6b59b03 ${MAPS_URL}/koth_product_final.bsp /maps/koth_product_final.bsp
ADD --checksum=sha256:1fe75bd9557ea29fc460cc4a750c2f3e96177d5cb6a133393f885cbe40586b27 ${MAPS_URL}/pl_bloodwater.bsp /maps/pl_bloodwater.bsp

# ------------------------------------------------------------------ addons
# wget downloads the maps of EXTRA_MAPS and of tfmini's map command. SourceMod
# keeps the plugins of its release as they come.
FROM base AS addons

ARG SOURCEMOD_URL
ARG SOURCEMOD_SHA256
ARG METAMOD_URL
ARG METAMOD_SHA256
USER root
ADD --checksum=sha256:${METAMOD_SHA256} ${METAMOD_URL} /tmp/metamod.tar.gz
ADD --checksum=sha256:${SOURCEMOD_SHA256} ${SOURCEMOD_URL} /tmp/sourcemod.tar.gz
RUN apt-get update \
 && apt-get install -y --no-install-recommends wget \
 && rm -rf /var/lib/apt/lists/* \
 && tar -xzf /tmp/metamod.tar.gz -C "${SERVER_DIR}/tf" --no-same-owner addons \
 && tar -xzf /tmp/sourcemod.tar.gz -C "${SERVER_DIR}/tf" --no-same-owner addons cfg \
 && chown -R tf2:tf2 "${SERVER_DIR}/tf/addons" "${SERVER_DIR}/tf/cfg" \
 && rm /tmp/metamod.tar.gz /tmp/sourcemod.tar.gz

# ------------------------------------------------------------------- strip
FROM python:3-slim AS strip

ARG SERVER_DIR=/rootfs/home/tf2/server

COPY --from=addons / /rootfs/
COPY --from=maps --chown=1000:1000 --chmod=644 /maps/ ${SERVER_DIR}/tf/maps/
COPY strip-vpks.py /usr/local/bin/strip-vpks.py
COPY --chmod=755 mini-entrypoint.sh rcon /rootfs/home/tf2/server/
# Keeps the navigation meshes of the maps in tf/maps.
RUN set -e; \
    keep=""; for bsp in "${SERVER_DIR}"/tf/maps/*.bsp; do keep="${keep} --keep-nav $(basename "${bsp}" .bsp)"; done; \
    python3 /usr/local/bin/strip-vpks.py ${keep} \
      "${SERVER_DIR}/tf/tf2_misc_dir.vpk" "${SERVER_DIR}/hl2/hl2_misc_dir.vpk"

# ------------------------------------------------------------------- final
FROM scratch AS final

ARG BASE_IMAGE
ARG INPUTS
LABEL org.opencontainers.image.source=https://github.com/ETF2L/gameserver \
      org.opencontainers.image.description="Dedicated TF2 server for tests: etf2l/tf2 with SourceMod, without client-only files, with koth_product_final and pl_bloodwater added" \
      org.opencontainers.image.base.name=${BASE_IMAGE} \
      org.etf2l.gameserver.mini.inputs=${INPUTS}

COPY --from=strip /rootfs/ /

# The configuration of the base image (ghcr.io/etf2l/tf2), except for the
# entrypoint: mini-entrypoint.sh downloads the maps of EXTRA_MAPS, then runs
# the base image's entrypoint.sh.
ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    USER=tf2 \
    HOME=/home/tf2 \
    SERVER_DIR=/home/tf2/server \
    PERL5LIB=/opt/perl5/lib/perl5 \
    SRCDS_EXEC=srcds_run \
    APP_ID=232250 \
    IP=0.0.0.0 \
    PORT=27015 \
    CLIENT_PORT=27016 \
    STEAM_PORT=27018 \
    STV_PORT=27020 \
    SERVER_TOKEN= \
    ENABLE_FAKE_IP=0 \
    RCON_PASSWORD=123456 \
    SERVER_HOSTNAME="A Team Fortress 2 server" \
    SERVER_PASSWORD= \
    STV_NAME="Source TV" \
    STV_TITLE="A Team Fortress 2 server Source TV" \
    STV_PASSWORD= \
    DOWNLOAD_URL=https://fastdl.serveme.tf/ \
    HEALTHCHECK_STEAM=0
USER tf2
WORKDIR /home/tf2/server
EXPOSE 27015/tcp 27015/udp 27020/udp
HEALTHCHECK --interval=30s --timeout=30s --start-period=20s --retries=3 CMD ["./healthcheck.pl"]
ENTRYPOINT ["./mini-entrypoint.sh"]
CMD ["+sv_pure", "1", "+map", "cp_badlands", "+maxplayers", "24"]
