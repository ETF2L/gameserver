#!/usr/bin/env bash
# Copyright 2026 ETF2L Contributors, davenonymous
#
# Builds one container of servers.yml from its packages.lock.json and the
# versions of versions.json: the image, and the archive of its tf/addons/.
#
# usage: scripts/build.sh CONTAINER [--smpkg PATH] [--tf2-image IMAGE] [--tag IMAGE:TAG]...
#                         [--push] [--archive FILE.tar.gz]
#   --smpkg      a smpkg program to install with, instead of the one versions.json pins
#   --tf2-image  the TF2 image to build on (tf2/Dockerfile), instead of the one
#                versions.json pins, such as a local build
#   --tag        tag the image (repeatable); without --push it is loaded into
#                the local docker
#   --push       push the tagged image instead of loading it
#   --archive    also write the archive of tf/addons/
# The build folder is build/<container>/. Needs docker buildx, curl, jq and
# python3 with PyYAML.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/scripts/lib.sh"

usage="usage: scripts/build.sh CONTAINER [--smpkg PATH] [--tf2-image IMAGE] [--tag IMAGE:TAG]... [--push] [--archive FILE.tar.gz]"
[ $# -gt 0 ] || die "$usage"
container=$1
shift
smpkg= tf2_image= push=false archive= tags=()
while [ $# -gt 0 ]; do
	case $1 in
		--smpkg) smpkg=$(realpath "$2"); shift 2 ;;
		--tf2-image) tf2_image=$2; shift 2 ;;
		--tag) tags+=(--tag "$2"); shift 2 ;;
		--push) push=true; shift ;;
		--archive) archive=$(realpath -m "$2"); shift 2 ;;
		*) die "$usage" ;;
	esac
done

servers_json | jq -e --arg c "$container" 'has($c)' > /dev/null || die "servers.yml has no container $container"
plugins=$(servers_json | jq -r --arg c "$container" '.[$c]["sourcemod-plugins"] | join(" ")')
lock="$ROOT/containers/$container/packages.lock.json"
[ -f "$lock" ] || die "containers/$container/packages.lock.json is missing; run scripts/update.sh"

build="$ROOT/build/$container"
rm -rf "$build"
mkdir -p "$build/config" "$build/smpkg"
TMP="$build"
write_smpkg_config "$container" "$build/config" "$INDEX_URL"
cp "$lock" "$build/config/packages.lock.json"
if [ -n "$smpkg" ]; then
	cp "$smpkg" "$build/smpkg/smpkg"
else
	fetch_smpkg "$build/smpkg"
fi

version() { jq -r ".$1" "$ROOT/versions.json"; }
[ -n "$tf2_image" ] || tf2_image=$(version tf2_image.image)
[ "$tf2_image" != null ] || die "versions.json pins no TF2 image; build one with scripts/build-tf2.sh, or pass --tf2-image"
arguments=(
	--build-context "config=$build/config"
	--build-context "smpkg=$build/smpkg"
	--build-arg "TF2_IMAGE=$tf2_image"
	--build-arg "SOURCEMOD_URL=$(version sourcemod.url)"
	--build-arg "SOURCEMOD_SHA256=$(version sourcemod.sha256)"
	--build-arg "METAMOD_URL=$(version metamod.url)"
	--build-arg "METAMOD_SHA256=$(version metamod.sha256)"
	--build-arg "SOURCEMOD_PLUGINS=$plugins"
)
if [ -n "$archive" ]; then
	docker buildx build "${arguments[@]}" --target archive --output "type=local,dest=$build/archive" "$ROOT"
	tar -czf "$archive" -C "$build/archive" --owner=0 --group=0 --sort=name addons
	echo "wrote $archive" >&2
fi
if [ ${#tags[@]} -gt 0 ]; then
	output=--load
	[ "$push" = false ] || output=--push
	docker buildx build "${arguments[@]}" --target server "${tags[@]}" "$output" "$ROOT"
fi
