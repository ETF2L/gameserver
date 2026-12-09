#!/usr/bin/env bash
# Copyright 2026 ETF2L Contributors, davenonymous
#
# Builds the TF2 images of tf2/Dockerfile for the TF2 version of versions.json,
# when they are not current:
#   - the base image ghcr.io/etf2l/tf2-base:<build>, when versions.json pins
#     none, when what it is built from changed (the base part of
#     tf2/Dockerfile, Games::TF2::Demo, Getopt::Pad), or when the update from
#     the pinned base to the TF2 version would pass 1 GB (scripts/tf2-delta.pl)
#   - the image ghcr.io/etf2l/tf2:<build>, the base plus that update, when the
#     TF2 version, the base or what it is built from (tf2/, scripts/tf2-delta.pl)
#     changed
# With --push it pushes them and pins their digests in versions.json
# (tf2_base, tf2_image); without it, it loads them into the local docker as
# etf2l-local/tf2-base and etf2l-local/tf2 and leaves versions.json as it is,
# for scripts/build.sh --tf2-image etf2l-local/tf2.
#
# usage: scripts/build-tf2.sh [--push] [--force]
#   --push   push the images and pin them in versions.json
#   --force  build the image even when it is current (the base only when due)
# Needs docker buildx, jq and sha256sum.
set -euo pipefail
# A failed build inside $(...) must end the script too.
shopt -s inherit_errexit

ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/scripts/lib.sh"

BASE_REPOSITORY=ghcr.io/etf2l/tf2-base
IMAGE_REPOSITORY=ghcr.io/etf2l/tf2
LOCAL_BASE=etf2l-local/tf2-base
LOCAL_IMAGE=etf2l-local/tf2
# Past this size of the update from the base, the base is built anew.
MAX_DELTA_BYTES=1000000000

usage="usage: scripts/build-tf2.sh [--push] [--force]"
push=false force=false
while [ $# -gt 0 ]; do
	case $1 in
		--push) push=true; shift ;;
		--force) force=true; shift ;;
		*) die "$usage" ;;
	esac
done

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
versions="$ROOT/versions.json"
version() { jq -r ".$1 // empty" "$versions"; }

tf2_version=$(version tf2.version)
[ -n "$tf2_version" ] || die "versions.json pins no TF2 version; run scripts/update.sh"
for key in games_tf2_demo.url games_tf2_demo.sha256 getopt_pad.url getopt_pad.sha256; do
	[ -n "$(version "$key")" ] || die "versions.json pins no $key; run scripts/update.sh"
done

# What each image is built from, as a hash: a pin with other inputs is stale.
base_inputs=$(
	{
		sed '/^# -* delta$/,$d' "$ROOT/tf2/Dockerfile"
		jq -c '[.games_tf2_demo, .getopt_pad]' "$versions"
	} | sha256sum | cut -d' ' -f1
)
image_inputs() {
	{
		cat "$ROOT/tf2/Dockerfile" "$ROOT/tf2/entrypoint.sh" "$ROOT/tf2/healthcheck.pl" "$ROOT/tf2/server.cfg.template" \
			"$ROOT/scripts/tf2-delta.pl"
		echo "$tf2_version $1"
	} | sha256sum | cut -d' ' -f1
}

arguments=(
	-f "$ROOT/tf2/Dockerfile"
	--build-arg "TF2_VERSION=$tf2_version"
	--build-arg "GAMES_TF2_DEMO_URL=$(version games_tf2_demo.url)"
	--build-arg "GAMES_TF2_DEMO_SHA256=$(version games_tf2_demo.sha256)"
	--build-arg "GETOPT_PAD_URL=$(version getopt_pad.url)"
	--build-arg "GETOPT_PAD_SHA256=$(version getopt_pad.sha256)"
)

# Builds TARGET of tf2/Dockerfile (with the extra arguments) and prints the
# reference to build on: the pushed digest, or the local tag.
build_image() {
	local target=$1 repository=$2 local_tag=$3
	shift 3
	if [ "$push" = true ]; then
		docker buildx build "${arguments[@]}" "$@" --target "$target" --tag "$repository:$tf2_version" \
			--metadata-file "$TMP/$target.json" --push "$ROOT" >&2
		echo "$repository@$(jq -r '."containerimage.digest"' "$TMP/$target.json")"
	else
		docker buildx build "${arguments[@]}" "$@" --target "$target" --tag "$local_tag" --load "$ROOT" >&2
		echo "$local_tag"
	fi
}

# The size in bytes of the update from BASE to the TF2 version.
delta_bytes() {
	docker buildx build "${arguments[@]}" --build-arg "TF2_BASE=$1" --target summary \
		--output "type=local,dest=$TMP/summary" "$ROOT" >&2
	jq -r .bytes "$TMP/summary/summary.json"
}

base=$(version tf2_base.image)
build_base=false
if [ -z "$base" ]; then
	echo "versions.json pins no TF2 base image" >&2
	build_base=true
elif [ "$(version tf2_base.inputs)" != "$base_inputs" ]; then
	echo "What the TF2 base image is built from changed" >&2
	build_base=true
fi

image=$(version tf2_image.image)
build_image_now=$force
[ "$(version tf2_image.inputs)" = "$(image_inputs "$base")" ] || build_image_now=true
if [ "$build_base" = false ] && [ "$build_image_now" = true ]; then
	bytes=$(delta_bytes "$base")
	echo "The update from $base to TF2 $tf2_version takes $bytes bytes" >&2
	if [ "$bytes" -gt "$MAX_DELTA_BYTES" ]; then
		echo "That is more than $MAX_DELTA_BYTES bytes: the base image is built anew" >&2
		build_base=true
	fi
fi
if [ "$build_base" = false ] && [ "$build_image_now" = false ]; then
	echo "The TF2 images of versions.json are current: $base, $image" >&2
	exit 0
fi

base_version=$(version tf2_base.version)
if [ "$build_base" = true ]; then
	base=$(build_image base "$BASE_REPOSITORY" "$LOCAL_BASE")
	base_version=$tf2_version
fi
# A base built here without --push is only in the local docker, which a
# docker-container builder cannot read: the image then builds on the base
# target of the same build instead.
base_argument=(--build-arg "TF2_BASE=$base")
[ "$build_base" = false ] || [ "$push" = true ] || base_argument=()
image=$(build_image image "$IMAGE_REPOSITORY" "$LOCAL_IMAGE" "${base_argument[@]}")
echo "TF2 base image: $base" >&2
echo "TF2 image: $image" >&2

[ "$push" = true ] || exit 0
jq --arg base "$base" --argjson base_version "$base_version" --arg base_inputs "$base_inputs" \
	--arg image "$image" --argjson version "$tf2_version" --arg image_inputs "$(image_inputs "$base")" \
	'.tf2_base = {version: $base_version, image: $base, inputs: $base_inputs}
	| .tf2_image = {version: $version, image: $image, inputs: $image_inputs}' "$versions" > "$TMP/versions.json"
cp "$TMP/versions.json" "$versions"
