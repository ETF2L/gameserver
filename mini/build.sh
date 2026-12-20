#!/usr/bin/env bash
# Copyright 2026 ETF2L Contributors, davenonymous
#
# Builds the mini image of mini/Dockerfile, the TF2 server for tests, on the
# TF2 image, SourceMod and Metamod:Source of versions.json, and loads it into
# the local docker. Nothing is pushed: the Test image workflow
# (.github/workflows/mini.yml) publishes the image.
#
# usage: mini/build.sh [--tf2-image IMAGE] [--tag IMAGE:TAG]
#        mini/build.sh --inputs [--tf2-image IMAGE]
#   --tf2-image  the TF2 image to build on (tf2/Dockerfile), instead of the one
#                versions.json pins, such as a local build
#   --tag        the tag of the loaded image (default etf2l-local/mini)
#   --inputs     build nothing; print the hash of what the image is built from
#                (the files of mini/ that go into it, the TF2 image, and the
#                SourceMod and Metamod:Source pins). The image carries it as
#                the label org.etf2l.gameserver.mini.inputs.
# Needs docker buildx, jq and sha256sum.
set -euo pipefail
# A file that cannot be read inside $(...) must end the script too.
shopt -s inherit_errexit

ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/scripts/lib.sh"

# The files of mini/ the image is built from, as mini/.dockerignore lets them in.
IMAGE_FILES=(Dockerfile strip-vpks.py mini-entrypoint.sh rcon)

usage="usage: mini/build.sh [--inputs] [--tf2-image IMAGE] [--tag IMAGE:TAG]"
tf2_image= tag=etf2l-local/mini inputs_only=false
while [ $# -gt 0 ]; do
	case $1 in
		--tf2-image) [ $# -ge 2 ] || die "$usage"; tf2_image=$2; shift 2 ;;
		--tag) [ $# -ge 2 ] || die "$usage"; tag=$2; shift 2 ;;
		--inputs) inputs_only=true; shift ;;
		*) die "$usage" ;;
	esac
done

versions="$ROOT/versions.json"
version() { jq -r ".$1 // empty" "$versions"; }

[ -n "$tf2_image" ] || tf2_image=$(version tf2_image.image)
[ -n "$tf2_image" ] || die "versions.json pins no TF2 image; build one with scripts/build-tf2.sh, or pass --tf2-image"
for key in sourcemod.url sourcemod.sha256 metamod.url metamod.sha256; do
	[ -n "$(version "$key")" ] || die "versions.json pins no $key; run scripts/update.sh"
done

inputs=$(
	{
		for file in "${IMAGE_FILES[@]}"; do
			cat "$ROOT/mini/$file"
		done
		jq -c '[.sourcemod.url, .sourcemod.sha256, .metamod.url, .metamod.sha256]' "$versions"
		echo "$tf2_image"
	} | sha256sum | cut -d' ' -f1
)
if [ "$inputs_only" = true ]; then
	echo "$inputs"
	exit 0
fi

docker buildx build --file "$ROOT/mini/Dockerfile" \
	--build-arg "BASE_IMAGE=$tf2_image" \
	--build-arg "SOURCEMOD_URL=$(version sourcemod.url)" \
	--build-arg "SOURCEMOD_SHA256=$(version sourcemod.sha256)" \
	--build-arg "METAMOD_URL=$(version metamod.url)" \
	--build-arg "METAMOD_SHA256=$(version metamod.sha256)" \
	--build-arg "INPUTS=$inputs" \
	--tag "$tag" --load "$ROOT/mini"
echo "built $tag (inputs $inputs)" >&2
