# syntax=docker/dockerfile:1.7
# Copyright 2026 ETF2L Contributors, davenonymous
#
# The TF2 images the gameserver images build on. Build it with the repository
# as context (docker buildx build -f tf2/Dockerfile .). Targets:
#   base     ghcr.io/etf2l/tf2-base: Debian 13 slim with the 32-bit runtime
#            libraries of srcds (ncurses 6 also under the names of ncurses 5,
#            which srcds loads for readline), Perl with Games::TF2::Demo and
#            Getopt::Pad,
#            and the TF2 server steamcmd installs, without the 64-bit
#            binaries and without any map but cp_badlands
#   summary  summary.json of scripts/tf2-delta.pl: the update from TF2_BASE to
#            the TF2 server steamcmd installs
#   image    ghcr.io/etf2l/tf2:<build>: TF2_BASE with that update, the
#            entrypoint, the healthcheck and server.cfg.template (the default
#            target)
# Arguments:
#   TF2_VERSION            the build steamcmd must install (PatchVersion of
#                          tf/steam.inf); the build fails on any other
#   TF2_BASE               the base image of summary and image, by digest;
#                          without it they build on the base target
#   GAMES_TF2_DEMO_URL     the CPAN release of Games::TF2::Demo, and its sha256
#   GAMES_TF2_DEMO_SHA256
#   GETOPT_PAD_URL         the CPAN release of Getopt::Pad, and its sha256
#   GETOPT_PAD_SHA256

ARG TF2_BASE=base

# ------------------------------------------------------------------ install
# The TF2 dedicated server at its newest build, as the images keep it.
FROM debian:trixie-slim AS install

RUN dpkg --add-architecture i386 \
 && apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl lib32gcc-s1 lib32stdc++6 \
 && rm -rf /var/lib/apt/lists/*

ARG TF2_VERSION
RUN <<'EOF'
set -eu
[ -n "$TF2_VERSION" ] || { echo "TF2_VERSION is not set" >&2; exit 1; }
mkdir /steamcmd
curl -fsSL https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz | tar -xz -C /steamcmd
# steamcmd fails now and then with "Missing configuration"; another try helps.
for attempt in 1 2 3; do
	/steamcmd/steamcmd.sh +force_install_dir /tf2 +login anonymous +app_update 232250 validate +quit && break
	[ "$attempt" -lt 3 ] || { echo "steamcmd failed $attempt times" >&2; exit 1; }
	sleep 5
done
installed=$(sed -n 's/^PatchVersion=//p' /tf2/tf/steam.inf | tr -d '\r')
[ "$installed" = "$TF2_VERSION" ] || { echo "steamcmd installed TF2 $installed, not $TF2_VERSION" >&2; exit 1; }
EOF

# The images run the 32-bit server only, start on cp_badlands, and carry no
# steamcmd state. This stage is never shipped, so its download layer may stay.
RUN find /tf2/tf/maps -type f ! -name 'cp_badlands.*' -delete \
 && rm -rf /tf2/bin/linux64 /tf2/tf/bin/linux64 /tf2/tf/bin/x64 /tf2/srcds_linux64 /tf2/srcds_run_64 /tf2/steamapps \
           /steamcmd /root/Steam /root/.steam

# --------------------------------------------------------------------- perl
# Games::TF2::Demo (the RCON client of the entrypoint and the healthcheck) and
# Getopt::Pad (for scripts/tf2-delta.pl), in /opt/perl5. Their dependencies
# are Debian packages.
FROM debian:trixie-slim AS perl

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates g++ make perl \
      libexception-class-perl libextutils-cppguess-perl libfeature-compat-try-perl libobject-pad-perl libreadonly-perl \
 && rm -rf /var/lib/apt/lists/*

ARG GAMES_TF2_DEMO_URL
ARG GAMES_TF2_DEMO_SHA256
ARG GETOPT_PAD_URL
ARG GETOPT_PAD_SHA256
ADD --checksum=sha256:${GAMES_TF2_DEMO_SHA256} ${GAMES_TF2_DEMO_URL} /tmp/games-tf2-demo.tar.gz
ADD --checksum=sha256:${GETOPT_PAD_SHA256} ${GETOPT_PAD_URL} /tmp/getopt-pad.tar.gz
RUN <<'EOF'
set -eu
for distribution in games-tf2-demo getopt-pad; do
	mkdir "/tmp/$distribution"
	tar -xzf "/tmp/$distribution.tar.gz" -C "/tmp/$distribution" --strip-components=1
	(cd "/tmp/$distribution" && perl Makefile.PL INSTALL_BASE=/opt/perl5 && make && make install)
done
find /opt/perl5 -name '*.so' -exec strip --strip-unneeded {} +
rm -rf /opt/perl5/man /opt/perl5/bin
EOF

# --------------------------------------------------------------------- base
FROM debian:trixie-slim AS base

RUN dpkg --add-architecture i386 \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates gettext-base lib32gcc-s1 lib32stdc++6 lib32z1 libbsd0:i386 libbz2-1.0:i386 libcurl3t64-gnutls:i386 \
      libncurses6:i386 libtinfo6:i386 \
      perl libexception-class-perl libfeature-compat-try-perl libobject-pad-perl libreadonly-perl \
 && rm -rf /var/lib/apt/lists/* \
 && ln -s libtinfo.so.6 /usr/lib/i386-linux-gnu/libtinfo.so.5 \
 && ln -s libncurses.so.6 /usr/lib/i386-linux-gnu/libncurses.so.5 \
 && useradd --create-home --uid 1000 --shell /bin/bash tf2

ENV USER=tf2 \
    HOME=/home/tf2 \
    SERVER_DIR=/home/tf2/server \
    PERL5LIB=/opt/perl5/lib/perl5

COPY --from=perl /opt/perl5 /opt/perl5
COPY --from=install --chown=tf2:tf2 /tf2 /home/tf2/server
# srcds loads the Steam client library from the SDK folder of the user.
RUN mkdir -p /home/tf2/.steam/sdk32 \
 && ln -s /home/tf2/server/bin/steamclient.so /home/tf2/.steam/sdk32/steamclient.so \
 && chown -R tf2:tf2 /home/tf2/.steam

# -------------------------------------------------------------------- delta
FROM ${TF2_BASE} AS tf2-base

FROM tf2-base AS delta
USER root
RUN --mount=type=bind,from=install,source=/tf2,target=/tmp/tf2-new \
    --mount=type=bind,source=scripts/tf2-delta.pl,target=/usr/local/bin/tf2-delta.pl \
    tf2-delta.pl --base /home/tf2/server --target /tmp/tf2-new --out /delta

# ------------------------------------------------------------------ summary
FROM scratch AS summary
COPY --from=delta /delta/summary.json /

# -------------------------------------------------------------------- image
FROM tf2-base AS image
USER root
COPY --from=delta --chown=tf2:tf2 /delta/files/ /home/tf2/server/
RUN --mount=type=bind,from=delta,source=/delta/removed.txt,target=/tmp/removed.txt \
    cd /home/tf2/server && xargs -r -d '\n' rm -rf -- < /tmp/removed.txt

COPY --chown=tf2:tf2 tf2/server.cfg.template /home/tf2/server/tf/cfg/server.cfg.template
COPY --chmod=755 tf2/entrypoint.sh tf2/healthcheck.pl /home/tf2/server/

ENV SRCDS_EXEC=srcds_run \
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

EXPOSE 27015/tcp 27015/udp 27020/udp
USER tf2
WORKDIR /home/tf2/server
HEALTHCHECK --interval=30s --timeout=30s --start-period=20s --retries=3 CMD ["./healthcheck.pl"]
ENTRYPOINT ["./entrypoint.sh"]
CMD ["+sv_pure", "1", "+map", "cp_badlands", "+maxplayers", "24"]
