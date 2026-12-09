#!/usr/bin/env bash
# Copyright 2026 ETF2L Contributors, davenonymous
#
# usage: scripts/release-notes.sh RELEASE
# Prints the notes of a release in Markdown: the versions of versions.json
# and, per container, its image tag and the packages of its lock.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/scripts/lib.sh"

[ $# -eq 1 ] || die "usage: scripts/release-notes.sh RELEASE"
release=$1
versions="$ROOT/versions.json"

echo "| | Version |"
echo "|---|---|"
echo "| SourceMod | $(jq -r .sourcemod.version "$versions") |"
echo "| Metamod:Source | $(jq -r .metamod.version "$versions") |"
echo "| TF2 | $(jq -r .tf2.version "$versions") |"
echo "| TF2 image | \`$(jq -r '.tf2_image.image // "none"' "$versions")\` |"
echo "| Games::TF2::Demo | $(jq -r '.games_tf2_demo.version // "none"' "$versions") |"
echo "| smpkg | $(jq -r '.smpkg.version // "none"' "$versions") |"
for container in $(servers_json | jq -r 'keys[]'); do
	echo
	echo "## $container"
	echo
	echo "Image \`ghcr.io/etf2l/gameserver:$container-$release\`, archive \`addons-$container.tar.gz\`."
	echo
	jq -r '.packages | to_entries[]
		| "- \(.key) \(.value.version)\(if .value.selected then "" else " (dependency)" end)"' \
		"$ROOT/containers/$container/packages.lock.json"
done
